import SwiftUI

extension EnvironmentValues {
    /// Where a table in a SwiftUI view remembers its columns.
    @Entry var tableDefaults = UserDefaults.standard
}

/// How the person arranged a table: its columns and its sort.
struct TableLayout: Codable, Equatable, Sendable {
    var order: [String] = []
    var widths: [String: CGFloat] = [:]
    /// Of the columns in `order`, those not shown. A column `order` does not know follows the page.
    var hidden: Set<String> = []
    var sort: TableSort?

    /// The columns of `ids` in the remembered order. One this layout does not know, because an
    /// update added it, stays after the column it follows in the page's own order.
    func arranged(_ ids: [String]) -> [String] {
        var result = order.filter(ids.contains)
        for (index, id) in ids.enumerated() where !result.contains(id) {
            let before = ids[..<index].last.flatMap(result.firstIndex(of:))
            result.insert(id, at: before.map { $0 + 1 } ?? 0)
        }
        return result
    }

    static func key(_ name: String) -> String { "table.\(name)" }

    static func read(_ name: String, from defaults: UserDefaults) -> TableLayout? {
        defaults.data(forKey: key(name)).flatMap {
            try? JSONDecoder().decode(TableLayout.self, from: $0)
        }
    }

    func write(_ name: String, to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key(name)) }
    }
}
