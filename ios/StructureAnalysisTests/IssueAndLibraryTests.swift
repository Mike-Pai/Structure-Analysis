import Foundation
import StructureKit
import Testing

@testable import StructureAnalysis

@MainActor
struct IssueListTests {
    private func issues(_ model: StructureModel) -> [DisplayIssue] { EditorState(model: model).issues }

    @Test func 建模途中只提示下一步而不是一堆錯誤() throws {
        var model = StructureModel(kind: .truss)
        #expect(issues(model).isEmpty)
        let a = try #require(model.addNode(x: 0, y: 0).id)
        let b = try #require(model.addNode(x: 3, y: 0).id)
        #expect(issues(model).map(\.action) == [.useTool(.member)])
        _ = model.addMember(from: a, to: b)
        #expect(issues(model).first?.action == .useTool(.support))
        #expect(issues(model).allSatisfy { $0.category != .problem })
    }

    @Test func 不穩定時指出可以移動的節點() throws {
        // 沒有斜撐的四邊形。
        var model = StructureModel(kind: .truss)
        let ids = [(0.0, 0.0), (3, 0), (3, 3), (0, 3)].compactMap { model.addNode(x: $0.0, y: $0.1).id }
        for index in 0..<4 { _ = model.addMember(from: ids[index], to: ids[(index + 1) % 4]) }
        model.setSupport(.pin, at: ids[0])
        model.setSupport(.rollerX, at: ids[1])
        model.setLoad(fx: 1, fy: 0, m: 0, at: ids[2])
        let editor = EditorState(model: model)
        #expect(editor.result == nil)
        let issue = try #require(editor.issues.first)
        #expect(issue.category == .problem)
        guard case .select(.node(let node)) = issue.action else {
            Issue.record("應該指向一個節點")
            return
        }
        #expect(ids.contains(node))
    }

    @Test(arguments: ExampleLibrary.all)
    func 範例都可以直接計算而且沒有提醒(example: Example) {
        let editor = EditorState(model: example.model)
        #expect(editor.result != nil)
        #expect(editor.issues.isEmpty)
        #expect(!ExampleCatalog.detail(for: example).isEmpty)
        #expect(ExampleCatalog.title(for: example) != example.id)
    }
}

@MainActor
struct ModelLibraryTests {
    private let directory = URL.temporaryDirectory.appending(path: "library-tests-\(UUID().uuidString)")

    @Test func 存檔後重新讀取內容相同() throws {
        let example = try #require(ExampleLibrary.example(id: "beam-two-span"))
        let library = ModelLibrary(directory: directory)
        let stored = library.add(example.model, name: "作業一")
        library.flush()
        let reloaded = ModelLibrary(directory: directory)
        #expect(reloaded[stored.id]?.model == example.model)
        #expect(reloaded[stored.id]?.name == "作業一")
        reloaded.delete(stored.id)
        #expect(ModelLibrary(directory: directory).models.isEmpty)
        try FileManager.default.removeItem(at: directory)
    }

    @Test func 同名會自動加編號而空白名稱不接受() {
        let library = ModelLibrary(directory: directory)
        let first = library.add(StructureModel(kind: .truss), name: "桁架")
        #expect(library.add(StructureModel(kind: .truss), name: "桁架").name == "桁架 2")
        library.rename(first.id, to: "   ")
        #expect(library[first.id]?.name == "桁架")
    }

    @Test func 匯出再匯入內容不變() throws {
        let library = ModelLibrary(directory: directory)
        let example = try #require(ExampleLibrary.example(id: "truss-roof"))
        let file = ModelFile(name: "屋頂/測試", model: example.model)
        #expect(file.filename == "屋頂-測試.structure")
        let imported = try library.importModel(from: file.data(), filename: file.filename)
        #expect(imported.model == example.model)
        #expect(imported.name == "屋頂-測試")
    }

    @Test func 壞檔案會說明原因而且不會加入清單() {
        let library = ModelLibrary(directory: directory)
        #expect(throws: ImportError.self) { try library.importModel(from: Data("hello".utf8), filename: "a.json") }
        var model = StructureModel(kind: .truss)
        model.nodes = [Node(id: 1, x: 0, y: 0), Node(id: 1, x: 1, y: 0)]
        #expect(throws: ImportError.self) {
            try library.importModel(from: ModelFile(name: "x", model: model).data(), filename: "x.structure")
        }
        #expect(library.models.isEmpty)
    }
}

