import Testing
@testable import WillpowerKit

struct WaitEntryTests {
    private func commitment(_ seconds: Int) -> WaitEntry {
        WaitEntry(seconds: seconds, units: [.hours, .days], range: Commitment.customRange)
    }

    private func unlock(_ seconds: Int) -> WaitEntry {
        WaitEntry(seconds: seconds, units: [.minutes], range: EmergencyUnlock.waitRange)
    }

    @Test func startsWithTheWaitInItsLongestUnit() {
        #expect(commitment(36 * 3_600).text == "36" && commitment(36 * 3_600).unit == .hours)
        #expect(commitment(14 * 86_400).text == "14" && commitment(14 * 86_400).unit == .days)
        #expect(unlock(5_400).text == "90" && unlock(0).text == "0")
        // Commitment is off, so the entry starts with the shortest wait.
        #expect(commitment(0).text == "1" && commitment(0).unit == .hours)
        for seconds in [3_600, 86_400, 31_536_000] { #expect(commitment(seconds).seconds == seconds) }
    }

    @Test(arguments: [("1", 86_400), (" 30 ", 2_592_000), ("365", 31_536_000), ("٣", 259_200),
                      ("0", nil), ("366", nil), ("", nil), ("-2", nil), ("1.5", nil), ("1,000", nil), ("two", nil), ("99999999999999999999", nil)] as [(String, Int?)])
    func readsDays(text: String, seconds: Int?) {
        var entry = commitment(86_400)
        entry.text = text
        #expect(entry.seconds == seconds)
    }

    @Test func limitsFollowTheUnit() {
        var entry = commitment(86_400)
        #expect(entry.limits == 1...365)
        entry.unit = .hours
        #expect(entry.limits == 1...8_760)
        #expect(unlock(0).limits == 0...1_440)
        entry.text = "8760"
        #expect(entry.seconds == 31_536_000)
        entry.unit = .days
        #expect(entry.seconds == nil)
    }

    @Test func everyChoiceInTheMenusIsAllowed() {
        #expect(Commitment.choices.allSatisfy { $0 == 0 || Commitment.customRange.contains($0) })
        #expect(EmergencyUnlock.waitChoices.allSatisfy(EmergencyUnlock.waitRange.contains))
        #expect(EmergencyUnlock.waitChoices.contains(EmergencyUnlock.defaultWait))
    }
}
