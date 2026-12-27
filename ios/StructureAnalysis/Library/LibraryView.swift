import StructureKit
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    let library: ModelLibrary
    @Binding var selection: UUID?
    /// 打開模型；第二個參數是要用的狀態。
    let open: (UUID, EditorMode) -> Void
    let importFile: (URL) -> Void

    @State private var isShowingExamples = false
    @State private var isShowingAutoDesign = false
    @State private var isShowingHelp = false
    @State private var isImporting = false
    @State private var renaming: UUID?
    @State private var newName = ""
    @State private var deleting: StoredModel?

    var body: some View {
        List(selection: $selection) {
            ForEach(Array(library.models.enumerated()), id: \.element.id) { index, stored in
                NavigationLink(value: stored.id) { LibraryRow(stored: stored) }
                    .accessibilityIdentifier("library-row-\(index)")
                    .contextMenu { rowActions(stored) }
                    .swipeActions(allowsFullSwipe: false) {
                        Button("刪除", systemImage: "trash") { deleting = stored }.tint(.red)
                    }
            }
        }
        .accessibilityIdentifier("library-list")
        .overlay { if library.models.isEmpty { emptyState } }
        .navigationTitle("模型")
        .toolbar { toolbar }
        .sheet(isPresented: $isShowingExamples) {
            ExamplesSheet { example in
                isShowingExamples = false
                open(library.add(example.model, name: ExampleCatalog.title(for: example)).id, .results)
            }
        }
        .sheet(isPresented: $isShowingAutoDesign) {
            AutoDesignSheet { design in
                isShowingAutoDesign = false
                open(library.add(design.model, name: AutoDesignText.modelName(design)).id, .results)
            }
        }
        .sheet(isPresented: $isShowingHelp) { HelpSheet() }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.structureModel, .json]) { result in
            if case .success(let url) = result { importFile(url) }
        }
        .renameAlert(isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), name: $newName) {
            if let renaming { library.rename(renaming, to: newName) }
        }
        .confirmationDialog(
            "刪除「\(deleting?.name ?? "")」？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible, presenting: deleting
        ) { stored in
            Button("刪除模型", role: .destructive) {
                if selection == stored.id { selection = nil }
                library.delete(stored.id)
            }
        } message: { _ in
            Text("這個模型會永久刪除，無法還原。")
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("說明", systemImage: "questionmark.circle") { isShowingHelp = true }.accessibilityIdentifier("library-help")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu("新增", systemImage: "plus") {
                Section {
                    Button("新增桁架") { create(.truss) }.accessibilityIdentifier("library-new-truss")
                    Button("新增梁") { create(.beam) }.accessibilityIdentifier("library-new-beam")
                }
                Section {
                    Button("自動蓋橋…") { isShowingAutoDesign = true }.accessibilityIdentifier("library-auto-design")
                }
                Section {
                    Button("範例…") { isShowingExamples = true }.accessibilityIdentifier("library-open-examples")
                    Button("從檔案匯入…") { isImporting = true }.accessibilityIdentifier("library-import")
                }
            }
            .accessibilityIdentifier("library-add-menu")
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("還沒有模型", systemImage: "point.3.connected.trianglepath.dotted")
        } description: {
            Text("建立桁架或梁，或先打開一個範例看看。")
        } actions: {
            VStack(spacing: 12) {
                Button {
                    create(.truss)
                } label: {
                    Text("新增桁架").frame(maxWidth: 220)
                }
                .buttonStyle(.borderedProminent).accessibilityIdentifier("library-empty-new-truss")
                Button {
                    create(.beam)
                } label: {
                    Text("新增梁").frame(maxWidth: 220)
                }
                .buttonStyle(.bordered).accessibilityIdentifier("library-empty-new-beam")
                Button {
                    isShowingAutoDesign = true
                } label: {
                    Text("自動蓋橋").frame(maxWidth: 220)
                }
                .buttonStyle(.bordered).accessibilityIdentifier("library-empty-auto-design")
                Button {
                    isShowingExamples = true
                } label: {
                    Text("瀏覽範例").frame(maxWidth: 220)
                }
                .buttonStyle(.bordered).accessibilityIdentifier("library-empty-examples")
            }
            .controlSize(.large)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library-empty")
    }

    @ViewBuilder private func rowActions(_ stored: StoredModel) -> some View {
        Button("重新命名…", systemImage: "pencil") {
            newName = stored.name
            renaming = stored.id
        }
        Button("複製", systemImage: "plus.square.on.square") { library.duplicate(stored.id) }
        ShareLink(item: stored.file, preview: SharePreview(stored.name)) { Label("分享…", systemImage: "square.and.arrow.up") }
        Button("刪除", systemImage: "trash", role: .destructive) { deleting = stored }
    }

    private func create(_ kind: StructureKind) { open(library.addNew(kind).id, .edit) }
}

