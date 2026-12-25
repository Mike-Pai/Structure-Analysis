import StructureKit
import SwiftUI

struct EditorView: View {
    @Bindable var editor: EditorState
    let library: ModelLibrary
    let modelID: UUID
    let onDeleted: () -> Void

    @State private var showsSidePanel = true
    @State private var isPanelExpanded = false
    @State private var isAddingNode = false
    @State private var isShowingHelp = false
    @State private var isConfirmingClear = false
    @State private var isRenaming = false
    @State private var newName = ""

    private var name: String { library[modelID]?.name ?? "" }
    /// 寬度夠時面板放旁邊，否則放下面。用實際可用寬度判斷，側邊欄展開或分割視窗時才不會把畫布擠掉。
    @State private var usesSidePanel = false

    var body: some View {
        content
            .onGeometryChange(for: Bool.self, of: { $0.size.width >= 600 }) { usesSidePanel = $0 }
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .background { toggleModeButton.keyboardShortcut("r").hidden() }
            .sheet(isPresented: $isAddingNode) { AddNodeSheet(editor: editor) }
            .sheet(isPresented: $isShowingHelp) { HelpSheet() }
            .confirmationDialog("清除這個模型的所有內容？", isPresented: $isConfirmingClear, titleVisibility: .visible) {
                Button("清除全部", role: .destructive) { editor.clearAll() }
            } message: {
                Text("節點、桿件、支承和載重都會移除。之後可以用「還原」恢復。")
            }
            .renameAlert(isPresented: $isRenaming, name: $newName) { library.rename(modelID, to: newName) }
            .onDisappear { library.flush() }
    }

