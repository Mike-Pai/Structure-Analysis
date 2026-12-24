import Foundation
import Testing

@testable import StructureKit

@Suite("模型驗證")
struct ValidationTests {
    private func issues(_ model: StructureModel, _ code: ValidationIssue.Code) -> [ValidationIssue] {
        ModelValidator.validate(model).filter { $0.code == code }
    }

    /// 一根合法的兩跨梁，給梁的驗證測試當作起點。
    private var beam: StructureModel {
        StructureModel(
            kind: .beam,
            nodes: [Node(id: 1, x: 0), Node(id: 2, x: 2), Node(id: 3, x: 4)],
            members: [Member(id: 1, start: 1, end: 2), Member(id: 2, start: 2, end: 3)],
            supports: [Support(node: 1, type: .pin), Support(node: 2, type: .rollerX)],
            loads: [NodalLoad(node: 3, fy: -5)]
        )
    }

    // MARK: 代碼本身

    @Test("代碼的字串與規格完全相同")
    func codeRawValues() {
        let expected = [
            "noNodes", "noMembers", "duplicateNodeID", "duplicateMemberID", "missingNode",
            "zeroLengthMember", "duplicateMember", "coincidentNodes", "nonPositiveProperty",
            "nonFiniteValue", "duplicateSupport", "noSupports", "beamNodeOffAxis",
            "overlappingMembers", "insufficientRestraints",
            "unconnectedNode", "noLoads", "ineffectiveSupport",
        ]
        #expect(ValidationIssue.Code.allCases.map(\.rawValue) == expected)
    }

    @Test("只有三個代碼是警告，其餘都是錯誤")
    func severities() {
        let warnings: Set<ValidationIssue.Code> = [.unconnectedNode, .noLoads, .ineffectiveSupport]
        for code in ValidationIssue.Code.allCases {
            let expected: ValidationIssue.Severity = warnings.contains(code) ? .warning : .error
            #expect(code.severity == expected)
            #expect(ValidationIssue(code: code).severity == expected)
        }
    }

    @Test("合法的模型沒有任何問題")
    func validModels() {
        #expect(ModelValidator.validate(Models.triangle).isEmpty)
        #expect(ModelValidator.validate(beam).isEmpty)
    }

    @Test("hasErrors、errors、warnings")
    func sequenceHelpers() {
        var model = Models.triangle
        model.loads = []
        model.members[0].area = 0
        let all = ModelValidator.validate(model)
        #expect(all.hasErrors)
        #expect(all.errors.map(\.code) == [.nonPositiveProperty])
        #expect(all.warnings.map(\.code) == [.noLoads])
        #expect(!all.warnings.hasErrors)
    }

    // MARK: 錯誤

    @Test("noNodes、noMembers：空的模型")
    func emptyModel() {
        let codes = issueCodes(StructureModel(kind: .truss))
        #expect(codes.contains(.noNodes))
        #expect(codes.contains(.noMembers))
        #expect(codes.contains(.noSupports))
        #expect(codes.contains(.insufficientRestraints))
        #expect(codes.contains(.noLoads))
    }

    @Test("noMembers：只有節點")
    func noMembers() {
        var model = Models.triangle
        model.members = []
        let codes = issueCodes(model)
        #expect(codes.contains(.noMembers))
        #expect(!codes.contains(.noNodes))
        // 沒有桿件時所有節點都沒有連接
        #expect(issues(model, .unconnectedNode).map(\.nodes) == [[1], [2], [3]])
    }

    @Test("duplicateNodeID")
    func duplicateNodeID() {
        var model = Models.triangle
        model.nodes.append(Node(id: 2, x: 9, y: 9))
        #expect(issues(model, .duplicateNodeID) == [ValidationIssue(code: .duplicateNodeID, nodes: [2])])
    }

    @Test("duplicateMemberID")
    func duplicateMemberID() {
        var model = Models.triangle
        model.nodes.append(Node(id: 4, x: 4, y: 3))
        model.members.append(Member(id: 1, start: 3, end: 4))
        #expect(issues(model, .duplicateMemberID) == [ValidationIssue(code: .duplicateMemberID, members: [1])])
    }

