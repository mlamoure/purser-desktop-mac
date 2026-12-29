import CoreImage
import Foundation

/// The link that connects another device to this server (`GET /connect`). It holds no secret.
public struct DeviceLink: Hashable, Sendable, Decodable {
    public let link: String
    let url: String
    let isPinned: Bool
    /// The certificate authority's fingerprint in groups of four. Nil when the device checks the
    /// certificate the ordinary way.
    public let fingerprint: String?

    private enum CodingKeys: String, CodingKey {
        case link, url, trust, fingerprint
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        link = try values.decode(String.self, forKey: .link)
        url = try values.decode(String.self, forKey: .url)
        isPinned = try values.decode(String.self, forKey: .trust) == "purser_ca"
        let text = try values.decodeIfPresent(String.self, forKey: .fingerprint)
        fingerprint = isPinned ? text.map { Fingerprint($0)?.groups ?? $0 } : nil
    }

    /// How the other device knows the server.
    public var trust: String {
        isPinned
            ? "The app connects to \(url) and trusts only Purser's own certificate authority, "
                + "whose fingerprint is in the link. A browser opened at that address warns; keep "
                + "using the one you use. Never add Purser's certificate to your computer's, "
                + "phone's or browser's trusted certificates: it would then be trusted for every "
                + "website, not only for Purser."
            : "The app connects to \(url) and checks its certificate the ordinary way."
    }

    /// How to check the fingerprint. Nil when there is none.
    public var check: String? {
        isPinned
            ? "This link reached you over the network. To check the fingerprint without trusting "
                + "it, run purser admin connect-link on the machine Purser runs on, and compare "
                + "it with the one the app shows." : nil
    }

    public var code: QRCode? { QRCode(link) }
}

/// A QR code as its squares, made on this Mac. Error correction M, with a light border of two.
public struct QRCode: Hashable, Sendable {
    public static let border = 2
    /// Squares along an edge, with the border.
    public let side: Int
    /// Row by row from the top left.
    let dark: [Bool]

    public func isDark(_ x: Int, _ y: Int) -> Bool { dark[y * side + x] }

    /// Nil for a text too long for a code.
    public init?(_ text: String) {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let image = filter.outputImage else { return nil }
        let (width, height) = (Int(image.extent.width), Int(image.extent.height))
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        CIContext(options: [.useSoftwareRenderer: true, .workingColorSpace: NSNull()]).render(
            image, toBitmap: &pixels, rowBytes: width * 4, bounds: image.extent,
            format: .RGBA8, colorSpace: nil)
        let isDark = { (x: Int, y: Int) in pixels[(y * width + x) * 4] < 128 }
        // The generator has a border of its own, of a width it does not say.
        let columns = (0..<width).filter { x in (0..<height).contains { isDark(x, $0) } }
        let rows = (0..<height).filter { y in (0..<width).contains { isDark($0, y) } }
        guard let left = columns.first, let right = columns.last, let top = rows.first,
            let bottom = rows.last, right - left == bottom - top
        else { return nil }
        let size = right - left + 1
        side = size + 2 * Self.border
        var squares = [Bool](repeating: false, count: side * side)
        for y in 0..<size {
            for x in 0..<size where isDark(left + x, top + y) {
                squares[(y + Self.border) * side + x + Self.border] = true
            }
        }
        dark = squares
    }
}
