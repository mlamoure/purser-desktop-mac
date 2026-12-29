import PurserKit
import SwiftUI

/// Edit First… on a recommended scheduled transaction: what the recommendation proposes, as the
/// scheduled transaction's form shows it.
struct SuggestedScheduleSheet: View {
    @State var schedule: SuggestedSchedule
    let categories: [ScheduleSheet.Account]
    let today: LedgerDay
    let client: PurserClient?
    let save: (SuggestedSchedule) async throws -> Void

    var body: some View {
        FormSheet(
            title: "Edit \(schedule.name)", action: "Create with Edits",
            isReady: { schedule.missing == nil && !$0.hasTypedProblem },
            save: { try await save(schedule) }
        ) {
            FormRow("Account", field: "account") { Text(schedule.form.accountName) }
            // A recommended transfer has one too.
            FormRow("Payee", field: "payee") {
                PayeeTextField(
                    text: $schedule.form.payee, account: schedule.form.account, client: client)
            }
            ScheduleMemo(form: $schedule.form)
            ScheduleCategory(form: $schedule.form, categories: categories)
            FormRow("Amount (negative for money out)", field: "amount") {
                AmountFieldView(value: $schedule.form.amount, currency: schedule.form.currency)
            }
            // The server recommends what repeats.
            ScheduleRepeats(
                form: $schedule.form, cadences: Cadence.allCases.filter { $0 != .once })
            FormRow("First date", field: "dtstart") {
                DateFieldView(value: $schedule.form.start, today: today)
            }
            FormHelp(
                schedule.missing
                    ?? "Creates an active scheduled transaction on \(schedule.form.accountName); "
                    + "no payment is sent.")
        }
        .frame(width: 560)
        .helpTopic(.bills)
    }
}