    @Test("missingNode：桿件參照不存在的節點")
    func missingNodeFromMember() {
        var model = Models.triangle
        model.members.append(Member(id: 4, start: 3, end: 99))
        #expect(issues(model, .missingNode) == [ValidationIssue(code: .missingNode, nodes: [99], members: [4])])
    }

    @Test("missingNode：支承或載重參照不存在的節點")
    func missingNodeFromAttachments() {
        var withSupport = Models.triangle
        withSupport.supports.append(Support(node: 50, type: .pin))
        #expect(issues(withSupport, .missingNode) == [ValidationIssue(code: .missingNode, nodes: [50])])

        var withLoad = Models.triangle
        withLoad.loads.append(NodalLoad(node: 60, fy: 1))
        #expect(issues(withLoad, .missingNode) == [ValidationIssue(code: .missingNode, nodes: [60])])
    }

    @Test("zeroLengthMember：兩端是同一個節點")
    func zeroLengthSameNode() {
        var model = Models.triangle
        model.members.append(Member(id: 4, start: 2, end: 2))
        #expect(issues(model, .zeroLengthMember) == [ValidationIssue(code: .zeroLengthMember, nodes: [2], members: [4])])
    }

    @Test("zeroLengthMember：兩端座標距離小於 1e-9")
    func zeroLengthCoincidentEnds() {
        var model = Models.triangle
        model.nodes.append(Node(id: 4, x: 4 + 5e-10, y: 0))
        model.members.append(Member(id: 4, start: 2, end: 4))
        #expect(
            issues(model, .zeroLengthMember) == [
                ValidationIssue(code: .zeroLengthMember, nodes: [2, 4], members: [4])
            ])
        #expect(issueCodes(model).contains(.coincidentNodes))
    }

    @Test("duplicateMember：同一對節點不分先後")
    func duplicateMember() {
        var model = Models.triangle
        model.members.append(Member(id: 4, start: 2, end: 1))
        #expect(
            issues(model, .duplicateMember) == [
                ValidationIssue(code: .duplicateMember, nodes: [1, 2], members: [1, 4])
            ])
    }

    @Test("coincidentNodes：重合的節點歸成一組")
    func coincidentNodes() {
        var model = Models.triangle
        model.nodes.append(Node(id: 4, x: 0, y: 3))
        model.nodes.append(Node(id: 5, x: 5e-10, y: 3))
        #expect(issues(model, .coincidentNodes) == [ValidationIssue(code: .coincidentNodes, nodes: [3, 4, 5])])

        // 距離剛好超過門檻就不算重合
        var apart = Models.triangle
        apart.nodes.append(Node(id: 4, x: 2e-9, y: 3))
        #expect(issues(apart, .coincidentNodes).isEmpty)
    }

    @Test("幾何門檻的邊界：距離剛好 1e-9 不算重合也不算零長度，|y| 剛好 1e-9 不算偏離軸線")
    func geometricToleranceBoundaries() {
        // 規格寫的是「距離 < 1e-9」與「|y| > 1e-9」，剛好等於門檻時都不成立
        var atLimit = Models.triangle
        atLimit.nodes.append(Node(id: 4, x: 1e-9, y: 0))
        atLimit.members.append(Member(id: 4, start: 1, end: 4))
        #expect(issues(atLimit, .coincidentNodes).isEmpty)
        #expect(issues(atLimit, .zeroLengthMember).isEmpty)

        var inside = Models.triangle
        inside.nodes.append(Node(id: 4, x: 0.999e-9, y: 0))
        inside.members.append(Member(id: 4, start: 1, end: 4))
        #expect(issues(inside, .coincidentNodes) == [ValidationIssue(code: .coincidentNodes, nodes: [1, 4])])
        #expect(
            issues(inside, .zeroLengthMember) == [
                ValidationIssue(code: .zeroLengthMember, nodes: [1, 4], members: [4])
            ])

        var onAxis = beam
        onAxis.nodes[1].y = 1e-9
        onAxis.nodes[2].y = -1e-9
        #expect(issues(onAxis, .beamNodeOffAxis).isEmpty)
        onAxis.nodes[2].y = -1.000001e-9
        #expect(issues(onAxis, .beamNodeOffAxis) == [ValidationIssue(code: .beamNodeOffAxis, nodes: [3])])
    }

    @Test("coincidentNodes：id 重複的兩筆節點不算「兩個不同節點」，只回報 duplicateNodeID")
    func coincidentNodesIgnoreRepeatedID() {
        // 與參考解一致：同一個 id 寫了兩次（位置也相同）是 id 重複，不是兩個節點重合
        var model = Models.triangle
        model.nodes.append(Node(id: 3, x: 0, y: 3))
        #expect(issues(model, .duplicateNodeID) == [ValidationIssue(code: .duplicateNodeID, nodes: [3])])
        #expect(issues(model, .coincidentNodes).isEmpty)

        // 同一點上另外還有不同 id 的節點時仍然要回報，列出的是不同的 id
        model.nodes.append(Node(id: 9, x: 0, y: 3))
        #expect(issues(model, .coincidentNodes) == [ValidationIssue(code: .coincidentNodes, nodes: [3, 9])])

        // 順序不同也一樣：重複的 id 排在後面
        var reordered = Models.triangle
        reordered.nodes.insert(Node(id: 9, x: 0, y: 3), at: 0)
        reordered.nodes.append(Node(id: 9, x: 0, y: 3))
        #expect(issues(reordered, .coincidentNodes) == [ValidationIssue(code: .coincidentNodes, nodes: [9, 3])])
    }

    @Test("nonPositiveProperty：桁架檢查 E 與 A，不檢查 I 的正負")
    func nonPositivePropertyTruss() {
        var model = Models.triangle
        model.members[0].elasticModulus = 0
        model.members[1].area = -1
        model.members[2].inertia = 0
        #expect(issues(model, .nonPositiveProperty).map(\.members) == [[1], [2]])
    }

    @Test("nonPositiveProperty：梁檢查 E 與 I，不檢查 A 的正負")
    func nonPositivePropertyBeam() {
        var model = beam
        model.members[0].inertia = 0
        model.members[1].area = -5
        #expect(issues(model, .nonPositiveProperty).map(\.members) == [[1]])

        model.members[1].elasticModulus = -200
        #expect(issues(model, .nonPositiveProperty).map(\.members) == [[1], [2]])
    }

    @Test("nonPositiveProperty：E、A、I 任何一個不是有限數")
    func nonFiniteProperty() {
        var model = Models.triangle
        model.members[0].elasticModulus = .infinity
        model.members[1].area = .nan
        model.members[2].inertia = .nan
        #expect(issues(model, .nonPositiveProperty).map(\.members) == [[1], [2], [3]])
    }

    @Test("nonFiniteValue：座標")
    func nonFiniteCoordinate() {
        var model = Models.triangle
        model.nodes[2].y = .nan
        #expect(issues(model, .nonFiniteValue) == [ValidationIssue(code: .nonFiniteValue, nodes: [3])])
    }

    @Test("nonFiniteValue：載重")
    func nonFiniteLoad() {
        var model = Models.triangle
        model.loads = [NodalLoad(node: 3, fx: .infinity), NodalLoad(node: 2, m: .nan)]
        #expect(issues(model, .nonFiniteValue).map(\.nodes) == [[3], [2]])
    }

    @Test("duplicateSupport")
    func duplicateSupport() {
        var model = Models.triangle
        model.supports.append(Support(node: 1, type: .rollerY))
        #expect(issues(model, .duplicateSupport) == [ValidationIssue(code: .duplicateSupport, nodes: [1])])
    }

    @Test("noSupports：完全沒有支承")
    func noSupports() {
        var model = Models.triangle
        model.supports = []
        let codes = issueCodes(model)
        #expect(codes.contains(.noSupports))
        #expect(codes.contains(.insufficientRestraints))
    }

    @Test("noSupports：支承只在沒有連到桿件的節點上")
    func noSupportsOnConnectedNodes() {
        var model = Models.triangle
        model.nodes.append(Node(id: 4, x: 9, y: 9))
        model.supports = [Support(node: 4, type: .fixed)]
        #expect(issueCodes(model).contains(.noSupports))
    }

    @Test("noSupports：梁上只有 rollerY")
    func noEffectiveSupports() {
        var model = beam
        model.supports = [Support(node: 1, type: .rollerY), Support(node: 3, type: .rollerY)]
        let codes = issueCodes(model)
        #expect(codes.contains(.noSupports))
        #expect(codes.contains(.insufficientRestraints))
        #expect(issues(model, .ineffectiveSupport).map(\.nodes) == [[1], [3]])
    }

    @Test("beamNodeOffAxis")
    func beamNodeOffAxis() {
        var model = beam
        model.nodes[1].y = 0.5
        #expect(issues(model, .beamNodeOffAxis) == [ValidationIssue(code: .beamNodeOffAxis, nodes: [2])])

        // 在容差之內不算偏離
        var nearlyOnAxis = beam
        nearlyOnAxis.nodes[1].y = 5e-10
        #expect(issues(nearlyOnAxis, .beamNodeOffAxis).isEmpty)

        // 桁架不檢查這一項
        #expect(!issueCodes(Models.triangle).contains(.beamNodeOffAxis))
    }

    @Test("overlappingMembers：梁的兩支桿件在 x 軸上重疊")
    func overlappingMembers() {
        var model = beam
        model.members.append(Member(id: 3, start: 1, end: 3))
        #expect(issues(model, .overlappingMembers).map(\.members) == [[1, 3], [2, 3]])

        // 只在端點相接不算重疊
        #expect(issues(beam, .overlappingMembers).isEmpty)
    }

    @Test("insufficientRestraints：桁架少於 3 個拘束")
    func insufficientRestraintsTruss() {
        var model = Models.triangle
        model.supports = [Support(node: 1, type: .pin)]
        let codes = issueCodes(model)
        #expect(codes.contains(.insufficientRestraints))
        #expect(!codes.contains(.noSupports))

        model.supports = [Support(node: 1, type: .rollerX), Support(node: 2, type: .rollerX)]
        #expect(issueCodes(model).contains(.insufficientRestraints))

        // fixed 在桁架中等同 pin，只算 2 個
        model.supports = [Support(node: 1, type: .fixed)]
        #expect(issueCodes(model).contains(.insufficientRestraints))

        model.supports = [Support(node: 1, type: .fixed), Support(node: 2, type: .rollerY)]
        #expect(!issueCodes(model).contains(.insufficientRestraints))
    }

    @Test("insufficientRestraints：梁少於 2 個拘束")
    func insufficientRestraintsBeam() {
        var model = beam
        model.supports = [Support(node: 1, type: .pin)]
        #expect(issueCodes(model).contains(.insufficientRestraints))

        model.supports = [Support(node: 1, type: .pin), Support(node: 3, type: .rollerY)]
        #expect(issueCodes(model).contains(.insufficientRestraints))

        model.supports = [Support(node: 1, type: .fixed)]
        #expect(!issueCodes(model).contains(.insufficientRestraints))

        model.supports = [Support(node: 1, type: .rollerX), Support(node: 3, type: .pin)]
        #expect(!issueCodes(model).contains(.insufficientRestraints))
    }

    @Test("insufficientRestraints：沒有連到桿件的節點上的支承不計入")
    func restraintsOnUnconnectedNodesDoNotCount() {
        var model = Models.triangle
        model.nodes.append(Node(id: 4, x: 9, y: 9))
        model.supports = [Support(node: 1, type: .pin), Support(node: 4, type: .pin)]
        #expect(issueCodes(model).contains(.insufficientRestraints))
    }

    // MARK: 警告

    @Test("unconnectedNode")
    func unconnectedNode() {
        var model = Models.triangle
        model.nodes.append(Node(id: 8, x: 9, y: 9))
        let all = ModelValidator.validate(model)
        #expect(all == [ValidationIssue(code: .unconnectedNode, nodes: [8])])
        #expect(!all.hasErrors)
    }

    @Test("noLoads：沒有載重，或載重全為 0")
    func noLoads() {
        var model = Models.triangle
        model.loads = []
        #expect(ModelValidator.validate(model) == [ValidationIssue(code: .noLoads)])

        model.loads = [NodalLoad(node: 3)]
        #expect(ModelValidator.validate(model) == [ValidationIssue(code: .noLoads)])
    }

    @Test("noLoads：只有不會產生作用的載重也算")
    func noEffectiveLoads() {
        // 桁架忽略彎矩
        var truss = Models.triangle
        truss.loads = [NodalLoad(node: 3, m: 5)]
        #expect(issueCodes(truss).contains(.noLoads))

        // 梁忽略 fx
        var model = beam
        model.loads = [NodalLoad(node: 3, fx: 5)]
        #expect(issueCodes(model).contains(.noLoads))
        model.loads = [NodalLoad(node: 3, m: 5)]
        #expect(!issueCodes(model).contains(.noLoads))

        // 沒有連到桿件的節點上的載重被忽略
        var detached = Models.triangle
        detached.nodes.append(Node(id: 4, x: 9, y: 9))
        detached.loads = [NodalLoad(node: 4, fy: -5)]
        #expect(issueCodes(detached).contains(.noLoads))
    }

    @Test("noLoads：同一個節點的多筆載重先相加再判斷，與求解及讀入 JSON 時一致")
    func noLoadsAfterSummingRepeatedEntries() throws {
        // 直接建立的模型可以有同一個節點的多筆載重；求解時會相加，這裡相加後剛好是 0
        var model = Models.triangle
        model.loads = [NodalLoad(node: 3, fx: 6, fy: -8), NodalLoad(node: 3, fx: -6, fy: 8)]
        #expect(issueCodes(model).contains(.noLoads))

        // 同一份資料經 JSON 讀入時會先相加成一筆，結論必須相同
        let decoded = try JSONDecoder().decode(StructureModel.self, from: JSONEncoder().encode(model))
        #expect(decoded.loads == [NodalLoad(node: 3)])
        #expect(issueCodes(decoded).contains(.noLoads))
        #expect(try Analysis.solve(model).warnings == Analysis.solve(decoded).warnings)

        // 相加後不是 0 就不算
        model.loads.append(NodalLoad(node: 3, fy: -1))
        #expect(!issueCodes(model).contains(.noLoads))

        // 梁：兩筆彎矩互相抵銷，剩下的 fx 被梁忽略
        var cancelling = beam
        cancelling.loads = [NodalLoad(node: 3, fx: 2, m: 5), NodalLoad(node: 3, m: -5)]
        #expect(issueCodes(cancelling).contains(.noLoads))
    }

    @Test("ineffectiveSupport：梁上的 rollerY")
    func ineffectiveSupport() {
        var model = beam
        model.supports.append(Support(node: 3, type: .rollerY))
        let all = ModelValidator.validate(model)
        #expect(all == [ValidationIssue(code: .ineffectiveSupport, nodes: [3])])

        // 桁架的 rollerY 是有效的
        var truss = Models.triangle
        truss.supports = [Support(node: 1, type: .pin), Support(node: 2, type: .rollerY)]
        #expect(!issueCodes(truss).contains(.ineffectiveSupport))
    }

    @Test("問題依規格表格的順序回報")
    func issueOrder() {
        var model = Models.triangle
        model.nodes.append(Node(id: 9, x: 7, y: 7))
        model.members[0].area = 0
        model.members.append(Member(id: 4, start: 3, end: 99))
        model.loads = []
        #expect(ModelValidator.validate(model).map(\.code) == [.missingNode, .nonPositiveProperty, .unconnectedNode, .noLoads])
    }
}
