import StructureKit
import SwiftUI

@main
struct StructureAnalysisApp: App {
    @State private var library = LaunchOptions.current.makeLibrary()

    var body: some Scene {
        WindowGroup { RootView(library: library) }
    }
}

/// UI 測試用的啟動參數；一般啟動時全部沒有作用。
struct LaunchOptions {
    var isTesting = false
    var seeds: [String] = []
    var importJSON: String?
    /// 自動蓋橋改用照編號放桿件的替身模型，用來測試「沒有通過檢查」的畫面。
    var usesIndexOrderPolicy = false

    static let current: LaunchOptions = {
        var options = LaunchOptions()
        #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            options.isTesting = arguments.contains("-ui-testing")
            if let index = arguments.firstIndex(of: "-ui-testing-seed"), index + 1 < arguments.count {
                options.seeds = arguments[index + 1].split(separator: ",").map(String.init)
            }
            options.importJSON = ProcessInfo.processInfo.environment["UI_TESTING_IMPORT_JSON"]
            options.usesIndexOrderPolicy = arguments.contains("-ui-testing-index-order-policy")
        #endif
        return options
    }()

    func makeLibrary() -> ModelLibrary {
        guard isTesting else { return ModelLibrary(directory: ModelLibrary.defaultDirectory) }
        UIView.setAnimationsEnabled(false)
        let library = ModelLibrary(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
        for id in seeds.reversed() {
            if let example = ExampleLibrary.example(id: id) { library.add(example.model, name: ExampleCatalog.title(for: example)) }
        }
        return library
    }
}

struct RootView: View {
    @Bindable var library: ModelLibrary
    @Environment(\.scenePhase) private var scenePhase
    @SceneStorage("openModelID") private var storedID = ""
    @SceneStorage("editorMode") private var storedMode = EditorMode.edit.rawValue
    @State private var selection: UUID?
    @State private var editor: EditorState?
    @State private var pendingMode: EditorMode?
    @State private var importError: ImportError?
    @State private var didRestore = false
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @State private var isNarrow = false

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            LibraryView(library: library, selection: $selection, open: open, importFile: importFile)
        } detail: {
            // 編輯器自己沒有子頁面；用 NavigationStack 讓工具列在每種寬度都正確顯示。
            NavigationStack {
                if let selection, let editor, library[selection] != nil {
                    EditorView(editor: editor, library: library, modelID: selection) { self.selection = nil }.id(selection)
                } else {
                    ContentUnavailableView("選擇一個模型", systemImage: "square.on.square.dashed", description: Text("從側邊欄選一個模型，或新增一個。"))
                        .accessibilityIdentifier("library-detail-empty")
                }
            }
        }
        .background { shortcuts }
        .onGeometryChange(for: Bool.self, of: { $0.size.width < 1000 }) { isNarrow = $0 }
        .onAppear(perform: restore)
        .onChange(of: selection) { _, id in load(id) }
        .onChange(of: editor?.mode) { _, mode in if let mode { storedMode = mode.rawValue } }
        .onChange(of: scenePhase) { _, phase in if phase != .active { library.flush() } }
        .onOpenURL(perform: importFile)
        .alert(
            "無法匯入「\(importError?.filename ?? "")」", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })
        ) {
            Button("好") {}
        } message: {
            Text(verbatim: importError?.reason ?? "")
        }
        .alert("無法儲存", isPresented: Binding(get: { library.saveError != nil }, set: { if !$0 { library.saveError = nil } })) {
            Button("好") {}
        } message: {
            Text(verbatim: library.saveError ?? "")
        }
    }

    /// 選單裡的按鈕要等選單打開才會註冊快速鍵，所以另外放在畫面上，不用先打開選單。
    private var shortcuts: some View {
        Group {
            Button("新增桁架") { addFromKeyboard(.truss) }.keyboardShortcut("n")
            Button("新增梁") { addFromKeyboard(.beam) }.keyboardShortcut("n", modifiers: [.command, .shift])
        }
        .hidden()
    }

    /// 已經開著同一種空白模型時不再新增，按住快速鍵不放才不會多出一串模型。
    private func addFromKeyboard(_ kind: StructureKind) {
        if UIApplication.shared.isShowingModal { return }
        if let editor, editor.canEdit, editor.kind == kind, editor.model.nodes.isEmpty { return }
        open(library.addNew(kind).id, .edit)
    }

    private func open(_ id: UUID, _ mode: EditorMode) {
        pendingMode = mode
        selection = id
    }

    private func load(_ id: UUID?) {
        library.flush()
        storedID = id?.uuidString ?? ""
        guard let id, let stored = library[id] else {
            editor = nil
            return
        }
        let editor = EditorState(model: stored.model, mode: pendingMode ?? .edit)
        pendingMode = nil
        editor.onChange = { [weak library] in library?.update(id, model: $0) }
        self.editor = editor
        // 窄視窗放不下三欄；開啟模型後把空間讓給畫布。
        if isNarrow { columnVisibility = .detailOnly }
    }

    /// 回到上次開啟的模型與狀態。
    private func restore() {
        guard !didRestore else { return }
        didRestore = true
        if let id = UUID(uuidString: storedID), library[id] != nil { open(id, EditorMode(rawValue: storedMode) ?? .edit) }
        if let json = LaunchOptions.current.importJSON { importData(Data(json.utf8), filename: "test.structure") }
    }

    private func importFile(_ url: URL) {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            importError = ImportError(filename: url.lastPathComponent, reason: String(localized: "讀不到這個檔案。"))
            return
        }
        importData(data, filename: url.lastPathComponent)
    }

    private func importData(_ data: Data, filename: String) {
        do {
            open(try library.importModel(from: data, filename: filename).id, .edit)
        } catch {
            importError = error
        }
    }
}