private struct LibraryRow: View {
    let stored: StoredModel

    var body: some View {
        HStack(spacing: 12) {
            ModelDrawing(model: stored.model)
                .frame(width: 56, height: 44)
                .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: stored.name).font(.headline)
                Text(verbatim: stored.summary).font(.subheadline).foregroundStyle(.secondary)
                Text(stored.modifiedAt, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct ExamplesSheet: View {
    let onSelect: (Example) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                section("桁架", .truss)
                section("梁", .beam)
            }
            .accessibilityIdentifier("examples-list")
            .navigationTitle("範例")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.accessibilityIdentifier("examples-cancel")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func section(_ title: LocalizedStringKey, _ kind: StructureKind) -> some View {
        Section(title) {
            ForEach(ExampleLibrary.all.filter { $0.kind == kind }) { example in
                Button {
                    onSelect(example)
                } label: {
                    HStack(spacing: 12) {
                        ModelDrawing(model: example.model)
                            .frame(width: 56, height: 44)
                            .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: ExampleCatalog.title(for: example)).foregroundStyle(Color.primary)
                            Text(verbatim: ExampleCatalog.detail(for: example)).font(.footnote).foregroundStyle(Color.secondary)
                        }
                    }
                }
                .accessibilityIdentifier("examples-row-\(example.id)")
            }
        }
    }
}

enum ExampleCatalog {
    static func title(for example: Example) -> String {
        switch example.id {
        case "truss-poster": String(localized: "3-4-5 三角桁架")
        case "truss-warren": String(localized: "華倫桁架")
        case "truss-roof": String(localized: "屋頂桁架")
        case "truss-braced-panel": String(localized: "交叉斜撐方框")
        case "beam-poster": String(localized: "外伸梁")
        case "beam-simply-supported": String(localized: "簡支梁")
        case "beam-cantilever": String(localized: "懸臂梁")
        case "beam-two-span": String(localized: "兩跨連續梁")
        case "beam-fixed-fixed": String(localized: "兩端固定梁")
        default: example.id
        }
    }

    static func detail(for example: Example) -> String {
        switch example.id {
        case "truss-poster": String(localized: "兩支桿件、兩個鉸支承，節點受 10 kN 向下。")
        case "truss-warren": String(localized: "跨度 12 m，下弦兩個節點各受 20 kN。")
        case "truss-roof": String(localized: "跨度 8 m、屋脊高 3 m，上弦三個節點受力。")
        case "truss-braced-panel": String(localized: "3 m 見方、兩支對角桿，一次靜不定。")
        case "beam-poster": String(localized: "兩個支承相距 2 m，自由端受 5 kN。")
        case "beam-simply-supported": String(localized: "跨度 6 m，中點受 10 kN。")
        case "beam-cantilever": String(localized: "長 3 m，自由端受 5 kN。")
        case "beam-two-span": String(localized: "每跨 4 m，跨中各受 10 kN。")
        case "beam-fixed-fixed": String(localized: "跨度 4 m，中點受 10 kN。")
        default: ""
        }
    }
}
