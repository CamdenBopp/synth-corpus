import Testing
@testable import SynthText

@Suite("Phone")
struct PhoneTests {
    @Test("Every phone's index is its position in allCases")
    func indexMatchesAllCases() {
        // Voice files store phones by this index, so a mismatch would silently
        // relabel every unit in a database built before the change.
        for (position, phone) in Phone.allCases.enumerated() {
            #expect(phone.index == position, "\(phone)")
        }
    }
}