struct FormattingTests {
    @Test(arguments: [
        (0.0, "0"), (12.5, "12.5"), (-7.5, "−7.5"), (24.0370, "24.04"), (1e-15, "0"), (0.00041667, "4.167×10⁻⁴"), (0.00099999, "1×10⁻³"),
        (123_456, "1.235×10⁵"),
    ])
    func 四位有效數字(value: Double, expected: String) {
        #expect(ValueFormatter.string(value) == expected)
    }

    @Test(arguments: [("2.5", 2.5), (" -3 ", -3), ("−4", -4), ("1e3", 1000)])
    func 解析輸入(text: String, expected: Double) {
        #expect(ValueFormatter.parse(text) == expected)
    }

    @Test(arguments: ["", "abc", "nan", "inf", "1..2"])
    func 不是數字就拒絕(text: String) {
        #expect(ValueFormatter.parse(text) == nil)
    }

    @Test func 大小方向與分量互換() {
        #expect(LoadValue(magnitude: 10, angle: 270) == LoadValue(fx: 0, fy: -10))
        #expect(LoadValue(magnitude: 10, angle: -90) == LoadValue(fx: 0, fy: -10))
        let load = LoadValue(magnitude: 5, angle: 30)
        #expect(abs(load.magnitude - 5) < 1e-12 && abs(load.angle - 30) < 1e-9)
        #expect(LoadValue(fx: 0, fy: -10).summary == "↓ 10 kN")
    }

    @Test func 梁圖表的最大值與內插() throws {
        let example = try #require(ExampleLibrary.example(id: "beam-simply-supported"))
        let data = BeamChartData(try Analysis.solve(example.model))
        let peak = try #require(data.peak(.moment))
        #expect(abs(peak.moment - 15) < 1e-9, "PL/4")
        #expect(abs(peak.x - 3) < 1e-9)
        #expect(abs(try #require(data.value(.moment, at: 1.5)) - 7.5) < 1e-9)
        #expect(abs(try #require(data.value(.shear, at: 3)) + 5) < 1e-9, "節點上取右側")
        #expect(data.value(.moment, at: 7) == nil)
    }
}

@MainActor
struct ResultsOutputTests {
    @Test(arguments: ExampleLibrary.all)
    func 結果文字不含浮點雜訊(example: Example) throws {
        let text = ResultsText(model: example.model, result: try Analysis.solve(example.model)).tabSeparated(name: "測試")
        #expect(!text.contains("×10⁻¹") && !text.contains("−0\t"), "\(text)")
        // 標題跟著介面語言走（英文是 Support Reactions），所以和目前語言的翻譯比。
        #expect(text.contains(String(localized: "支承反力")))
    }

    @Test func 可以輸出分享用的結果圖片() throws {
        for id in ["truss-warren", "beam-two-span"] {
            let example = try #require(ExampleLibrary.example(id: id))
            let editor = EditorState(model: example.model, mode: .results)
            let result = try #require(editor.result)
            let image = try #require(ResultsImage.renderer(editor: editor, result: result, name: id).uiImage)
            #expect(image.size.width == 600)
            // 放進測試附件之外的暫存檔，方便人工檢查版面。
            if let directory = ProcessInfo.processInfo.environment["RESULT_IMAGE_DIR"] {
                try image.pngData()?.write(to: URL(filePath: directory).appending(path: "\(id).png"))
            }
        }
    }
}

@MainActor
struct LimitTests {
    @Test func 節點數有上限() {
        var model = StructureModel(kind: .beam)
        for x in 0..<IssueList.maximumNodeCount { _ = model.addBeamNode(x: Double(x)) }
        #expect(IssueList.importRejection(for: model) == nil)
        let editor = EditorState(model: model)
        #expect(editor.addNode(x: -5, y: 0) == IssueList.nodeLimitMessage)
        #expect(editor.model.nodes.count == IssueList.maximumNodeCount)
        _ = model.addBeamNode(x: -5)
        #expect(IssueList.importRejection(for: model) == IssueList.nodeLimitMessage)
    }

    @Test func 位移太大才提醒小變形假設() throws {
        for example in ExampleLibrary.all {
            #expect(!DeformationScale.exceedsSmallDisplacement(for: example.model, result: try Analysis.solve(example.model)))
        }
        var model = try #require(ExampleLibrary.example(id: "beam-two-span")).model
        for member in model.members { _ = model.updateMember(member.id, inertia: 1) }
        #expect(DeformationScale.exceedsSmallDisplacement(for: model, result: try Analysis.solve(model)))
    }
}
