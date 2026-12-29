import Foundation

/// What an answer of the server means for an import.
extension ImportFlow {
    /// The step whose choice a refusal of the server names.
    func stepNamed(in sentence: String) -> ImportStep? {
        func names(_ names: [String]) -> Bool { names.contains { sentence.contains("'\($0)'") } }
        guard let base else { return nil }
        if names(base.registerAccounts.map(\.name)) { return .accounts }
        if names(base.categoryDetails.map(\.name)) { return .categories }
        let half = base.investments
        let held = (half?.securities ?? []).map(\.security)
        return names(held + (half?.accounts ?? []).map(\.fileAccount)) ? .investments : nil
    }

    /// The answers that say that nothing was written. After any other the import may be in, or may
    /// still be running: a proxy's timeout is a status too.
    static func isRefusal(_ status: Int) -> Bool {
        [400, 401, 403, 404, 405, 409, 413, 415, 422, 429].contains(status)
    }

    static func preview(_ answer: APIAnswer) throws -> ImportPreview {
        try answer.accepted().decode(ImportPreview.self)
    }

    static func unknownColumns(in answer: APIAnswer) -> [String]? {
        guard answer.status == 422, let body = try? answer.decode(JSONValue.self),
            body["detail"]?["code"] == "csv_layout_unrecognized"
        else { return nil }
        return body["detail"]?["columns"]?.items?.compactMap(\.string) ?? []
    }

    /// The server's sentence on choices it refuses. Nil when it gave no such answer.
    static func refusal(_ error: any Error) -> String? {
        guard case .refused(let status, _, _, _, _) = error as? PurserError, isRefusal(status),
            status != 429
        else { return nil }
        return ImportWords.plain(ErrorWords(error).sentence)
    }
}

extension APIAnswer {
    func accepted() throws -> APIAnswer {
        if let refusal = PurserError(self) { throw refusal }
        return self
    }
}
