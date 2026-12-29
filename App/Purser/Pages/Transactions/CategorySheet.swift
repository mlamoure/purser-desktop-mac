import PurserKit
import SwiftUI

/// One category for the selected transactions. Each is listed with what would become of it, as the
/// server says, before anything is changed.
struct CategorySheet: View {
    let items: [RegisterItem]
    let changes: RowChanges
    let values: Values
    let list: CategoryList
    /// Gives these rows the category.
    let give: ([RegisterTransaction], String) async throws -> Void

    @State private var category: String?
    @State private var preview: CategoryChanges?
    @State private var problem: ErrorWords?

    private var ids: [String] { items.map(\.row.id) }

    var body: some View {
        FormSheet(
            title: items.count == 1
                ? "Change Category"
                : "Change the Category of \(items.count.formatted()) Transactions",
            action: preview.map(\.action) ?? "Change Categories",
            isReady: { _ in (preview?.changed ?? 0) > 0 }, save: save
        ) {
            FormRow("Category", field: "category") {
                CategoryFieldView(value: $category, list: list)
            }
            LabeledContent("Changes") { rows }
            if let problem { FailureView(words: problem) }
        }
        .task(id: category) { await read() }
    }

    private var rows: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(items) { item in
                    let row = preview?.rows.first { $0.id == item.row.id }
                    VStack(alignment: .leading, spacing: 1) {
                        HStack {
                            Text(item.words.name).lineLimit(1)
                            Spacer()
                            Text(item.words.amount).monospacedDigit()
                        }
                        Text(words(row, item))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 5)
                    .padding(.horizontal, 8)
                    .accessibilityElement(children: .combine)
                    if item.id != items.last?.id { Divider() }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Changes")
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollsWithKeys()
        .frame(width: 360, height: min(CGFloat(items.count) * 44, 264))
        .overlay { RoundedRectangle(cornerRadius: 5).stroke(.separator) }
        .accessibilityIdentifier("category.changes")
    }

    private func words(_ row: CategoryChanges.Row?, _ item: RegisterItem) -> String {
        guard let row, let category else {
            return "\(values.day(item.row.date)) · \(item.words.category)"
        }
        return row.words(from: item.words.category, to: list.choice(for: category).label)
    }

    /// Asks what the category would do. A later choice cancels this one.
    private func read() async {
        preview = nil
        problem = nil
        guard let category else { return }
        do {
            let found = try await changes.preview(ids, category: category)
            if !Task.isCancelled { preview = found }
        } catch {
            if !Task.isCancelled, !(error is CancellationError) { problem = ErrorWords(error) }
        }
    }

    private func save() async throws {
        guard let category, let preview else { return }
        let changing = Set(preview.rows.filter(\.changes).map(\.id))
        try await give(items.map(\.row).filter { changing.contains($0.id) }, category)
    }
}
