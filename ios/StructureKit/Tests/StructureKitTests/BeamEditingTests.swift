import Testing

@testable import StructureKit

@Suite("梁專用編輯操作")
struct BeamEditingTests {
    /// 用 addBeamNode 依序建立一根梁。
    private func beam(at positions: [Double]) -> StructureModel {
        var model = StructureModel(kind: .beam)
        for x in positions {
            model.addBeamNode(x: x)
        }
        return model
    }

    /// 梁的不變量：節點依 x 嚴格遞增、y 為 0、相鄰節點之間恰有一支桿件、沒有其他桿件、
    /// 桿件依左端排序，支承與載重都指向存在的節點。
    private func expectBeamInvariants(_ model: StructureModel, sourceLocation: SourceLocation = #_sourceLocation) {
        let xs = model.nodes.map(\.x)
        #expect(zip(xs, xs.dropFirst()).allSatisfy { $0 < $1 }, "節點沒有依 x 遞增：\(xs)", sourceLocation: sourceLocation)
        #expect(model.nodes.allSatisfy { $0.y == 0 }, sourceLocation: sourceLocation)
        #expect(Set(model.nodes.map(\.id)).count == model.nodes.count, sourceLocation: sourceLocation)
        #expect(Set(model.members.map(\.id)).count == model.members.count, sourceLocation: sourceLocation)
        #expect(model.members.count == max(model.nodes.count - 1, 0), sourceLocation: sourceLocation)
        for (index, member) in model.members.enumerated() where index + 1 < model.nodes.count {
            #expect(member.start == model.nodes[index].id, sourceLocation: sourceLocation)
            #expect(member.end == model.nodes[index + 1].id, sourceLocation: sourceLocation)
        }
        let nodeIDs = Set(model.nodes.map(\.id))
        #expect(model.supports.allSatisfy { nodeIDs.contains($0.node) }, sourceLocation: sourceLocation)
        #expect(model.loads.allSatisfy { nodeIDs.contains($0.node) }, sourceLocation: sourceLocation)
        #expect(Set(model.supports.map(\.node)).count == model.supports.count, sourceLocation: sourceLocation)
        #expect(Set(model.loads.map(\.node)).count == model.loads.count, sourceLocation: sourceLocation)
    }

    // MARK: addBeamNode

    @Test("第一個節點：只新增節點，沒有桿件")
    func firstNode() {
        var model = StructureModel(kind: .beam)
        #expect(model.addBeamNode(x: 2.5) == .added(1))
        #expect(model.nodes == [Node(id: 1, x: 2.5, y: 0)])
        #expect(model.members.isEmpty)
    }

    @Test("第二個節點：接上一支使用預設性質的桿件")
    func secondNodeUsesDefaults() {
        var model = StructureModel(kind: .beam)
        model.addBeamNode(x: 0)
        #expect(model.addBeamNode(x: 4) == .added(2))
        #expect(model.members == [Member(id: 1, start: 1, end: 2, elasticModulus: 200, area: 10, inertia: 1000)])
        expectBeamInvariants(model)
    }

    @Test("第二個節點在第一個的左邊：節點重新排序，桿件由左接到右")
    func secondNodeOnTheLeft() {
        var model = StructureModel(kind: .beam)
        model.addBeamNode(x: 4)
        #expect(model.addBeamNode(x: 1) == .added(2))
        #expect(model.nodes == [Node(id: 2, x: 1, y: 0), Node(id: 1, x: 4, y: 0)])
        #expect(model.members == [Member(id: 1, start: 2, end: 1)])
        expectBeamInvariants(model)
    }

