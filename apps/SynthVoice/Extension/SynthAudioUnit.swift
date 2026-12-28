import AVFoundation
import os
import SynthDSP
import SynthText
import SynthVoice

let log = Logger(subsystem: "CamdenBopp.SynthVoice", category: "speech")

/// This process's memory footprint in MB, the figure jetsam compares with
/// its limits (60 MB for an idle speech extension), or nil if unreadable.
func footprintMB() -> Double? {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    guard result == KERN_SUCCESS else { return nil }
    return Double(info.phys_footprint) / 1_048_576
}

/// Loads the voice once per extension process and synthesizes requests.
final class VoiceEngine: @unchecked Sendable {
    static let shared = VoiceEngine()

    private let lock = NSLock()
    private var synthesizer: Synthesizer?
    private var loadError: String?
    private let stretcher = TimeStretcher()
    private let psola = PSOLA()

    private func loaded() -> Synthesizer? {
        if let synthesizer { return synthesizer }
        if loadError != nil { return nil }
        guard let directory = Bundle(for: VoiceEngine.self).resourceURL?.appending(path: "voice-bundle") else {
            loadError = "no resource directory"; return nil
        }
        do {
            var (s, timing) = try VoiceLoader.load(voice: directory, lexicon: directory.appending(path: "cmudict.dict"),
                                                   letterToSound: directory.appending(path: "lts.plist"))
            if !s.useHybridSettings() { s.useConnectedSettings() }
            synthesizer = s
            log.info("voice loaded: \(s.selector.database.units.count) units in \(timing.total, privacy: .public) (units \(timing.units, privacy: .public), lexicon \(timing.lexicon, privacy: .public), letter-to-sound \(timing.letterToSound, privacy: .public)), footprint \(footprintMB() ?? -1, privacy: .public) MB")
            return s
        } catch {
            loadError = "\(error)"
            log.error("voice failed to load: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// Starts loading on a background queue so the first utterance does not
    /// pay for it. A request that arrives mid-load waits on the lock.
    func warmUp() {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            lock.lock(); defer { lock.unlock() }
            _ = loaded()
        }
    }

    /// Samples for an SSML request at the voice's sample rate. Empty when the
    /// voice cannot load (logged), never made-up audio.
    func render(ssml: String) -> (samples: [Float], sampleRate: Double) {
        lock.lock(); defer { lock.unlock() }
        guard let synthesizer = loaded() else { return ([], 22_050) }
        let markup = SpeechMarkup.parse(ssml)
        log.debug("ssml: \(ssml, privacy: .public)")
        defer { log.debug("footprint after render: \(footprintMB() ?? -1, privacy: .public) MB") }
        let rate = synthesizer.selector.database.sampleRate
        var out: [Float] = []
        for span in markup.spans {
            if span.pauseBefore > 0 { out += [Float](repeating: 0, count: Int(span.pauseBefore * rate)) }
            guard span.text.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
            var audio = synthesizer.synthesize(span.text).audio
            if span.pitch != 1 { audio = psola.shiftPitch(audio, by: span.pitch) }
            if span.rate != 1 { audio = stretcher.stretch(audio, rate: span.rate) }
            out += audio.samples
        }
        return (out, rate)
    }
}

public final class SynthAudioUnit: AVSpeechSynthesisProviderAudioUnit, @unchecked Sendable {
    private var outputBus: AUAudioUnitBus
    private var busArray: AUAudioUnitBusArray!
    private let format: AVAudioFormat

    private let stateLock = NSLock()
    private var samples: [Float] = []
    private var position = 0

    static let voiceIdentifier = "CamdenBopp.SynthVoice.lj-unitselection"

    @objc override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 22_050, channels: 1, interleaved: false) else {
            throw NSError(domain: "SynthVoice", code: 1, userInfo: [NSLocalizedDescriptionKey: "cannot create output format"])
        }
        self.format = format
        outputBus = try AUAudioUnitBus(format: format)
        try super.init(componentDescription: componentDescription, options: options)
        busArray = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [outputBus])
        VoiceEngine.shared.warmUp()
    }

    public override var outputBusses: AUAudioUnitBusArray { busArray }

    /// No input, one output channel: the only layout the voice renders.
    public override var channelCapabilities: [NSNumber]? { [0, 1] }

    public override var speechVoices: [AVSpeechSynthesisProviderVoice] {
        get {
            [AVSpeechSynthesisProviderVoice(name: "Synth Corpus", identifier: Self.voiceIdentifier,
                                            primaryLanguages: ["en-US"], supportedLanguages: ["en-US"])]
        }
        set {}
    }

    public override func synthesizeSpeechRequest(_ speechRequest: AVSpeechSynthesisProviderRequest) {
        let rendered = VoiceEngine.shared.render(ssml: speechRequest.ssmlRepresentation)
        stateLock.lock()
        samples = rendered.samples
        position = 0
        stateLock.unlock()
    }

    public override func cancelSpeechRequest() {
        stateLock.lock()
        samples = []
        position = 0
        stateLock.unlock()
    }

    public override var internalRenderBlock: AUInternalRenderBlock {
        { [weak self] actionFlags, _, frameCount, _, outputBufferList, _, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(outputBufferList)
            guard let self, let data = buffers.first?.mData else {
                actionFlags.pointee = .offlineUnitRenderAction_Complete
                return noErr
            }
            let destination = data.assumingMemoryBound(to: Float32.self)
            self.stateLock.lock()
            let available = self.samples.count - self.position
            let count = min(Int(frameCount), max(available, 0))
            for i in 0..<count { destination[i] = self.samples[self.position + i] }
            for i in count..<Int(frameCount) { destination[i] = 0 }
            self.position += count
            let finished = self.position >= self.samples.count
            self.stateLock.unlock()
            buffers[0].mDataByteSize = UInt32(Int(frameCount) * MemoryLayout<Float32>.size)
            if finished { actionFlags.pointee = .offlineUnitRenderAction_Complete }
            return noErr
        }
    }
}