    @ViewBuilder private var content: some View {
        if usesSidePanel {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    canvasColumn
                    if showsLegend {
                        Divider()
                        legend
                    }
                }
                if showsSidePanel {
                    Divider()
                    VStack(spacing: 0) {
                        sidePanelHeader
                        panel
                    }
                    .frame(width: 340)
                }
            }
        } else {
            GeometryReader { proxy in
                VStack(spacing: 0) {
                    canvasColumn
                    if showsBottomPanel {
                        Divider()
                        // 圖例的高度由可以捲動的面板讓出，畫布不會因此變小。
                        VStack(spacing: 0) {
                            if showsLegend { legend }
                            bottomPanelHeader
                            panel
                        }
                        .frame(height: max(proxy.size.height * (isPanelExpanded ? 0.72 : 0.42), 170) + 44)
                    }
                }
            }
        }
    }

    private var canvasColumn: some View {
        VStack(spacing: 0) {
            CanvasView(editor: editor)
            if editor.canEdit, usesSidePanel || !showsBottomPanel {
                Divider()
                EditingControls(editor: editor) { isAddingNode = true }
            }
        }
    }

    // MARK: 圖例

    private var showsLegend: Bool { editor.isResults && editor.result != nil }

    /// 放在畫布外面，才不會蓋住支承反力。
    private var legend: some View {
        CanvasLegend(editor: editor)
            .font(.caption.monospacedDigit())
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .systemBackground))
    }

    // MARK: 面板

    private var showsBottomPanel: Bool {
        editor.isResults ? editor.result != nil : (editor.selection != nil || editor.showsModelCheck)
    }

    @ViewBuilder private var panel: some View {
        if editor.isResults { ResultsPanel(editor: editor, name: name) } else { InspectorView(editor: editor) }
    }

    private var panelTitle: String {
        if editor.isResults { return name }
        return editor.selectionTitle ?? String(localized: "模型檢查")
    }

    private var bottomPanelHeader: some View {
        HStack(spacing: 0) {
            Button(isPanelExpanded ? "縮小面板" : "放大面板", systemImage: isPanelExpanded ? "chevron.down" : "chevron.up") {
                isPanelExpanded.toggle()
            }
            .frame(width: 44, height: 44)
            .contentShape(.rect)
            .accessibilityIdentifier("panel-expand")
            panelTitleText.padding(.leading, 4)
            Spacer()
            DeleteSelectionButton(editor: editor)
            if editor.canEdit {
                Button("關閉", systemImage: "xmark") {
                    editor.selection = nil
                    editor.showsModelCheck = false
                    isPanelExpanded = false
                }
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .accessibilityIdentifier("inspector-close")
            }
        }
        .labelStyle(.iconOnly)
        .padding(.horizontal, 8)
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private var sidePanelHeader: some View {
        HStack {
            panelTitleText
            Spacer()
            DeleteSelectionButton(editor: editor)
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 20)
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private var panelTitleText: some View {
        Text(verbatim: panelTitle)
            .font(.headline)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("inspector-title")
    }

    // MARK: 工具列

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("狀態", selection: $editor.mode) {
                Text("編輯").tag(EditorMode.edit)
                Text("結果").tag(EditorMode.results)
            }
            .pickerStyle(.segmented)
            .fixedSize()
            .accessibilityIdentifier("mode-picker")
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button("還原", systemImage: "arrow.uturn.backward") { UIApplication.shared.performUnlessModal(editor.undo) }
                .keyboardShortcut("z")
                .disabled(!editor.canUndo || editor.isResults)
                .accessibilityIdentifier("button-undo")
            Button("重做", systemImage: "arrow.uturn.forward") { UIApplication.shared.performUnlessModal(editor.redo) }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!editor.canRedo || editor.isResults)
                .accessibilityIdentifier("button-redo")
            if usesSidePanel {
                Button("檢閱器", systemImage: "sidebar.trailing") { UIApplication.shared.performUnlessModal { showsSidePanel.toggle() } }
                    .keyboardShortcut("i", modifiers: [.command, .option])
                    .accessibilityIdentifier("button-inspector")
            }
            moreMenu
        }
    }

    /// 選單和快速鍵共用。選單裡的按鈕要等選單打開才會註冊快速鍵，所以快速鍵另外掛在畫面上。
    private var toggleModeButton: some View {
        Button(editor.isResults ? "回到編輯" : "顯示結果", systemImage: editor.isResults ? "square.and.pencil" : "function") {
            UIApplication.shared.performUnlessModal { editor.mode = editor.isResults ? .edit : .results }
        }
    }

    private var moreMenu: some View {
        Menu("更多", systemImage: "ellipsis") {
            Section {
                Button("重新命名…", systemImage: "pencil") {
                    newName = name
                    isRenaming = true
                }
                .accessibilityIdentifier("more-rename")
                Button("複製", systemImage: "plus.square.on.square") { library.duplicate(modelID) }
                    .accessibilityIdentifier("more-duplicate")
                if let stored = library[modelID] {
                    ShareLink(item: stored.file, preview: SharePreview(stored.name)) {
                        Label("分享模型檔", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("more-share-model")
                }
                if editor.isResults, let image = ResultsImage.render(editor: editor, name: name) {
                    ShareLink(item: image, preview: SharePreview(name, image: image)) { Label("分享結果圖片", systemImage: "photo") }
                        .accessibilityIdentifier("more-share-image")
                }
            }
            Section {
                toggleModeButton
                Button("說明", systemImage: "questionmark.circle") { isShowingHelp = true }
                    .accessibilityIdentifier("more-help")
            }
            Section {
                Button("清除全部…", systemImage: "trash", role: .destructive) { isConfirmingClear = true }
                    .disabled(editor.isResults || editor.model.nodes.isEmpty)
                    .accessibilityIdentifier("more-clear-all")
            }
        }
        .accessibilityIdentifier("editor-more-menu")
    }
}

extension View {
    func renameAlert(isPresented: Binding<Bool>, name: Binding<String>, onSave: @escaping () -> Void) -> some View {
        alert("重新命名模型", isPresented: isPresented) {
            TextField("名稱", text: name).accessibilityIdentifier("rename-field")
            Button("取消", role: .cancel) {}
            Button("儲存", action: onSave).disabled(name.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }
}
