extension BudgetsPage {
    /// Budget lines as Export… writes them.
    func offerRows() {
        table.offerRows(counted: table.rowWords.many) { [weak self] in self?.lines($0) }
    }
}
