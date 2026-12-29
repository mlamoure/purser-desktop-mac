import AppKit
import PurserKit
import SwiftUI

/// Settings › Devices: every browser and app that is signed in, and connecting another one.
@MainActor final class DevicesPane {
    let session: AppSession
    let model: DevicesModel
    let table: PaneTable<SignedInDevice>
    let place = PanePlace()

    init(session: AppSession) {
        self.session = session
        model = DevicesModel(session: session)
        table = PaneTable(
            name: "devices", label: "Devices", defaults: session.preferences,
            columns: Self.columns(session),
            words: ("device", "devices"),
            empty: DeviceWords.none, linesPerRow: 2)
        table.onDelete = { [weak self] in self?.signOut($0) }
        table.table.editors = { [weak self] in self?.editors(for: $0) }
        table.table.typeSelect = { $0.name }
        table.table.rowMenu = { [weak self] in $0.first.flatMap { self?.menu(for: $0) } }
        table.table.spoken = { [weak self] in self?.spoken($0) ?? "" }
    }

    static func make(_ session: AppSession) -> NSViewController {
        let pane = DevicesPane(session: session)
        return SettingsPaneController(
            place: pane.place, follow: { $0 ? pane.model.start() : pane.model.stop() },
            content: DevicesPaneView(pane: pane))
    }

    var isAdministrator: Bool { session.person?.isAdministrator == true }

    // MARK: The table

    private static func columns(_ session: AppSession) -> [TableColumn<SignedInDevice>] {
        func when(_ date: Date?) -> CellContent {
            CellContent(
                date.map { session.values.time($0, now: Date()) } ?? "never",
                copyText: date?.ISO8601Format() ?? "")
        }
        var name = TableColumn<SignedInDevice>("name", "Device", sortable: true) {
            CellContent($0.name, secondary: about($0), copyText: $0.name)
        }
        name.width = 210
        var user = TableColumn<SignedInDevice>("user", "User", sortable: true) {
            CellContent($0.email)
        }
        user.width = 190
        user.leastWidth = 180
        var signedIn = TableColumn<SignedInDevice>(
            "signed-in", "Signed In", kind: .date, sortable: true
        ) { when($0.signedIn) }
        var lastUsed = TableColumn<SignedInDevice>(
            "last-used", "Last Used", kind: .date, sortable: true
        ) { when($0.lastUsed) }
        signedIn.width = 140
        lastUsed.width = 140
        return session.person?.isAdministrator == true
            ? [name, user, signedIn, lastUsed] : [name, signedIn, lastUsed]
    }

    private static func about(_ device: SignedInDevice) -> String {
        device.isThisMac ? "\(device.client) · \(DeviceWords.thisMac)" : device.client
    }

    private func spoken(_ device: SignedInDevice) -> String {
        let values = session.values
        let used = device.lastUsed.map { values.time($0, now: Date()) } ?? "never"
        return [
            device.name, Self.about(device), isAdministrator ? device.email : nil,
            "signed in \(values.time(device.signedIn, now: Date()))", "last used \(used)",
        ].compactMap(\.self).joined(separator: ", ")
    }

    private func menu(for device: SignedInDevice) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(PaneMenuItem("Rename") { [table] in table.table.beginEditing(device.id) })
        menu.addItem(PaneMenuItem("\(device.endsWith)…") { [weak self] in self?.signOut(device) })
        return menu
    }

    // MARK: What it does

    private func editors(for device: SignedInDevice) -> RowEditors {
        let field = NSTextField(string: device.name)
        field.setAccessibilityLabel("Device name")
        field.setAccessibilityIdentifier("devices.name")
        return RowEditors(cells: ["name": field]) { [model] in
            try await model.rename(device, to: field.stringValue)
        }
    }

    func rename() {
        if let device = table.selected.row { table.table.beginEditing(device.id) }
    }

    func signOut(_ device: SignedInDevice) {
        guard let window = place.window else { return }
        // This Mac's sign-in ends like any other time: here first, then on the server.
        if device.isThisMac {
            return SignOut.confirmAndSignOut(session: session, from: window)
        }
        Task {
            let question = device.question(forAdministrator: isAdministrator)
            guard
                await Alerts.confirm(
                    question, detail: DeviceWords.consequence, action: device.endsWith,
                    undoable: false, in: window)
            else { return }
            do { try await model.revoke(device) } catch {
                Alerts.show(error, title: DeviceWords.failed, in: window)
            }
        }
    }

    func connect() {
        guard let window = place.window else { return }
        ConnectDeviceSheet(model: model).present("Connect a Device", in: window)
    }
}

struct DevicesPaneView: View {
    let pane: DevicesPane

    var body: some View {
        PaneScroll {
            VStack(alignment: .leading, spacing: 12) {
                Text(DeviceWords.help(forAdministrator: pane.isAdministrator))
                    .fixedSize(horizontal: false, vertical: true)
                PaneTableView(
                    table: pane.table, rows: pane.model.devices, problem: pane.model.problem,
                    height: 280)
                HStack {
                    let device = pane.table.selected.row
                    PaneSign(
                        symbol: "minus", title: "\(device?.endsWith ?? "Revoke")…",
                        id: "devices.sign-out", action: pane.table.deleteSelected
                    )
                    .disabled(device == nil)
                    Button("Rename", action: pane.rename)
                        .disabled(device == nil)
                        .accessibilityIdentifier("devices.rename")
                    Spacer()
                    Button("Connect a Device…", action: pane.connect)
                        .accessibilityIdentifier("devices.connect")
                }
            }
        }
    }
}
