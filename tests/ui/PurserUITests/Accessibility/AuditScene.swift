import XCTest

/// Where everything on the screen was when an audit began, read once: asking the app again for each of
/// some hundred findings takes most of an hour for thirty screens. It is read again only when a page
/// went on loading, so that a finding is about something it does not know.
///
/// The audit measures the picture of the screen. What it finds in an element that is scrolled away, or
/// behind a sheet, a popover or another window, is a finding about whatever is drawn there instead.
struct AuditScene {
    /// What an element is known by. Its place alone is not enough: a row and its cell share one.
    private struct Key: Hashable {
        let type: XCUIElement.ElementType
        let label: String
        let place: CGRect

        init(_ shot: any XCUIElementSnapshot) {
            type = shot.elementType
            label = shot.label
            place = shot.frame.integral
        }
    }

    /// A window, or a sheet or popover on one.
    private struct Layer {
        let frame: CGRect
        let window: Int
        let isSheet: Bool
        let parent: Int?
    }

    private struct Spot {
        let layer: Int
        /// The part of the screen that the scroll views around it leave.
        let seen: CGRect
    }

    private var layers: [Layer] = []
    private var spots: [Key: Spot] = [:]
    private(set) var sidebar: CGRect?

    @MainActor init?(_ app: XCUIApplication) {
        guard let all = try? app.snapshot() else { return nil }
        for child in all.children where Self.starts(child) {
            add(child, seen: .infinite, layer: nil)
        }
    }

    private static func starts(_ shot: any XCUIElementSnapshot) -> Bool {
        [.window, .dialog, .sheet, .popover].contains(shot.elementType)
    }

    private mutating func add(_ shot: any XCUIElementSnapshot, seen: CGRect, layer: Int?) {
        var seen = seen
        var layer = layer
        if Self.starts(shot) {
            let isOwn = [.window, .dialog].contains(shot.elementType) || layer == nil
            let window =
                isOwn ? (layers.map(\.window).max() ?? -1) + 1 : layers[layer!].window
            layers.append(
                Layer(
                    frame: shot.frame, window: window, isSheet: shot.elementType == .sheet,
                    parent: isOwn ? nil : layer))
            layer = layers.count - 1
            seen = shot.frame
        } else if shot.elementType == .scrollView {
            seen = seen.intersection(shot.frame)
        }
        if shot.identifier == "sidebar" { sidebar = shot.frame }
        if let layer { spots[Key(shot)] = Spot(layer: layer, seen: seen) }
        for child in shot.children { add(child, seen: seen, layer: layer) }
    }

    func knows(_ shot: any XCUIElementSnapshot) -> Bool { spots[Key(shot)] != nil }

    /// Why nobody sees the element now, or nil.
    func hides(_ shot: any XCUIElementSnapshot) -> String? {
        let place = shot.frame
        let middle = CGPoint(x: place.midX, y: place.midY)
        guard let spot = spots[Key(shot)] else {
            // It came, or moved, after the screen was read.
            return layers.contains { $0.frame.contains(middle) } ? nil : "outside every window"
        }
        guard spot.seen.contains(middle) else { return "scrolled out of sight" }
        let own = layers[spot.layer]
        for (index, layer) in layers.enumerated() where index != spot.layer {
            if layer.parent == spot.layer, layer.isSheet { return "behind a sheet" }
            let isInFront = layer.window < own.window || layer.parent == spot.layer
            // Its shadow lies around it.
            if isInFront, layer.frame.insetBy(dx: -30, dy: -30).intersects(place) {
                return "behind another window or a popover"
            }
        }
        return nil
    }

    /// Whether it is the view that a window, sheet or popover puts everything into.
    func isWholeLayer(_ place: CGRect) -> Bool {
        layers.contains {
            $0.frame.insetBy(dx: -1, dy: -1).contains(place)
                && place.width >= $0.frame.width - 30 && place.height >= $0.frame.height - 70
        }
    }

    func isInSidebar(_ place: CGRect) -> Bool { sidebar?.contains(place) == true }

    /// Whether another window is in front of its own. The app lists them from front to back.
    func isInBackWindow(_ shot: any XCUIElementSnapshot) -> Bool {
        spots[Key(shot)].map { layers[$0.layer].window > 0 } ?? false
    }

    /// Whether it is at the top of a window, where the system draws the title.
    func isTitle(_ place: CGRect) -> Bool {
        layers.contains { $0.parent == nil && $0.frame.minY == place.minY }
    }
}
