import PurserKit

extension TransactionsPage {
    /// Rows of the list, of a search too, as Export… writes them.
    func offer(_ taken: TakenRows<RegisterItem>) -> RowsOffer? {
        guard let model, model.accounts.isReady, let client = session.client else { return nil }
        let filters = model.filters
        var register = register(model.accounts, picked: .rows([]))
        register.shown = { filters.shown($0) }
        let order = model.order
        return RowsOffer(
            table.exportName, showsMemos: shown.showsMemos, counted: table.rowWords.many
        ) { [register] progress in
            try await register.table(
                of: taken, client, query: filters.query, order: order, progress: progress)
        }
    }
}

extension SelectionPage {
    /// The rows a link names are all here.
    func offer(_ taken: TakenRows<RegisterItem>) -> RowsOffer? {
        guard let model, model.accounts.isReady, let client = session.client, case .read = taken
        else { return nil }
        let register = register(model.accounts, picked: .rows([]))
        return RowsOffer(
            table.exportName, showsMemos: shown.showsMemos, counted: table.rowWords.many
        ) { progress in
            try await register.table(
                of: taken, client, query: [], order: RegisterOrder(), progress: progress)
        }
    }
}
