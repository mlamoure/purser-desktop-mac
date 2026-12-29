import Foundation

/// The system symbols that show what the Material Symbols do, by the names an agent's icon can have
/// on the server. The web's suggestions come first; for its robot and its rocket macOS has none.
enum AgentSymbols {
    static let standard = "sparkles"

    /// The agent's sign: the system's for its icon, or the app's own.
    static func symbol(for icon: String?) -> String { icon.flatMap { byIcon[$0] } ?? standard }

    static let byIcon: [String: String] = [
        "terminal": "terminal", "memory": "memorychip", "psychology": "brain.head.profile",
        // Minds, machines and magic.
        "assistant": "sparkle.text.clipboard", "auto_awesome": "sparkles",
        "code":
            "chevron.left.forwardslash.chevron.right",
        "cognition": "brain.filled.head.profile", "computer": "desktopcomputer",
        "data_object": "curlybraces", "developer_board": "cpu",
        "hub": "point.3.connected.trianglepath.dotted", "laptop_mac": "laptopcomputer",
        "magic_button": "wand.and.sparkles", "neurology": "brain", "network_node": "network",
        "support_agent": "headphones", "token": "hexagon", "wand_stars": "wand.and.stars",
        // Talk.
        "chat": "message", "forum": "bubble.left.and.bubble.right", "mail": "envelope",
        "notifications": "bell", "psychology_alt": "questionmark.bubble",
        "waving_hand": "hand.wave",
        // Money.
        "account_balance": "building.columns", "attach_money": "dollarsign",
        "balance": "scalemass", "bar_chart": "chart.bar", "calculate": "plus.forwardslash.minus",
        "credit_card": "creditcard", "payments": "banknote", "receipt_long": "receipt",
        "savings": "dollarsign.bank.building", "trending_up": "chart.line.uptrend.xyaxis",
        "wallet": "wallet.bifold",
        // Things.
        "bolt": "bolt", "bookmark": "bookmark", "bug_report": "ladybug",
        "build":
            "wrench.adjustable",
        "cloud": "cloud", "construction": "hammer", "crown": "crown", "diamond": "diamond",
        "eco": "leaf", "edit": "pencil", "explore": "safari", "face": "face.smiling",
        "favorite": "heart", "flag": "flag", "flight": "airplane", "home": "house", "key": "key",
        "language": "globe", "lightbulb": "lightbulb", "local_cafe": "cup.and.saucer",
        "local_fire_department": "flame", "menu_book": "book", "mood": "face.smiling",
        "music_note": "music.note", "nightlight": "moon", "person": "person", "pets": "pawprint",
        "public": "globe", "sailing": "sailboat", "school": "graduationcap",
        "science": "flask", "search": "magnifyingglass", "settings": "gearshape",
        "shield": "shield", "sports_esports": "gamecontroller", "star": "star",
        "sunny": "sun.max", "target": "target", "verified": "checkmark.seal",
        "visibility": "eye", "work": "briefcase",
    ]
}
