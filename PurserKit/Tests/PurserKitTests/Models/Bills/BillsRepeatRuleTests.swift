import Testing

@testable import PurserKit

@Suite struct BillsRepeatRuleTests {
    private let values = BillsSamples.values

    private func rule(_ cadence: Cadence, day: Int = 15) -> String {
        var picker = CadencePicker(today: LedgerDay("2026-03-15")!)
        picker.cadence = cadence
        picker.day = day
        picker.secondDay = 1
        picker.custom = " FREQ=DAILY;INTERVAL=4 "
        return picker.rule.text
    }

    @Test func thePickerWritesTheWebsRules() {
        #expect(rule(.once) == "FREQ=DAILY;COUNT=1")
        #expect(rule(.weekly) == "FREQ=WEEKLY;BYDAY=FR")
        #expect(rule(.biweekly) == "FREQ=WEEKLY;INTERVAL=2;BYDAY=FR")
        #expect(rule(.semimonthly) == "FREQ=MONTHLY;BYMONTHDAY=1,15")
        #expect(rule(.monthly) == "FREQ=MONTHLY;BYMONTHDAY=15")
        #expect(rule(.monthly, day: 31) == "FREQ=MONTHLY;BYMONTHDAY=28")
        #expect(rule(.quarterly) == "FREQ=MONTHLY;INTERVAL=3;BYMONTHDAY=15")
        #expect(rule(.yearly) == "FREQ=YEARLY;BYMONTH=3;BYMONTHDAY=15")
        #expect(rule(.custom) == "FREQ=DAILY;INTERVAL=4")
    }

    @Test(arguments: [
        ("FREQ=MONTHLY;BYMONTHDAY=15", "monthly on the 15"),
        ("FREQ=MONTHLY;BYMONTHDAY=-1", "monthly on the last day"),
        ("FREQ=MONTHLY;BYMONTHDAY=1,15", "semi-monthly on the 1 & 15"),
        ("FREQ=MONTHLY;INTERVAL=3;BYMONTHDAY=2", "every 3 months on the 2"),
        ("FREQ=WEEKLY;BYDAY=MO", "weekly on Monday"),
        ("FREQ=WEEKLY;INTERVAL=2;BYDAY=FR", "every 2 weeks on Friday"),
        ("FREQ=WEEKLY;INTERVAL=4", "every 4 weeks"),
        ("FREQ=DAILY;COUNT=1", "once on Jan 2, 2027"),
        ("FREQ=DAILY;INTERVAL=10", "every 10 days"),
        ("RRULE:freq=MONTHLY;BYMONTHDAY=5;UNTIL=20261231", "monthly on the 5, until Dec 31, 2026"),
        (
            "FREQ=YEARLY;BYMONTH=4;BYMONTHDAY=1\nEXDATE:20270401",
            "yearly in April on the 1 (with exclusions)"
        ),
        ("FREQ=HOURLY", "custom schedule"),
    ])
    func theWordsAreTheWebs(rule: String, words: String) {
        #expect(values.cadence(RepeatRule(rule), start: LedgerDay("2027-01-02")) == words)
    }

    @Test func theEndAndTheExtraDatesAreKept() {
        let old = RepeatRule("FREQ=MONTHLY;BYMONTHDAY=1;UNTIL=20270101\nEXDATE:20261201")
        let new = RepeatRule("FREQ=MONTHLY;BYMONTHDAY=3")
        #expect(
            new.keepingExtras(of: old).text
                == "FREQ=MONTHLY;BYMONTHDAY=3;UNTIL=20270101\nEXDATE:20261201")
        #expect(new.keepingExtras(of: .once) == new)
        #expect(RepeatRule("FREQ=MONTHLY;UNTIL=20270115T000000Z").until?.iso == "2027-01-15")
        #expect(
            RepeatRule("FREQ=MONTHLY;COUNT=4").ending(on: LedgerDay("2027-02-01")).text
                == "FREQ=MONTHLY;UNTIL=20270201")
        #expect(
            RepeatRule("FREQ=MONTHLY;UNTIL=20270201\nEXDATE:20261201").ending(on: nil).text
                == "FREQ=MONTHLY\nEXDATE:20261201")
    }

    @Test(arguments: [
        ("FREQ=WEEKLY;BYDAY=TU", Cadence.weekly),
        ("FREQ=WEEKLY;INTERVAL=2;BYDAY=TU", .biweekly),
        ("FREQ=MONTHLY;BYMONTHDAY=3;UNTIL=20271231", .monthly),
        ("FREQ=MONTHLY;BYMONTHDAY=5,20", .semimonthly),
        ("FREQ=MONTHLY;INTERVAL=3;BYMONTHDAY=5", .quarterly),
        ("FREQ=YEARLY;BYMONTH=4;BYMONTHDAY=5", .yearly),
        // What the picker cannot write stays as it was written.
        ("FREQ=WEEKLY;INTERVAL=4;BYDAY=MO", .custom),
        ("FREQ=MONTHLY;BYMONTHDAY=-1", .custom),
        ("FREQ=MONTHLY", .custom),
    ])
    func aStoredRuleOpensAsTheCadenceThatWritesIt(rule: String, cadence: Cadence) {
        let schedule = BillsSamples.schedule(["rrule": .string(rule)])
        let picker = CadencePicker(schedule, today: BillsSamples.today)
        #expect(picker.cadence == cadence)
        if cadence == .custom { #expect(picker.rule.text == rule) }
    }

    @Test func aScheduleThatHappensOnceOpensAsOnce() {
        let schedule = BillsSamples.schedule(["rrule": "FREQ=DAILY;COUNT=1", "once": true])
        #expect(CadencePicker(schedule, today: BillsSamples.today).cadence == .once)
    }
}
