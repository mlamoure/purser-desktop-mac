import PurserKit

extension HoldingsController {
    /// Holdings as Export… writes them.
    func offerRows() {
        table.offerRows(counted: table.rowWords.many) { [weak self] in self?.lines($0) }
    }
}
