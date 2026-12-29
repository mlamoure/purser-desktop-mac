import PurserKit
import SwiftUI

/// Settings › Devices › Connect a Device…: the link another Mac or a phone connects with, as a code
/// to scan, to copy, and with the fingerprint to compare.
struct ConnectDeviceSheet: View {
    let model: DevicesModel
    @State private var link: DeviceLink?
    @State private var problem: ErrorWords?
    @Environment(\.sheet) private var sheet

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Connect a Device").font(.headline).accessibilityAddTraits(.isHeader)
                .sheetName("Connect a Device")
            if let link {
                shown(link)
            } else if let problem {
                // Why there is no link: HTTPS is off, for example.
                FailureView(words: problem).accessibilityIdentifier("connect-device.problem")
            } else {
                ProgressView().controlSize(.small).accessibilityLabel("Reading the link")
            }
            HStack {
                if let link {
                    CopyButton(title: "Copy Link", id: "connect-device.copy") { link.link }
                }
                Spacer()
                Button("Done") { sheet?.close() }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("connect-device.done")
            }
        }
        .padding(20)
        .frame(width: 520)
        .background { Button("") { sheet?.close() }.keyboardShortcut(.cancelAction).hidden() }
        .task {
            do { link = try await model.connectLink() } catch is CancellationError {} catch {
                problem = ErrorWords(error)
            }
        }
    }

    @ViewBuilder private func shown(_ link: DeviceLink) -> some View {
        Text(DeviceWords.connectHelp).fixedSize(horizontal: false, vertical: true)
        HStack(alignment: .top, spacing: 16) {
            if let code = link.code { QRCodeView(code: code) }
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: link.link)
                    .font(.system(.subheadline, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Connection link")
                    .accessibilityValue(link.link)
                    .accessibilityIdentifier("connect-device.link")
                SettingHelp(link.trust)
            }
        }
        if let fingerprint = link.fingerprint {
            VStack(alignment: .leading, spacing: 4) {
                Text("Fingerprint").fontWeight(.medium).accessibilityHidden(true)
                FingerprintView(
                    label: "Fingerprint", groups: fingerprint, id: "connect-device.fingerprint")
                if let check = link.check { SettingHelp(check) }
            }
        }
    }
}

/// The code, dark on light whatever the appearance: a camera reads it no other way.
struct QRCodeView: View {
    let code: QRCode
    var size: CGFloat = 190

    var body: some View {
        Canvas { context, area in
            // Whole pixels, or thin lines show between the squares.
            let square = (area.width / CGFloat(code.side)).rounded(.down)
            let edge = ((area.width - square * CGFloat(code.side)) / 2).rounded(.down)
            context.fill(Path(CGRect(origin: .zero, size: area)), with: .color(.white))
            var path = Path()
            for y in 0..<code.side {
                for x in 0..<code.side where code.isDark(x, y) {
                    path.addRect(
                        CGRect(
                            x: edge + CGFloat(x) * square, y: edge + CGFloat(y) * square,
                            width: square, height: square))
                }
            }
            context.fill(path, with: .color(.black))
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel(DeviceWords.codeName)
        .accessibilityIdentifier("connect-device.code")
    }
}
