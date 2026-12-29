extension BillsPage {
    /// Scheduled transactions and their occurrences as Export… writes them.
    func offerRows() {
        table.offerRows(counted: table.rowWords.many) { [weak self] in self?.lines($0) }
    }
}
