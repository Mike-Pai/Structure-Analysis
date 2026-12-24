import Testing

@testable import StructureKit

@Suite("桁架求解與封閉解比對")
struct TrussAnalysisTests {
    @Test("海報範例：3-4-5 三角桁架")
    func posterTruss() throws {
        let model = ExampleLibrary.posterTruss.model
        let result = try Analysis.solve(model)
        #expect(result.kind == .truss)
        #expect(result.warnings.isEmpty)

        // 節點 3（C）自由：由兩支桿件的伸長量反推
        #expect(result.displacements.map(\.node) == [1, 2, 3])
        let c = try #require(result.displacement(of: 3))
        #expect(isClose(c.ux, 1.125e-4))
        #expect(isClose(c.uy, -4.75e-4))
        #expect(c.rz == 0)
        #expect(result.displacement(of: 1) == NodeDisplacement(node: 1, ux: 0, uy: 0, rz: 0))
        #expect(result.displacement(of: 2) == NodeDisplacement(node: 2, ux: 0, uy: 0, rz: 0))

        // C–A 受壓 7.5 kN、C–B 受拉 12.5 kN；A = 10 cm² 時應力（MPa）數值與軸力相同
        let ca = try #require(result.result(for: 1))
        #expect(isClose(ca.length, 3))
        #expect(isClose(ca.axial, -7.5))
        #expect(isClose(ca.stress, -7.5))
        let cb = try #require(result.result(for: 2))
        #expect(isClose(cb.length, 5))
        #expect(isClose(cb.axial, 12.5))
        #expect(isClose(cb.stress, 12.5))
        #expect(ca.shearStart == 0 && ca.momentStart == 0 && ca.shearEnd == 0 && ca.momentEnd == 0)

        #expect(result.reactions.map(\.node) == [1, 2])
        let a = try #require(result.reaction(at: 1))
        #expect(isClose(a.rx, -7.5))
        #expect(a.ry == 0)
        #expect(a.mz == 0)
        let b = try #require(result.reaction(at: 2))
        #expect(isClose(b.rx, 7.5))
        #expect(isClose(b.ry, 10))
        #expect(result.reaction(at: 3) == nil)

        #expect(isClose(result.maxAbsDisplacement, (1.125e-4 * 1.125e-4 + 4.75e-4 * 4.75e-4).squareRoot()))
    }

    @Test("靜不定：三支桿件交於一點")
    func threeBarTruss() throws {
        // 上方三個鉸支承在 y = 4，下方節點受 10 kN 向下；cosθ = 4/5
        let model = StructureModel(
            kind: .truss,
            nodes: [
                Node(id: 1, x: -3, y: 4), Node(id: 2, x: 0, y: 4), Node(id: 3, x: 3, y: 4), Node(id: 4, x: 0, y: 0),
            ],
            members: [
                Member(id: 1, start: 4, end: 1), Member(id: 2, start: 4, end: 2), Member(id: 3, start: 4, end: 3),
            ],
            supports: [
                Support(node: 1, type: .pin), Support(node: 2, type: .pin), Support(node: 3, type: .pin),
            ],
            loads: [NodalLoad(node: 4, fy: -10)]
        )
        let result = try Analysis.solve(model)

        let cosine = 0.8
        let denominator = 1 + 2 * cosine * cosine * cosine
        let middle = 10 / denominator
        let side = 10 * cosine * cosine / denominator

        #expect(isClose(try #require(result.result(for: 2)).axial, middle))
        #expect(isClose(try #require(result.result(for: 1)).axial, side))
        #expect(isClose(try #require(result.result(for: 3)).axial, side))

        let loaded = try #require(result.displacement(of: 4))
        #expect(loaded.ux == 0)
        #expect(isClose(loaded.uy, -middle * 4 / Models.axialRigidity))

        let left = try #require(result.reaction(at: 1))
        #expect(isClose(left.rx, -0.6 * side))
        #expect(isClose(left.ry, 0.8 * side))
        let centre = try #require(result.reaction(at: 2))
        #expect(centre.rx == 0)
        #expect(isClose(centre.ry, middle))
        let right = try #require(result.reaction(at: 3))
        #expect(isClose(right.rx, 0.6 * side))
        #expect(isClose(right.ry, 0.8 * side))
    }

    @Test("rollerY 只拘束 ux")
    func rollerYSupport() throws {
        let model = StructureModel(
            kind: .truss,
            nodes: [Node(id: 1, x: 0, y: 0), Node(id: 2, x: 0, y: 3), Node(id: 3, x: 4, y: 0)],
            members: [
                Member(id: 1, start: 1, end: 2), Member(id: 2, start: 1, end: 3), Member(id: 3, start: 2, end: 3),
            ],
            supports: [Support(node: 1, type: .pin), Support(node: 2, type: .rollerY)],
            loads: [NodalLoad(node: 3, fy: -12)]
        )
        let result = try Analysis.solve(model)

        #expect(isClose(try #require(result.result(for: 1)).axial, -12))
        #expect(isClose(try #require(result.result(for: 2)).axial, -16))
        #expect(isClose(try #require(result.result(for: 3)).axial, 20))

        let pin = try #require(result.reaction(at: 1))
        #expect(isClose(pin.rx, 16))
        #expect(isClose(pin.ry, 12))
        let roller = try #require(result.reaction(at: 2))
        #expect(isClose(roller.rx, -16))
        #expect(roller.ry == 0)

        // 滾支承節點可以沿 y 移動：桿件 1 受壓 12 kN、長 3 m
        let free = try #require(result.displacement(of: 2))
        #expect(free.ux == 0)
        #expect(isClose(free.uy, -12 * 3 / Models.axialRigidity))
    }

