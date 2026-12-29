// Draws one preview sheet of an Icon Composer document: every appearance at 1024, 128, 32 and 16
// points, and the two smallest again enlarged so their pixels can be judged.
//
//   swift App/Icon/sheet.swift <document.icon> <sheet.png> [macOS|iOS]
//
// Purser's icon is App/Purser/Resources/Icon/AppIcon.icon: one document for macOS, iOS and iPadOS.
// It says how the default and the dark icon look; the clear and tinted ones are the system's.
import AppKit

let arguments = CommandLine.arguments
guard (3...4).contains(arguments.count) else {
    print("usage: swift App/Icon/sheet.swift <document.icon> <sheet.png> [macOS|iOS]")
    exit(2)
}

let platform = arguments.count == 4 ? arguments[3] : "macOS"

func output(of tool: String, _ words: [String]) throws -> String {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = words
    process.standardOutput = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { fatalError("\(tool) failed") }
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

let developer = try output(of: "/usr/bin/xcode-select", ["-p"])
let ictool =
    URL(fileURLWithPath: developer).deletingLastPathComponent().path
    + "/Applications/Icon Composer.app/Contents/Executables/ictool"
let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: work) }

func render(_ rendition: String, _ size: Int) throws -> CGImage {
    let file = work.appendingPathComponent("\(rendition)-\(size).png")
    _ = try output(
        of: ictool,
        [
            arguments[1], "--export-image", "--output-file", file.path, "--platform", platform,
            "--rendition", rendition, "--width", "\(size)", "--height", "\(size)", "--scale", "1",
        ])
    return NSBitmapImageRep(data: try Data(contentsOf: file))!.cgImage!  // local file
}

let appearances = [
    ("Default", "Default"), ("Dark", "Dark"), ("Clear, light", "ClearLight"),
    ("Clear, dark", "ClearDark"), ("Tinted, light", "TintedLight"), ("Tinted, dark", "TintedDark"),
]
let column = 1104
let width = column * appearances.count
let height = 1640
let context = CGContext(
    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
// A mid blue, as a desktop picture might be, so that the clear appearances have something behind.
context.setFillColor(CGColor(srgbRed: 0.45, green: 0.55, blue: 0.68, alpha: 1))
context.fill(CGRect(x: 0, y: 0, width: width, height: height))
context.interpolationQuality = .none
NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)

func write(_ words: String, x: Int, y: Int, size: CGFloat) {
    NSAttributedString(
        string: words,
        attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
    ).draw(at: NSPoint(x: x, y: y))
}

for (index, appearance) in appearances.enumerated() {
    let left = index * column + 40
    write(appearance.0, x: left, y: 1550, size: 52)
    func draw(_ size: Int, x: Int, y: Int, times: Int = 1) throws {
        context.draw(
            try render(appearance.1, size),
            in: CGRect(x: left + x, y: y, width: size * times, height: size * times))
        write(times == 1 ? "\(size)" : "\(size), enlarged", x: left + x, y: 28, size: 26)
    }
    context.draw(
        try render(appearance.1, 1024), in: CGRect(x: left, y: 490, width: 1024, height: 1024))
    try draw(128, x: 0, y: 80)
    try draw(32, x: 168, y: 80)
    try draw(16, x: 240, y: 80)
    try draw(32, x: 340, y: 80, times: 8)
    try draw(16, x: 640, y: 80, times: 16)
}

let sheet = NSBitmapImageRep(cgImage: context.makeImage()!)
try sheet.representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: arguments[2]))
