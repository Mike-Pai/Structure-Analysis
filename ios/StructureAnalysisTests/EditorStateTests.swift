import CoreGraphics
import StructureKit
import Testing

@testable import StructureAnalysis

@MainActor
struct EditorStateTests {
    private func makeEditor(_ kind: StructureKind) -> EditorState {
        let editor = EditorState(model: StructureModel(kind: kind))
        editor.canvasResized(to: CGSize(width: 400, height: 600))
        return editor
    }

    private func makeEditor(example id: String) throws -> EditorState {
        let editor = EditorState(model: try #require(ExampleLibrary.example(id: id)).model)
        editor.canvasResized(to: CGSize(width: 400, height: 600))
        return editor
    }

    private func tap(_ editor: EditorState, _ x: Double, _ y: Double) {
        editor.tap(at: editor.viewport.toScreen(x: x, y: y))
    }

    private func drag(_ editor: EditorState, from: (Double, Double), to: (Double, Double)) {
        let start = editor.viewport.toScreen(x: from.0, y: from.1)
        let end = editor.viewport.toScreen(x: to.0, y: to.1)
        editor.beginDrag(at: start)
        editor.updateDrag(to: end, delta: CGSize(width: end.x - start.x, height: end.y - start.y))
        editor.endDrag(cancelled: false)
    }

    @Test func 從空白畫布點兩下就有第一支桿件() {
        let editor = makeEditor(.truss)
        #expect(editor.tool == .member)
        tap(editor, 0, 0)
        tap(editor, 3, 0)
        #expect(editor.model.nodes.count == 2)
        #expect(editor.model.members.count == 1)
        #expect(editor.memberStart == nil)
    }

    @Test func 拖曳拉線會連到既有節點或建立新節點() {
        let editor = makeEditor(.truss)
        tap(editor, 0, 0)
        tap(editor, 3, 0)
        drag(editor, from: (3, 0), to: (3, 4))
        drag(editor, from: (3, 4), to: (0, 0))
        #expect(editor.model.nodes.count == 3)
        #expect(editor.model.members.count == 3)
        drag(editor, from: (0, 0), to: (3, 4))
        #expect(editor.model.members.count == 3, "同一對節點不能有兩支桿件")
        #expect(editor.notice != nil)
    }

    @Test func 完整流程可以算出海報題目的答案() throws {
        let editor = makeEditor(.truss)
        // 海報題目：節點 (0,0) 受 10 kN 向下，接到 (3,4) 與 (3,0) 兩個鉸支承。
        tap(editor, 0, 0)
        tap(editor, 3, 4)
        tap(editor, 0, 0)
        tap(editor, 3, 0)
        editor.tool = .support
        tap(editor, 3, 4)
        tap(editor, 3, 0)
        editor.tool = .load
        tap(editor, 0, 0)
        editor.mode = .results
        let result = try #require(editor.result)
        #expect(abs(result.members[0].axial - 12.5) < 1e-9)
        #expect(abs(result.members[1].axial + 7.5) < 1e-9)
    }

    @Test func 每個動作都能逐步還原與重做() throws {
        let editor = try makeEditor(example: "truss-warren")
        let original = editor.model
        editor.delete(.node(2))
        editor.moveNode(1, toX: -1, y: 0)
        editor.setSupport(.rollerY, at: 5)
        editor.setLoad(fx: 3, fy: 0, m: 0, at: 6)
        editor.updateMember(1, area: 25)
        editor.applyPropertiesToAll(from: 1)
        editor.clearAll()
        let final = editor.model
        for _ in 0..<7 { editor.undo() }
        #expect(editor.model == original)
        #expect(!editor.canUndo)
        for _ in 0..<7 { editor.redo() }
        #expect(editor.model == final)
        #expect(!editor.canRedo)
    }

    @Test func 沒有改變的動作不會留下還原步驟() throws {
        let editor = try makeEditor(example: "truss-warren")
        editor.setSupport(.pin, at: 1)
        editor.moveNode(1, toX: 0, y: 0)
        #expect(!editor.canUndo)
    }

    @Test func 結果狀態不能改模型() throws {
        let editor = try makeEditor(example: "truss-warren")
        let original = editor.model
        editor.mode = .results
        editor.tool = .node
        tap(editor, 6, 6)
        editor.delete(.node(1))
        editor.nudge(dx: 1, dy: 0)
        editor.undo()
        #expect(editor.model == original)
        tap(editor, 0, 0)
        #expect(editor.selection == .node(1), "仍然可以點選查看數值")
    }

    @Test func 沒選取的節點拖曳時只會平移畫布() throws {
        let editor = try makeEditor(example: "truss-warren")
        drag(editor, from: (0, 0), to: (1, 1))
        #expect(!editor.canUndo)
        editor.selection = .node(1)
        drag(editor, from: (0, 0), to: (-2, 0))
        #expect(editor.model.node(id: 1)?.x == -2)
    }

    @Test func 節點不能移到另一個節點上() throws {
        let editor = try makeEditor(example: "truss-warren")
        let target = try #require(editor.model.node(id: 2))
        #expect(editor.moveNode(1, toX: target.x, y: target.y) != nil)
        #expect(!editor.canUndo)
    }

    @Test func 梁的節點自動連成梁段而且刪除中間節點會合併() {
        let editor = makeEditor(.beam)
        #expect(editor.tool == .node)
        for x in [0.0, 6, 3] { tap(editor, x, 0.4) }
        #expect(editor.model.members.count == 2)
        #expect(editor.model.nodes.allSatisfy { $0.y == 0 })
        editor.delete(.node(3))
        #expect(editor.model.members.count == 1)
        editor.delete(.member(editor.model.members[0].id))
        #expect(editor.model.members.count == 1, "梁段不能單獨刪除")
        #expect(editor.moveNode(1, toX: 7, y: 0) != nil, "不能越過相鄰節點")
    }

    @Test func 載重工具不會蓋掉已有的載重() throws {
        let editor = try makeEditor(example: "truss-warren")
        let before = editor.model.load(at: 2)
        editor.tool = .load
        tap(editor, 4, 0)
        #expect(editor.model.load(at: 2) == before)
        #expect(editor.selection == .node(2))
    }

    @Test func 載重工具記得上次輸入的值() throws {
        let editor = makeEditor(.truss)
        tap(editor, 0, 0)
        tap(editor, 3, 0)
        editor.setLoad(fx: 7, fy: 0, m: 0, at: 1)
        editor.tool = .load
        tap(editor, 3, 0)
        #expect(editor.model.load(at: 2)?.fx == 7)
    }

    @Test func 變形倍率不超過模型大小的百分之八() throws {
        for example in ExampleLibrary.all {
            let result = try Analysis.solve(example.model)
            let scale = DeformationScale.automatic(for: example.model, result: result)
            let bounds = try #require(example.model.bounds)
            let ratio = scale * result.maxAbsDisplacement / hypot(bounds.width, bounds.height)
            #expect(ratio <= 0.08 * (1 + 1e-9))
            #expect(ratio > 0.03, "\(example.id) 的變形要看得出來")
        }
    }
}
