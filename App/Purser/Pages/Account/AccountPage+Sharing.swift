import PurserKit

extension AccountPage {
    /// The register's rows as Export… writes them, dragged out or shared.
    func offer(_ taken: TakenRows<RegisterItem>) -> RowsOffer? {
        guard let model, let context = model.context, let client = session.client else {
            return nil
        }
        // The list as it is now: the person may go elsewhere while it is read.
        let register = register(context, open: [], picked: .rows([]))
        let query = model.filters.query(account: id, today: session.today)
        let order = model.order
        return RowsOffer(
            table.exportName, showsMemos: showsMemos, counted: table.rowWords.many
        ) { progress in
            try await register.table(
                of: taken, client, query: query, order: order, progress: progress)
        }
    }
}
