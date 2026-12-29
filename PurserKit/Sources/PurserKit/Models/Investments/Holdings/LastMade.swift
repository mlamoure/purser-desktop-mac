import Foundation

/// The last thing that was made, with what it was made from. A chart has the words of every day in
/// it, and a page asks for it several times each time it is drawn.
@MainActor final class LastMade<Source: Equatable, Made> {
    private var last: (source: Source, made: Made)?

    func from(_ source: Source, make: () -> Made) -> Made {
        if let last, last.source == source { return last.made }
        let made = make()
        last = (source, made)
        return made
    }
}

/// What the words of a figure depend on, beside the figure.
struct WordsOf: Equatable {
    let locale: Locale
    let timeZone: TimeZone

    init(_ values: Values) { (locale, timeZone) = (values.locale, values.timeZone) }
}
