import AVFoundation

/// A single-channel signal with its sample rate. Every analysis stage in the
/// voice builder takes and returns this, so the rate never travels separately.
public struct MonoAudio: Sendable, Equatable {
    public var samples: [Float]
    public var sampleRate: Double

    public init(samples: [Float], sampleRate: Double) {
        self.samples = samples
        self.sampleRate = sampleRate
    }

    public var duration: Double { Double(samples.count) / sampleRate }
}

public enum AudioFileError: Error, Equatable {
    case cannotAllocateBuffer
    case unsupportedFormat(String)
}

extension MonoAudio {
    /// Reads any file AVFoundation understands. Multichannel audio is averaged
    /// down to mono so stereo source recordings still analyse sensibly.
    public init(contentsOf url: URL) throws {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        let frameCount = AVAudioFrameCount(file.length)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            throw AudioFileError.cannotAllocateBuffer
        }
        try file.read(into: buffer)
        guard let channels = buffer.floatChannelData else {
            throw AudioFileError.unsupportedFormat("\(format)")
        }
        let length = Int(buffer.frameLength)
        let channelCount = Int(format.channelCount)
        var mono = [Float](repeating: 0, count: length)
        for channel in 0..<channelCount {
            let data = channels[channel]
            for i in 0..<length { mono[i] += data[i] }
        }
        if channelCount > 1 {
            let scale = 1 / Float(channelCount)
            for i in 0..<length { mono[i] *= scale }
        }
        self.init(samples: mono, sampleRate: format.sampleRate)
    }

    /// Writes 32-bit float WAV. Float keeps analysis round trips lossless.
    public func write(to url: URL) throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0]
        else { throw AudioFileError.cannotAllocateBuffer }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            for i in 0..<source.count { channel[i] = source[i] }
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
    }
}
