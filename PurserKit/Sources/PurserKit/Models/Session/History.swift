/// A window's way back and forward through what it showed.
public struct History<Place> {
    public private(set) var current: Place
    /// Oldest first; the last one is what Back opens.
    public private(set) var back: [Place]
    /// Nearest first; the first one is what Forward opens.
    public private(set) var forward: [Place]

    /// The most places kept on each side.
    static var limit: Int { 50 }

    public init(_ current: Place, back: [Place] = [], forward: [Place] = []) {
        self.current = current
        self.back = Array(back.suffix(Self.limit))
        self.forward = Array(forward.prefix(Self.limit))
    }

    /// Goes to a new place. What was ahead is no longer reachable, as in a browser.
    public mutating func go(_ place: Place) {
        back = Array((back + [current]).suffix(Self.limit))
        forward = []
        current = place
    }

    /// Returns false when there is nothing to go back to.
    @discardableResult
    public mutating func goBack() -> Bool {
        guard let place = back.popLast() else { return false }
        forward.insert(current, at: 0)
        current = place
        return true
    }

    @discardableResult
    public mutating func goForward() -> Bool {
        guard let place = forward.first else { return false }
        forward.removeFirst()
        back.append(current)
        current = place
        return true
    }

    /// The places next to the current one, whose pages a window keeps alive.
    public var nearest: [Place] { [back.last, forward.first].compactMap(\.self) }

    /// The places further away, which are kept as saved state only.
    public var distant: [Place] { Array(back.dropLast()) + Array(forward.dropFirst()) }
}

extension History: Sendable where Place: Sendable {}
