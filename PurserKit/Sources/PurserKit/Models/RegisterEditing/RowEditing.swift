import Foundation

/// A row while its fields are open: what is typed, and what of it is saved already.
@MainActor public final class RowEditing {
    public let row: RegisterTransaction
    public let offers: RowOffers
    private var edit: RowEdit
    private let editor: RegisterEditor

    public init(_ row: RegisterTransaction, editor: RegisterEditor) {
        self.row = row
        self.editor = editor
        offers = editor.offers(row)
        edit = RowEdit(row)
    }

    public var fields: RowFields {
        get { edit.fields }
        set { edit.fields = newValue }
    }

    /// The amount of a split is the sum of its lines, and is changed with them.
    public var editsAmount: Bool { offers.edit != nil && row.splitLines == 0 }
    public var editsFields: Bool { offers.edit != nil }

    /// Saves what was changed, or says what the person has to decide first.
    public func save() async throws -> RegisterEditor.Saved {
        try await save(asksPartners: true)
    }

    /// After the person chose to link no row: makes the row a transfer as it stands.
    public func saveWithoutPartner() async throws -> RegisterEditor.Saved {
        try await save(asksPartners: false)
    }

    /// Makes the edit that was reviewed. When only its memo fails, the next save sends no more than
    /// the memo: the edit itself would be recorded a second time.
    @discardableResult public func apply(_ review: PostedReview) async throws -> EditNotice {
        let done: EditNotice
        do { done = try await editor.apply(review) } catch let error as MemoNotSaved {
            edit.savedCorrection()
            throw error
        }
        edit.savedFields()
        edit.savedCategory()
        return done
    }

    private func save(asksPartners: Bool) async throws -> RegisterEditor.Saved {
        var edit = edit
        // What went through stays saved when a later part fails.
        defer { self.edit = edit }
        return try await editor.save(row, &edit, asksPartners: asksPartners)
    }
}
