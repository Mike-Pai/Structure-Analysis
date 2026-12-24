import CoreGraphics
import StructureKit
import Testing

@testable import StructureAnalysis

struct ViewportTests {
    private func makeViewport(scale: Double = 48) -> CanvasViewport {
        var viewport = CanvasViewport()
        viewport.size = CGSize(width: 400, height: 600)
        viewport.reset(for: .truss)
        viewport.scale = scale
        return viewport
    }

    @Test func 螢幕與世界座標可以互換() {
        let viewport = makeViewport()
        let world = viewport.toWorld(viewport.toScreen(x: 3.25, y: -1.5))
        #expect(abs(world.x - 3.25) < 1e-9)
        #expect(abs(world.y + 1.5) < 1e-9)
        #expect(viewport.toScreen(x: 0, y: 1).y < viewport.toScreen(x: 0, y: 0).y, "世界座標 y 向上")
    }

    @Test(arguments: [4.0, 10, 33, 48, 64, 200, 800])
    func 格距是一二五數列而且螢幕上至少32點(scale: Double) {
        let step = makeViewport(scale: scale).gridStep
        #expect(step * scale >= 32 * (1 - 1e-9))
        let mantissa = step / pow(10, floor(log10(step) + 1e-9))
        #expect([1.0, 2, 5].contains { abs($0 - mantissa) < 1e-9 })
    }

    @Test func 吸附後沒有浮點雜訊() {
        let viewport = makeViewport(scale: 400)
        #expect(viewport.gridStep == 0.1)
        #expect(viewport.snap(0.3 + 0.01) == 0.3)
        #expect(viewport.snap(-0.01) == 0)
    }

    @Test func 縮放時錨點不動而且有上下限() {
        var viewport = makeViewport()
        let anchor = CGPoint(x: 130, y: 210)
        let before = viewport.toWorld(anchor)
        viewport.zoom(by: 2, around: anchor)
        let after = viewport.toWorld(anchor)
        #expect(abs(before.x - after.x) < 1e-9 && abs(before.y - after.y) < 1e-9)
        viewport.zoom(by: 1e6, around: anchor)
        #expect(viewport.scale == 800)
        viewport.zoom(by: 1e-9, around: anchor)
        #expect(viewport.scale == 4)
    }

    @Test(arguments: ExampleLibrary.all)
    func 符合視窗後整個模型都在畫面內(example: Example) throws {
        var viewport = makeViewport()
        let bounds = try #require(example.model.bounds)
        viewport.fit(bounds, padding: CGSize(width: 48, height: 88))
        #expect(viewport.shows(bounds))
    }

    @Test func 節點優先於桿件而且點空白處沒有命中() throws {
        var model = StructureModel(kind: .truss)
        let a = try #require(model.addNode(x: 0, y: 0).id)
        let b = try #require(model.addNode(x: 4, y: 0).id)
        let member = try model.addMember(from: a, to: b).get()
        let viewport = makeViewport()
        let end = viewport.toScreen(x: 4, y: 0)
        #expect(viewport.hitTest(CGPoint(x: end.x - 15, y: end.y), in: model) == .node(b))
        #expect(viewport.hitTest(viewport.toScreen(x: 2, y: 0.2), in: model) == .member(member))
        #expect(viewport.hitTest(viewport.toScreen(x: 2, y: 2), in: model) == nil)
    }

    @Test func 點支承符號等於點它的節點() throws {
        var model = StructureModel(kind: .truss)
        let id = try #require(model.addNode(x: 0, y: 0).id)
        model.setSupport(.pin, at: id)
        let viewport = makeViewport()
        let position = viewport.toScreen(x: 0, y: 0)
        #expect(viewport.hitTest(CGPoint(x: position.x, y: position.y + 30), in: model) == .node(id))
    }
}
