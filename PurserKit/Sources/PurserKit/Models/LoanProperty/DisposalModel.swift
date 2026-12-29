import Foundation
import Observation

/// The Sell or Dispose sheet: a preview first, then the same for good.
@MainActor @Observable public final class DisposalModel {
    public var disposal: Disposal {
        // Another day has another value left. What the note says changes no figure.
        didSet { if disposal.day != oldValue.day { preview = nil } }
    }
    public private(set) var preview: Disposal.Answer?

    @ObservationIgnored private let writer: LoanPropertyWriter

    public init(today: LedgerDay, writer: LoanPropertyWriter) {
        disposal = Disposal(today: today)
        self.writer = writer
    }

    public func ask() async throws {
        let asked = disposal.day
        let answer = try await writer.preview(disposal)
        if disposal.day == asked { preview = answer }
    }

    /// Refused until what it does was shown.
    public func confirm() async throws -> Disposal.Answer? {
        guard preview != nil else { return nil }
        return try await writer.dispose(disposal)
    }
}