    @Test("rollerX 只拘束 uy")
    func rollerXSupport() throws {
        let model = Models.triangle
        let result = try Analysis.solve(model)
        // 外力 (6, −8) 作用在 (0, 3)；鉸支承在 (0, 0)，滾支承在 (4, 0)
        // 對節點 1 取力矩：4·R2y − 3·6 = 0
        let roller = try #require(result.reaction(at: 2))
        #expect(roller.rx == 0)
        #expect(isClose(roller.ry, 4.5))
        let pin = try #require(result.reaction(at: 1))
        #expect(isClose(pin.rx, -6))
        #expect(isClose(pin.ry, 3.5))
        #expect(try #require(result.displacement(of: 2)).uy == 0)
        #expect(try #require(result.displacement(of: 2)).ux != 0)
    }

    @Test("fixed 在桁架中等同 pin")
    func fixedEqualsPin() throws {
        var model = ExampleLibrary.posterTruss.model
        let reference = try Analysis.solve(model)
        model.setSupport(.fixed, at: 1)
        model.setSupport(.fixed, at: 2)
        let result = try Analysis.solve(model)
        #expect(result == reference)
        #expect(result.reactions.allSatisfy { $0.mz == 0 })
    }

    @Test("桁架忽略載重中的彎矩")
    func ignoresMoment() throws {
        var model = ExampleLibrary.posterTruss.model
        let reference = try Analysis.solve(model)
        model.setLoad(fy: -10, m: 123, at: 3)
        #expect(try Analysis.solve(model) == reference)
    }

    @Test("桿件起訖順序不影響軸力")
    func memberOrientation() throws {
        var model = ExampleLibrary.posterTruss.model
        let reference = try Analysis.solve(model)
        model.members = [Member(id: 1, start: 1, end: 3), Member(id: 2, start: 2, end: 3)]
        let result = try Analysis.solve(model)
        for (actual, expected) in zip(result.members, reference.members) {
            #expect(isClose(actual.axial, expected.axial))
            #expect(isClose(actual.stress, expected.stress))
        }
        for (actual, expected) in zip(result.displacements, reference.displacements) {
            #expect(isClose(actual.ux, expected.ux))
            #expect(isClose(actual.uy, expected.uy))
        }
    }

    @Test("單位換算：EA = E × A × 100、σ = N × 10 / A")
    func unitConversion() throws {
        // 單一水平桿：左端鉸支承，右端只能水平移動，受 30 kN 拉力
        var model = StructureModel(
            kind: .truss,
            nodes: [Node(id: 1, x: 0, y: 0), Node(id: 2, x: 2, y: 0)],
            members: [Member(id: 1, start: 1, end: 2, elasticModulus: 70, area: 25)],
            supports: [Support(node: 1, type: .pin), Support(node: 2, type: .rollerX)],
            loads: [NodalLoad(node: 2, fx: 30)]
        )
        let result = try Analysis.solve(model)
        let member = try #require(result.result(for: 1))
        #expect(isClose(member.axial, 30))
        #expect(isClose(member.stress, 12))
        // δ = N·L / EA，EA = 70 × 25 × 100 = 175 000 kN
        #expect(isClose(try #require(result.displacement(of: 2)).ux, 30 * 2 / 175_000.0))

        // 桁架不使用 I：改成 0 也不影響
        model.updateMember(1, inertia: 0)
        #expect(try Analysis.solve(model) == result)
    }

    @Test("Warren 桁架：對稱載重下的反力與弦桿軸力")
    func warrenTruss() throws {
        let result = try Analysis.solve(ExampleLibrary.warrenTruss.model)
        #expect(isClose(try #require(result.reaction(at: 1)).ry, 20))
        #expect(isClose(try #require(result.reaction(at: 4)).ry, 20))
        #expect(isClose(try #require(result.reaction(at: 1)).rx, 0, absolute: 1e-9))

        // 端斜桿：垂直分量平衡反力 20 kN，桿長 √13、高 3
        let endDiagonal = -20 * (13.0).squareRoot() / 3
        #expect(isClose(try #require(result.result(for: 6)).axial, endDiagonal))
        #expect(isClose(try #require(result.result(for: 11)).axial, endDiagonal))
        // 中央下弦：對上弦節點 6 取力矩，M = 20·6 − 20·2 = 80，除以高度 3
        #expect(isClose(try #require(result.result(for: 2)).axial, 80.0 / 3))
        // 上弦：對下弦節點 2 取力矩，M = 20·4 = 80，受壓
        #expect(isClose(try #require(result.result(for: 4)).axial, -80.0 / 3))
        #expect(isClose(try #require(result.result(for: 5)).axial, -80.0 / 3))
    }
}
