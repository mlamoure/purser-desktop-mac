import PurserAPI

// What a person can change on a holding's page.

extension HoldingPageModel {
    /// Sends a change of this holding and reads it again.
    private func send(_ request: APIRequest, lot: String? = nil) async throws {
        _ = try await client.write(request)
        PositionForm.refresh(reads, account: account, position: position?.id, lot: lot)
    }

    /// What Void says before it does it.
    public static let voidQuestion = "Void this closed lot?"
    public static let voidDetail = "It stays in the history and counts for nothing."

    public func voidClosedLot(_ id: String, of lot: String? = nil) async throws {
        try await send(.json("POST", "/lot-dispositions/\(id)/void", [:]), lot: lot)
    }

    /// An empty name clears it.
    public func rename(award id: String, to name: String) async throws {
        try await send(
            .json(
                "PATCH", "/awards/\(id)", ["plan": .text(name.trimmingCharacters(in: .whitespaces))]
            ))
    }

    public func rename(lot id: String, to name: String) async throws {
        try await send(
            .json(
                "PATCH", "/lots/\(id)", ["plan": .text(name.trimmingCharacters(in: .whitespaces))]),
            lot: id)
    }

    /// The details of a lot, for its popover.
    public func lot(_ id: String) -> LotModel { LotModel(id, of: self, reads: reads) }

    /// The position as a form changes it.
    public var editable: EditablePosition? { position.map(EditablePosition.init) }

    public func closePosition() async throws {
        if let editable { try await send(editable.closing) }
    }
}
