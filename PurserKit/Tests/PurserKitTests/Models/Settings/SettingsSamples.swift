import Foundation

@testable import PurserKit

/// JSON as the server writes it, for the tests of the Settings panes.
func json(_ text: String) throws -> JSONValue {
    try Coding.decoder.decode(JSONValue.self, from: Data(text.utf8))
}

extension Values {
    static let sample = Values(locale: Locale(identifier: "en_US"), timeZone: .gmt)
}

extension String {
    /// With plain spaces: the system puts a narrow one before AM and PM.
    var plain: String { replacing("\u{202F}", with: " ") }
}