    @Test("落在既有的一跨之內：一分為二，兩段都沿用原跨的性質")
    func splitsSpan() {
        var model = beam(at: [0, 6])
        model.updateMember(1, elasticModulus: 70, area: 33, inertia: 4500)
        #expect(model.addBeamNode(x: 2) == .added(3))

        #expect(model.nodes.map(\.id) == [1, 3, 2])
        #expect(model.nodes.map(\.x) == [0, 2, 6])
        #expect(
            model.members == [
                Member(id: 1, start: 1, end: 3, elasticModulus: 70, area: 33, inertia: 4500),
                Member(id: 2, start: 3, end: 2, elasticModulus: 70, area: 33, inertia: 4500),
            ])
        expectBeamInvariants(model)
    }

    @Test("分割中間的一跨：新桿件插在正確的位置，其他跨不變")
    func splitsMiddleSpan() {
        var model = beam(at: [0, 2, 4, 6])
        model.updateMember(2, inertia: 777)
        #expect(model.addBeamNode(x: 3) == .added(5))
        #expect(model.nodes.map(\.x) == [0, 2, 3, 4, 6])
        #expect(model.members.map(\.id) == [1, 2, 4, 3])
        #expect(model.members.map(\.inertia) == [1000, 777, 777, 1000])
        expectBeamInvariants(model)
    }

    @Test("分割起訖順序相反的桿件")
    func splitsReversedMember() {
        var model = StructureModel(
            kind: .beam,
            nodes: [Node(id: 1, x: 0), Node(id: 2, x: 6)],
            members: [Member(id: 1, start: 2, end: 1, inertia: 50)]
        )
        #expect(model.addBeamNode(x: 4) == .added(3))
        #expect(
            model.members == [
                Member(id: 1, start: 1, end: 3, inertia: 50),
                Member(id: 2, start: 3, end: 2, inertia: 50),
            ])
        expectBeamInvariants(model)
    }

    @Test("在右端之外：新增節點與桿件，沿用最右那一跨的性質")
    func extendsRight() {
        var model = beam(at: [0, 2, 4])
        model.updateMember(1, inertia: 111)
        model.updateMember(2, elasticModulus: 30, area: 44, inertia: 222)
        #expect(model.addBeamNode(x: 7) == .added(4))
        #expect(model.nodes.map(\.x) == [0, 2, 4, 7])
        #expect(model.members.last == Member(id: 3, start: 3, end: 4, elasticModulus: 30, area: 44, inertia: 222))
        expectBeamInvariants(model)
    }

    @Test("在左端之外：新增節點與桿件，沿用最左那一跨的性質")
    func extendsLeft() {
        var model = beam(at: [0, 2, 4])
        model.updateMember(1, elasticModulus: 30, area: 44, inertia: 111)
        model.updateMember(2, inertia: 222)
        #expect(model.addBeamNode(x: -3) == .added(4))
        #expect(model.nodes.map(\.id) == [4, 1, 2, 3])
        #expect(model.members.first == Member(id: 3, start: 4, end: 1, elasticModulus: 30, area: 44, inertia: 111))
        #expect(model.members.map(\.id) == [3, 1, 2])
        expectBeamInvariants(model)
    }

    @Test("位置與既有節點相同（差距小於 1e-9）：不新增")
    func existingPosition() {
        var model = beam(at: [0, 2, 4])
        let before = model
        #expect(model.addBeamNode(x: 2) == .existing(2))
        #expect(model.addBeamNode(x: 4 - 5e-10) == .existing(3))
        #expect(model.addBeamNode(x: 5e-10) == .existing(1))
        #expect(model == before)
    }

    @Test("x 不是有限數，或模型不是梁：拒絕")
    func rejectsInvalidInput() {
        var model = beam(at: [0, 2])
        let before = model
        #expect(model.addBeamNode(x: .nan) == .rejected)
        #expect(model.addBeamNode(x: .infinity) == .rejected)
        #expect(model == before)

        var truss = Models.triangle
        #expect(truss.addBeamNode(x: 1) == .rejected)
        #expect(truss.removeBeamNode(1) == false)
        #expect(truss.moveBeamNode(1, toX: 9) == false)
        #expect(truss == Models.triangle)
    }

    @Test("新增節點不會動到既有的支承與載重")
    func addKeepsAttachments() {
        var model = beam(at: [0, 6])
        model.setSupport(.pin, at: 1)
        model.setSupport(.rollerX, at: 2)
        model.setLoad(fy: -3, at: 2)
        model.addBeamNode(x: 3)
        #expect(model.supports == [Support(node: 1, type: .pin), Support(node: 2, type: .rollerX)])
        #expect(model.loads == [NodalLoad(node: 2, fy: -3)])
        #expect(model.support(at: 3) == nil)
    }

    @Test("落在沒有桿件相連的兩個節點之間：只新增節點")
    func addInsideGap() {
        var model = beam(at: [0, 2, 4])
        model.removeMember(2)
        #expect(model.addBeamNode(x: 3) == .added(4))
        #expect(model.nodes.map(\.x) == [0, 2, 3, 4])
        #expect(model.members.map(\.id) == [1])
        #expect(!model.isConnected(4))
    }

    // MARK: removeBeamNode

    @Test("刪除中間節點：左右兩跨併成一跨，沿用左跨的 id 與性質")
    func removeMiddleNode() {
        var model = beam(at: [0, 2, 5, 9])
        model.updateMember(1, inertia: 111)
        model.updateMember(2, elasticModulus: 30, area: 44, inertia: 222)
        model.updateMember(3, inertia: 333)
        model.setSupport(.rollerX, at: 3)
        model.setLoad(fy: -4, at: 3)
        model.setSupport(.pin, at: 1)

        #expect(model.removeBeamNode(3) == true)
        #expect(model.nodes.map(\.id) == [1, 2, 4])
        #expect(
            model.members == [
                Member(id: 1, start: 1, end: 2, inertia: 111),
                Member(id: 2, start: 2, end: 4, elasticModulus: 30, area: 44, inertia: 222),
            ])
        #expect(model.supports == [Support(node: 1, type: .pin)])
        #expect(model.loads.isEmpty)
        expectBeamInvariants(model)
    }

    @Test("刪除左端節點：刪掉端跨")
    func removeLeftEnd() {
        var model = beam(at: [0, 2, 5])
        model.setSupport(.fixed, at: 1)
        model.setLoad(m: 3, at: 1)
        #expect(model.removeBeamNode(1) == true)
        #expect(model.nodes.map(\.id) == [2, 3])
        #expect(model.members == [Member(id: 2, start: 2, end: 3)])
        #expect(model.supports.isEmpty)
        #expect(model.loads.isEmpty)
        expectBeamInvariants(model)
    }

    @Test("刪除右端節點：刪掉端跨")
    func removeRightEnd() {
        var model = beam(at: [0, 2, 5])
        model.setLoad(fy: -1, at: 3)
        #expect(model.removeBeamNode(3) == true)
        #expect(model.nodes.map(\.id) == [1, 2])
        #expect(model.members == [Member(id: 1, start: 1, end: 2)])
        #expect(model.loads.isEmpty)
        expectBeamInvariants(model)
    }

    @Test("一路刪到沒有節點")
    func removeDownToEmpty() {
        var model = beam(at: [0, 2])
        #expect(model.removeBeamNode(1) == true)
        #expect(model.nodes.map(\.id) == [2])
        #expect(model.members.isEmpty)
        #expect(model.removeBeamNode(2) == true)
        #expect(model.nodes.isEmpty)
        #expect(model.removeBeamNode(2) == false)
    }

    @Test("刪除起訖順序相反的中間節點也能正確合併")
    func removeMiddleNodeWithReversedMembers() {
        var model = StructureModel(
            kind: .beam,
            nodes: [Node(id: 1, x: 0), Node(id: 2, x: 2), Node(id: 3, x: 5)],
            members: [Member(id: 1, start: 2, end: 1, inertia: 10), Member(id: 2, start: 3, end: 2, inertia: 20)]
        )
        #expect(model.removeBeamNode(2) == true)
        #expect(model.members == [Member(id: 1, start: 1, end: 3, inertia: 10)])
        expectBeamInvariants(model)
    }

    // MARK: moveBeamNode

    @Test("在相鄰節點之間移動")
    func moveWithinNeighbours() {
        var model = beam(at: [0, 2, 5])
        model.setSupport(.rollerX, at: 2)
        #expect(model.moveBeamNode(2, toX: 4.5) == true)
        #expect(model.nodes == [Node(id: 1, x: 0), Node(id: 2, x: 4.5), Node(id: 3, x: 5)])
        #expect(model.support(at: 2)?.type == .rollerX)
        expectBeamInvariants(model)
    }

    @Test("端點可以往外移動，沒有上限")
    func moveEndsOutward() {
        var model = beam(at: [0, 2, 5])
        #expect(model.moveBeamNode(1, toX: -10) == true)
        #expect(model.moveBeamNode(3, toX: 100) == true)
        #expect(model.nodes.map(\.x) == [-10, 2, 100])
        expectBeamInvariants(model)
    }

    @Test("不可越過或碰到相鄰節點")
    func moveCannotCrossNeighbours() {
        var model = beam(at: [0, 2, 5])
        let before = model
        #expect(model.moveBeamNode(2, toX: 5) == false)
        #expect(model.moveBeamNode(2, toX: 5 - 5e-10) == false)
        #expect(model.moveBeamNode(2, toX: 6) == false)
        #expect(model.moveBeamNode(2, toX: 0) == false)
        #expect(model.moveBeamNode(2, toX: -1) == false)
        #expect(model.moveBeamNode(1, toX: 2) == false)
        #expect(model.moveBeamNode(1, toX: 3) == false)
        #expect(model.moveBeamNode(3, toX: 1) == false)
        #expect(model == before)

        // 與相鄰節點相距剛好超過門檻是允許的
        #expect(model.moveBeamNode(2, toX: 5 - 2e-9) == true)
        expectBeamInvariants(model)
    }

    @Test("節點不存在或 x 不是有限數時拒絕")
    func moveRejectsInvalidInput() {
        var model = beam(at: [0, 2, 5])
        let before = model
        #expect(model.moveBeamNode(9, toX: 1) == false)
        #expect(model.moveBeamNode(2, toX: .nan) == false)
        #expect(model.moveBeamNode(3, toX: .infinity) == false)
        #expect(model == before)
    }

    @Test("唯一的節點可以移到任何位置，y 會被設為 0")
    func moveOnlyNode() {
        var model = StructureModel(kind: .beam, nodes: [Node(id: 1, x: 3, y: 0.5)])
        #expect(model.moveBeamNode(1, toX: -8) == true)
        #expect(model.nodes == [Node(id: 1, x: -8, y: 0)])
    }

    // MARK: 不變量

    @Test("讀進來沒有排序的梁，經過梁專用操作後節點與桿件都會排好")
    func normalisesUnsortedBeam() {
        var model = StructureModel(
            kind: .beam,
            nodes: [Node(id: 1, x: 6), Node(id: 2, x: 0), Node(id: 3, x: 3)],
            members: [Member(id: 1, start: 1, end: 3), Member(id: 2, start: 3, end: 2)]
        )
        #expect(model.addBeamNode(x: 9) == .added(4))
        #expect(model.nodes.map(\.id) == [2, 3, 1, 4])
        #expect(model.members.map(\.id) == [2, 1, 3])
        #expect(model.member(id: 3) == Member(id: 3, start: 1, end: 4))
    }

    @Test("隨機的梁編輯序列始終維持不變量，而且加上支承後可以求解")
    func randomBeamEditsKeepInvariants() throws {
        var generator = SeededGenerator(seed: 987_654_321)
        var model = StructureModel(kind: .beam)

        for _ in 0..<500 {
            let ids = model.nodes.map(\.id)
            func randomNode() -> Int {
                ids.isEmpty ? 1 : ids[generator.int(below: ids.count)]
            }
            let x = Double(generator.int(below: 41)) * 0.25 - 2

            switch generator.int(below: 8) {
            case 0, 1, 2:
                model.addBeamNode(x: x)
            case 3:
                if model.nodes.count > 3 {
                    model.removeBeamNode(randomNode())
                }
            case 4:
                model.moveBeamNode(randomNode(), toX: x)
            case 5:
                let types: [SupportType?] = [.pin, .rollerX, .fixed, nil]
                model.setSupport(types[generator.int(below: types.count)], at: randomNode())
            case 6:
                model.setLoad(fy: -Double(generator.int(below: 4)), m: Double(generator.int(below: 2)), at: randomNode())
            default:
                model.updateMember(
                    model.members.isEmpty ? 0 : model.members[generator.int(below: model.members.count)].id,
                    inertia: 500 + Double(generator.int(below: 1000))
                )
            }
            expectBeamInvariants(model)
        }

        // 最後把兩端固定，結構一定穩定
        let first = try #require(model.nodes.first)
        let last = try #require(model.nodes.last)
        #expect(model.nodes.count >= 2)
        model.setSupport(.fixed, at: first.id)
        model.setSupport(.fixed, at: last.id)
        #expect(!ModelValidator.validate(model).hasErrors)
        let result = try Analysis.solve(model)
        #expect(result.equilibriumResidual(for: model).maxAbs <= equilibriumTolerance(for: model))
    }
}
