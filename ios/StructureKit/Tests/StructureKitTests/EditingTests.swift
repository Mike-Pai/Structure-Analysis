import Foundation
import Testing

@testable import StructureKit

@Suite("一般編輯操作")
struct EditingTests {
    // MARK: addNode

    @Test("新增節點：id 從 1 開始遞增")
    func addNodeAssignsSequentialIDs() {
        var model = StructureModel(kind: .truss)
        #expect(model.addNode(x: 0, y: 0) == .added(1))
        #expect(model.addNode(x: 1, y: 0) == .added(2))
        #expect(model.addNode(x: 1, y: 2) == .added(3))
        #expect(model.nodes == [Node(id: 1, x: 0, y: 0), Node(id: 2, x: 1, y: 0), Node(id: 3, x: 1, y: 2)])
    }

    @Test("新增節點：距離小於 1e-9 視為同一點，不新增")
    func addNodeReturnsExisting() {
        var model = StructureModel(kind: .truss)
        model.addNode(x: 2, y: 3)
        let insertion = model.addNode(x: 2 + 5e-10, y: 3 - 5e-10)
        #expect(insertion == .existing(1))
        #expect(insertion.id == 1)
        #expect(!insertion.isNew)
        #expect(model.nodes.count == 1)

        // 剛好超過門檻就是不同的點
        let separate = model.addNode(x: 2 + 2e-9, y: 3)
        #expect(separate == .added(2))
        #expect(separate.isNew)
        #expect(separate.id == 2)
    }

    @Test("新增節點：座標不是有限數時拒絕")
    func addNodeRejectsNonFinite() {
        var model = StructureModel(kind: .truss)
        #expect(model.addNode(x: .nan, y: 0) == .rejected)
        #expect(model.addNode(x: 0, y: .infinity) == .rejected)
        #expect(NodeInsertion.rejected.id == nil)
        #expect(!NodeInsertion.rejected.isNew)
        #expect(model.nodes.isEmpty)
    }

    @Test("新 id 取現有最大 id 加一，不回填被刪掉的空號")
    func newIDsUseMaximumPlusOne() {
        var model = StructureModel(
            kind: .truss,
            nodes: [Node(id: 5, x: 0, y: 0), Node(id: 12, x: 1, y: 0), Node(id: 3, x: 2, y: 0)],
            members: [Member(id: 40, start: 5, end: 12), Member(id: 8, start: 12, end: 3)]
        )
        #expect(model.addNode(x: 5, y: 5) == .added(13))
        #expect(model.addMember(from: 5, to: 3) == .success(41))

        // 刪掉節點 12（連帶刪掉桿件 40 與 8）之後，空出來的號碼不會被回填
        model.removeNode(12)
        #expect(model.members.map(\.id) == [41])
        #expect(model.addNode(x: 9, y: 9) == .added(14))
        #expect(model.addMember(from: 3, to: 13) == .success(42))
        #expect(model.addMember(from: 13, to: 14) == .success(43))
    }

    @Test("刪掉 id 最大的那一個之後，下一個新 id 仍是「現有最大 id + 1」")
    func newIDAfterRemovingHighest() {
        var model = StructureModel(kind: .truss)
        model.addNode(x: 0, y: 0)
        model.addNode(x: 1, y: 0)
        model.addNode(x: 2, y: 0)
        model.addMember(from: 1, to: 2)
        model.addMember(from: 2, to: 3)

        model.removeNode(3)
        #expect(model.members.map(\.id) == [1])
        #expect(model.addNode(x: 5, y: 0) == .added(3))
        #expect(model.addMember(from: 2, to: 3) == .success(2))

        // 全部刪光後重新從 1 開始
        model.removeNode(1)
        model.removeNode(2)
        model.removeNode(3)
        #expect(model.addNode(x: 0, y: 0) == .added(1))
    }

    @Test("最大 id 已是 Int.max 時不會溢位")
    func newIDDoesNotOverflow() {
        var model = StructureModel(kind: .truss, nodes: [Node(id: .max, x: 0, y: 0), Node(id: 1, x: 1, y: 0)])
        #expect(model.addNode(x: 2, y: 0) == .added(2))
    }

    // MARK: addMember

    @Test("新增桿件：使用預設性質並回傳新 id")
    func addMemberSucceeds() throws {
        var model = StructureModel(kind: .truss)
        model.addNode(x: 0, y: 0)
        model.addNode(x: 3, y: 0)
        model.addNode(x: 3, y: 4)
        #expect(model.addMember(from: 1, to: 2) == .success(1))
        #expect(model.addMember(from: 3, to: 2) == .success(2))
        let member = try #require(model.member(id: 2))
        #expect(member == Member(id: 2, start: 3, end: 2, elasticModulus: 200, area: 10, inertia: 1000))
    }

