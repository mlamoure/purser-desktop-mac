import AppKit
import PurserKit
import SwiftUI

/// The Categories pane: the tree, edited in place, and the AI that files into it.
@Observable final class CategoriesPane: PaneHandling {
    enum Part: String, CaseIterable {
        case categories = "Categories"
        case ai = "AI Categorization"
    }

    let model: CategoriesModel
    let work = PaneWork()
    var part = Part.categories
    var selection: CategoryNode? { list.selected.row }

    @ObservationIgnored let session: AppSession
    @ObservationIgnored let list: PaneTable<CategoryNode>
    var table: TableController<CategoryNode> { list.table }
    @ObservationIgnored private var hasOpened = false
    /// A new category to select once the tree has it.
    @ObservationIgnored private var added: String?

    static func make(_ session: AppSession) -> NSViewController {
        SettingsPaneController(session, height: 600) {
            CategoriesModel(session: session).map { CategoriesPane($0, session) }
        } content: {
            CategoriesView(pane: $0)
        }
    }

    init(_ model: CategoriesModel, _ session: AppSession) {
        self.model = model
        self.session = session
        list = PaneTable(
            name: "settings.categories", label: "Categories", defaults: session.preferences,
            columns: Self.columns, children: { $0.children }, words: ("group", "groups"),
            empty: "")
        table.typeSelect = { $0.name }
        table.spoken = { $0.about.isEmpty ? $0.name : "\($0.name), \($0.about)" }
        table.editors = { [weak self] in self?.editors($0) }
        table.rowMenu = { [weak self] in self?.menu(for: $0) }
        table.statusText = { [weak self] _ in
            let count = (self?.model.roots ?? []).reduce(0) { $0 + $1.lines.count - 1 }
            return count == 1 ? "1 category" : "\(count.formatted()) categories"
        }
        work.follow {
            _ = model.roots
        } fill: { [weak self] in
            self?.fill()
        }
    }

    func resume() { model.resume() }
    func pause() { model.pause() }

    // MARK: The tree

    private static var columns: [TableColumn<CategoryNode>] {
        var name = TableColumn<CategoryNode>("name", "Name") { category in
            guard category.isRoot else { return CellContent(category.name) }
            let isIncome = category.path.hasPrefix("income")
            return CellContent(category.name, secondary: isIncome ? "income" : "expense")
        }
        name.width = 230
        var about = TableColumn<CategoryNode>("about", "Description") {
            CellContent($0.about, color: .secondaryLabelColor, help: $0.about)
        }
        about.width = 420
        return [
            name, about,
            TableColumn("path", "Path", hidden: true) {
                CellContent($0.path, color: .secondaryLabelColor)
            },
        ]
    }

    func fill() {
        if !hasOpened, !model.roots.isEmpty {
            hasOpened = true
            for root in model.roots { table.openPaths.insert([root.id]) }
        }
        if !model.roots.isEmpty { list.show(model.roots) }
        if let added, model.roots.flatMap(\.lines).contains(where: { $0.id == added }) {
            self.added = nil
            table.select(added, scroll: true)
        }
        table.refreshStatus()
    }

    private func editors(_ category: CategoryNode) -> RowEditors? {
        guard canEdit(category) else { return nil }
        let name = NSTextField(string: category.name)
        name.setAccessibilityLabel("Name")
        let about = NSTextField(string: category.about)
        about.placeholderString = "Description for the classifier…"
        about.setAccessibilityLabel("Description")
        return RowEditors(cells: ["name": name, "about": about]) { [weak self] in
            guard let self,
                let edit = CategoryEdit(category, name: name.stringValue, about: about.stringValue)
            else { return }
            if let problem = edit.problem { throw FieldProblem("name", problem) }
            guard let window = work.window else { return try await model.save(edit) }
            try await UndoableWrite.irreversibly(in: window) { [model] in
                try await model.save(edit)
            }
        }
    }

    private func menu(for categories: [CategoryNode]) -> NSMenu? {
        guard let category = categories.first, model.canWrite else { return nil }
        let menu = NSMenu()
        menu.addItem(
            PaneMenuItem("Edit", isOn: canEdit(category)) { [weak self] in
                self?.table.beginEditing(category.id)
            })
        menu.addItem(
            PaneMenuItem("New Category Under This…", isOn: category.canHoldMore) { [weak self] in
                self?.add(under: category)
            })
        menu.addItem(.separator())
        menu.addItem(
            PaneMenuItem("Delete…", isOn: canDelete(category)) { [weak self] in
                self?.delete(category)
            })
        return menu
    }

    // MARK: Commands

    private func canEdit(_ category: CategoryNode?) -> Bool {
        model.canWrite && category?.isRoot == false
    }

    func canDelete(_ category: CategoryNode?) -> Bool { !work.isBusy && canEdit(category) }