    @Test("新增桿件：兩端是同一個節點")
    func addMemberRejectsSameNode() {
        var model = StructureModel(kind: .truss)
        model.addNode(x: 0, y: 0)
        #expect(model.addMember(from: 1, to: 1) == .failure(.sameNode))
        #expect(model.members.isEmpty)
    }

    @Test("新增桿件：節點不存在")
    func addMemberRejectsMissingNode() {
        var model = StructureModel(kind: .truss)
        model.addNode(x: 0, y: 0)
        #expect(model.addMember(from: 1, to: 2) == .failure(.missingNode))
        #expect(model.addMember(from: 9, to: 1) == .failure(.missingNode))
        #expect(model.members.isEmpty)
    }

    @Test("新增桿件：同一對節點不分先後都算重複")
    func addMemberRejectsDuplicate() {
        var model = StructureModel(kind: .truss)
        model.addNode(x: 0, y: 0)
        model.addNode(x: 3, y: 0)
        #expect(model.addMember(from: 1, to: 2) == .success(1))
        #expect(model.addMember(from: 1, to: 2) == .failure(.duplicateMember(existing: 1)))
        #expect(model.addMember(from: 2, to: 1) == .failure(.duplicateMember(existing: 1)))
        #expect(model.members.count == 1)
    }

    // MARK: remove

    @Test("刪除節點：連帶刪除相連桿件、支承與載重，其餘不動")
    func removeNodeCascades() {
        var model = Models.triangle
        model.setSupport(.pin, at: 3)
        #expect(model.removeNode(3) == true)
        #expect(model.nodes.map(\.id) == [1, 2])
        #expect(model.members.map(\.id) == [1])
        #expect(model.supports == [Support(node: 1, type: .pin), Support(node: 2, type: .rollerX)])
        #expect(model.loads.isEmpty)
    }

    @Test("刪除不存在的節點不會改變模型")
    func removeMissingNode() {
        var model = Models.triangle
        #expect(model.removeNode(99) == false)
        #expect(model == Models.triangle)
    }

    @Test("刪除桿件：節點、支承、載重不受影響")
    func removeMember() {
        var model = Models.triangle
        #expect(model.removeMember(2) == true)
        #expect(model.members.map(\.id) == [1, 3])
        #expect(model.nodes == Models.triangle.nodes)
        #expect(model.supports == Models.triangle.supports)
        #expect(model.loads == Models.triangle.loads)
        #expect(model.removeMember(2) == false)
    }

    // MARK: moveNode

    @Test("移動節點")
    func moveNode() {
        var model = Models.triangle
        #expect(model.moveNode(3, toX: 1.5, y: 2.5) == true)
        #expect(model.node(id: 3) == Node(id: 3, x: 1.5, y: 2.5))
        // 節點順序與其他資料不變
        #expect(model.nodes.map(\.id) == [1, 2, 3])
        #expect(model.members == Models.triangle.members)
    }

    @Test("移動節點：會與其他節點重合時拒絕")
    func moveNodeRejectsCoincidence() {
        var model = Models.triangle
        #expect(model.moveNode(3, toX: 4, y: 0) == false)
        #expect(model.moveNode(3, toX: 4 + 1e-10, y: -1e-10) == false)
        #expect(model == Models.triangle)
    }

    @Test("移動節點：移到自己原本的位置是允許的")
    func moveNodeToOwnPosition() {
        var model = Models.triangle
        #expect(model.moveNode(3, toX: 0, y: 3) == true)
        #expect(model == Models.triangle)
    }

    @Test("移動節點：節點不存在或座標不是有限數時拒絕")
    func moveNodeRejectsInvalidInput() {
        var model = Models.triangle
        #expect(model.moveNode(99, toX: 1, y: 1) == false)
        #expect(model.moveNode(3, toX: .nan, y: 1) == false)
        #expect(model.moveNode(3, toX: 1, y: -.infinity) == false)
        #expect(model == Models.triangle)
    }

    // MARK: setSupport

    @Test("設定支承：新增、取代、移除")
    func setSupport() {
        var model = Models.triangle
        #expect(model.setSupport(.fixed, at: 3) == true)
        #expect(model.support(at: 3)?.type == .fixed)
        #expect(model.supports.count == 3)

        #expect(model.setSupport(.rollerY, at: 3) == true)
        #expect(model.support(at: 3)?.type == .rollerY)
        #expect(model.supports.count == 3)

        #expect(model.setSupport(nil, at: 3) == true)
        #expect(model.support(at: 3) == nil)
        #expect(model.supports == Models.triangle.supports)

        // 移除本來就沒有的支承不會出錯
        #expect(model.setSupport(nil, at: 3) == true)
        #expect(model.supports == Models.triangle.supports)
    }

    @Test("設定支承：節點不存在時不做任何事")
    func setSupportOnMissingNode() {
        var model = Models.triangle
        #expect(model.setSupport(.pin, at: 99) == false)
        #expect(model.setSupport(nil, at: 99) == false)
        #expect(model == Models.triangle)
    }

    @Test("設定支承：取代時留在原本的位置")
    func setSupportKeepsPosition() {
        var model = Models.triangle
        model.setSupport(.fixed, at: 1)
        #expect(model.supports == [Support(node: 1, type: .fixed), Support(node: 2, type: .rollerX)])
    }

    @Test("設定支承：同一個節點原本有多筆時只留下一筆")
    func setSupportCollapsesDuplicates() {
        var model = Models.triangle
        model.supports.append(Support(node: 1, type: .rollerY))
        model.supports.append(Support(node: 1, type: .fixed))
        model.setSupport(.rollerX, at: 1)
        #expect(model.supports == [Support(node: 1, type: .rollerX), Support(node: 2, type: .rollerX)])
    }

    // MARK: setLoad

    @Test("設定載重：新增、取代、全為 0 時移除")
    func setLoad() {
        var model = Models.triangle
        #expect(model.setLoad(fx: 1, fy: -2, m: 3, at: 2) == true)
        #expect(model.load(at: 2) == NodalLoad(node: 2, fx: 1, fy: -2, m: 3))
        #expect(model.loads.count == 2)

        #expect(model.setLoad(fy: -7, at: 2) == true)
        #expect(model.load(at: 2) == NodalLoad(node: 2, fx: 0, fy: -7, m: 0))
        #expect(model.loads.count == 2)

        #expect(model.setLoad(fx: 0, fy: 0, m: 0, at: 2) == true)
        #expect(model.load(at: 2) == nil)
        #expect(model.loads == Models.triangle.loads)

        // 只有彎矩不為 0 也要保留
        #expect(model.setLoad(m: 4, at: 2) == true)
        #expect(model.load(at: 2) == NodalLoad(node: 2, m: 4))
    }

    @Test("設定載重：節點不存在時不做任何事")
    func setLoadOnMissingNode() {
        var model = Models.triangle
        #expect(model.setLoad(fx: 1, at: 99) == false)
        #expect(model.setLoad(at: 99) == false)
        #expect(model == Models.triangle)
    }

    @Test("設定載重：取代時留在原本的位置")
    func setLoadKeepsPosition() {
        var model = Models.triangle
        model.setLoad(fy: -1, at: 1)
        model.setLoad(fx: 9, at: 3)
        #expect(model.loads == [NodalLoad(node: 3, fx: 9), NodalLoad(node: 1, fy: -1)])
    }

    @Test("設定載重：同一個節點原本有多筆時只留下一筆")
    func setLoadCollapsesDuplicates() {
        var model = Models.triangle
        model.loads.append(NodalLoad(node: 3, fx: 1))
        model.loads.append(NodalLoad(node: 3, fy: 1))
        model.setLoad(fx: 2, fy: 2, at: 3)
        #expect(model.loads == [NodalLoad(node: 3, fx: 2, fy: 2)])
    }

    // MARK: updateMember

    @Test("修改桿件性質：只改有指定的項目")
    func updateMember() throws {
        var model = Models.triangle
        #expect(model.updateMember(2, area: 25) == true)
        #expect(model.member(id: 2) == Member(id: 2, start: 2, end: 3, elasticModulus: 200, area: 25, inertia: 1000))

        #expect(model.updateMember(2, elasticModulus: 70, inertia: 450) == true)
        #expect(model.member(id: 2) == Member(id: 2, start: 2, end: 3, elasticModulus: 70, area: 25, inertia: 450))

        // 其他桿件不受影響
        #expect(model.member(id: 1) == Models.triangle.member(id: 1))
        #expect(model.member(id: 3) == Models.triangle.member(id: 3))
    }

    @Test("修改不存在的桿件不會改變模型")
    func updateMissingMember() {
        var model = Models.triangle
        #expect(model.updateMember(99, area: 1) == false)
        #expect(model == Models.triangle)
    }

    // MARK: 非有限數