    /// Where + puts a new category: in the selected one, or beside it at the lowest level.
    private var parent: CategoryNode? {
        guard let selection else { return model.roots.first }
        if selection.canHoldMore { return selection }
        return model.roots.flatMap(\.lines).first { $0.children.contains { $0.id == selection.id } }
    }

    var canAdd: Bool { model.canWrite && !work.isBusy && parent != nil }

    func canPerform(_ command: CommandID) -> Bool {
        command == .delete && part == .categories && canDelete(selection)
    }

    func perform(_ command: CommandID) { if command == .delete { delete(selection) } }

    func add() { if let parent { add(under: parent) } }

    private func add(under parent: CategoryNode) {
        guard let window = work.window else { return }
        let parents = model.roots.flatMap(\.lines).filter(\.canHoldMore)
        NewCategorySheet(new: NewCategory(under: parent), parents: parents) {
            [weak self, model, work] new in
            var id: String?
            try await work.commit { id = try await model.add(new) }
            self?.added = id
            self?.fill()
        }
        .environment(\.values, session.values)
        .present(in: window)
    }

    func delete(_ category: CategoryNode?) {
        guard canDelete(category), let category else { return }
        work.ask(
            "Delete “\(category.name)”?", detail: "Only possible while unused.", action: "Delete"
        ) { [model, work] in
            work.run("“\(category.name)” could not be deleted.") {
                try await model.delete(category)
                return nil
            }
        }
    }

    // MARK: Settings

    func save(reviews: Bool) {
        work.apply("The setting could not be saved.") { [model] in
            try await model.save(reviewsUncategorized: reviews)
        }
    }

    func save(limit: String) async throws -> String? {
        var problem: String?
        try await work.commit { [model] in problem = try await model.save(limit: limit) }
        return problem
    }

    func save(confidence: String) async throws -> String? {
        var problem: String?
        try await work.commit { [model] in problem = try await model.save(confidence: confidence) }
        return problem
    }

    func showProvider() {
        guard let window = work.window, let form = model.providerForm() else { return }
        AIProviderSheet(form: form, model: model, work: work)
            .environment(\.values, session.values)
            .presentPrivately("AI Provider", in: window)
    }
}

struct CategoriesView: View {
    @Bindable var pane: CategoriesPane

    private var model: CategoriesModel { pane.model }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // The AI's settings are an administrator's, and a member does not see them.
            if model.isAdministrator {
                Picker("Show", selection: $pane.part) {
                    ForEach(CategoriesPane.Part.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .frame(maxWidth: .infinity)
            }
            switch pane.part {
            case .categories: categories
            case .ai: AICategorizationView(pane: pane)
            }
        }
        .padding(20)
    }

    private var categories: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingHelp(CategoryWords.help)
            if let failure = model.failure, !model.hasRead { FailureView(words: failure) }
            VStack(alignment: .leading, spacing: 6) {
                PaneTableView(table: pane.list, rows: nil, problem: nil, height: nil)
                HStack {
                    if model.canWrite {
                        ListButtons(
                            add: ("New Category", pane.canAdd, pane.add),
                            remove: (
                                "Delete Category", pane.canDelete(pane.selection),
                                { pane.delete(pane.selection) }
                            ))
                    }
                    if pane.work.isBusy {
                        ProgressView().controlSize(.small).accessibilityLabel("Working")
                    }
                }
            }
            if let config = model.config {
                Toggle(
                    CategoryWords.review,
                    isOn: Binding {
                        config.reviewsUncategorized
                    } set: {
                        pane.save(reviews: $0)
                    })
                SettingHelp(CategoryWords.reviewHelp)
            }
        }
    }
}

/// Asks for a new category's name, and where it belongs.
private struct NewCategorySheet: View {
    @State var new: NewCategory
    let parents: [CategoryNode]
    let save: (NewCategory) async throws -> Void

    var body: some View {
        FormSheet(
            title: "New Category", action: "Create Category", field: { _ in "name" },
            isReady: { _ in new.isReady }, save: { try await save(new) }
        ) {
            FormRow("Name", field: "name") {
                TextField("Name", text: $new.name)
            }
            Picker(
                "Under",
                selection: Binding {
                    new.parent.id
                } set: { id in
                    guard let chosen = parents.first(where: { $0.id == id }) else { return }
                    var moved = NewCategory(under: chosen)
                    (moved.name, moved.about) = (new.name, new.about)
                    new = moved
                }
            ) {
                ForEach(parents) { parent in
                    // A group stands under its root, as in the outline.
                    Text((parent.isRoot ? "" : "    ") + parent.name).tag(parent.id)
                }
            }
            .accessibilityLabel("Under")
            TextField(
                "Description", text: $new.about,
                prompt: Text("Description for the classifier…"), axis: .vertical
            )
            .lineLimit(2...4)
            .accessibilityLabel("Description")
        }
        .frame(width: 440)
    }
}