    @Test("設定載重、修改桿件性質：數值不是有限數時拒絕，模型不變")
    func nonFiniteValuesAreRejected() {
        var model = Models.triangle
        for value in [Double.nan, .infinity, -.infinity] {
            #expect(model.setLoad(fx: value, at: 3) == false)
            #expect(model.setLoad(fy: value, at: 3) == false)
            #expect(model.setLoad(m: value, at: 2) == false)
            #expect(model.updateMember(1, elasticModulus: value) == false)
            #expect(model.updateMember(1, area: value) == false)
            #expect(model.updateMember(1, inertia: value) == false)
            // 其中一項不合法時，同一次呼叫的其他項目也不會被改掉
            #expect(model.updateMember(1, elasticModulus: 70, area: value) == false)
            #expect(model.setLoad(fx: 1, fy: value, at: 3) == false)
        }
        #expect(model == Models.triangle)
    }

    @Test("只經過編輯操作的模型一定能編碼成 JSON（JSON 無法表示 NaN 與無限大）")
    func editedModelsAreAlwaysEncodable() throws {
        var model = StructureModel(kind: .truss)
        let wild: [Double] = [.nan, .infinity, -.infinity, 1e308, -1e308, 5e-324, -0.0, 3, 4]
        var generator = SeededGenerator(seed: 99)
        func value() -> Double { wild[generator.int(below: wild.count)] }
        for _ in 0..<400 {
            let node = generator.int(below: 6) + 1
            switch generator.int(below: 6) {
            case 0: model.addNode(x: value(), y: value())
            case 1: model.addMember(from: node, to: generator.int(below: 6) + 1)
            case 2: model.moveNode(node, toX: value(), y: value())
            case 3: model.setLoad(fx: value(), fy: value(), m: value(), at: node)
            case 4: model.updateMember(node, elasticModulus: value(), area: value(), inertia: value())
            default: model.setSupport(.pin, at: node)
            }
        }
        #expect(!model.nodes.isEmpty && !model.members.isEmpty && !model.loads.isEmpty)
        #expect(!issueCodes(model).contains(.nonFiniteValue))
        #expect(model.members.allSatisfy { $0.elasticModulus.isFinite && $0.area.isFinite && $0.inertia.isFinite })
        let data = try JSONEncoder().encode(model)
        #expect(try JSONDecoder().decode(StructureModel.self, from: data) == model)
    }

    // MARK: 不變量

    @Test("隨機的編輯序列不會產生重複 id、重合節點、重複桿件或懸空參照")
    func randomEditsKeepInvariants() {
        let structuralCodes: Set<ValidationIssue.Code> = [
            .duplicateNodeID, .duplicateMemberID, .missingNode, .zeroLengthMember,
            .duplicateMember, .coincidentNodes, .duplicateSupport, .nonFiniteValue,
        ]
        var generator = SeededGenerator(seed: 20_240_611)
        var model = StructureModel(kind: .truss)

        for step in 0..<600 {
            let ids = model.nodes.map(\.id)
            func randomNode() -> Int {
                ids.isEmpty ? 1 : ids[generator.int(below: ids.count)]
            }
            // 座標落在 5×5 的格點上，所以經常會碰到既有節點
            let x = Double(generator.int(below: 5))
            let y = Double(generator.int(below: 5))

            switch generator.int(below: 9) {
            case 0, 1:
                model.addNode(x: x, y: y)
            case 2, 3:
                model.addMember(from: randomNode(), to: randomNode())
            case 4:
                model.moveNode(randomNode(), toX: x, y: y)
            case 5:
                let types: [SupportType?] = [.pin, .rollerX, .rollerY, .fixed, nil]
                model.setSupport(types[generator.int(below: types.count)], at: randomNode())
            case 6:
                model.setLoad(fx: Double(generator.int(below: 3)), fy: -Double(generator.int(below: 3)), at: randomNode())
            case 7:
                if let member = model.members.first, generator.int(below: 2) == 0 {
                    model.removeMember(member.id)
                } else {
                    model.updateMember(model.members.last?.id ?? 0, area: 5 + Double(generator.int(below: 20)))
                }
            default:
                if model.nodes.count > 6 {
                    model.removeNode(randomNode())
                }
            }

            let codes = issueCodes(model)
            #expect(codes.isDisjoint(with: structuralCodes), "第 \(step) 步之後出現 \(codes.intersection(structuralCodes))")
            #expect(Set(model.loads.map(\.node)).count == model.loads.count)
            #expect(model.loads.allSatisfy { !$0.isZero })
        }
        #expect(!model.nodes.isEmpty)
    }
}
