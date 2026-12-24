import Testing

@testable import StructureKit

@Suite("內建範例")
struct ExampleLibraryTests {
    @Test("至少 6 個範例，id 不重複，桁架與梁都有")
    func catalogue() {
        let all = ExampleLibrary.all
        #expect(all.count >= 6)
        #expect(Set(all.map(\.id)).count == all.count)
        #expect(all.contains { $0.kind == .truss })
        #expect(all.contains { $0.kind == .beam })
        #expect(all.allSatisfy { !$0.id.isEmpty })
    }

    @Test("id 是穩定的字串")
    func stableIdentifiers() {
        #expect(
            ExampleLibrary.all.map(\.id) == [
                "truss-poster", "truss-warren", "truss-roof", "truss-braced-panel",
                "beam-poster", "beam-simply-supported", "beam-cantilever", "beam-two-span", "beam-fixed-fixed",
            ])
    }

    @Test("依 id 查詢")
    func lookup() {
        #expect(ExampleLibrary.example(id: "beam-poster") == ExampleLibrary.posterBeam)
        #expect(ExampleLibrary.example(id: "truss-warren") == ExampleLibrary.warrenTruss)
        #expect(ExampleLibrary.example(id: "does-not-exist") == nil)
    }

    @Test("kind 與模型一致，id 的前綴也一致", arguments: ExampleLibrary.all)
    func kindMatchesModel(example: Example) {
        #expect(example.kind == example.model.kind)
        #expect(example.id.hasPrefix(example.kind.rawValue + "-"))
    }

    @Test("通過驗證，沒有任何錯誤或警告", arguments: ExampleLibrary.all)
    func validates(example: Example) {
        #expect(ModelValidator.validate(example.model).isEmpty)
    }

    @Test("可以成功求解，而且真的有位移與內力", arguments: ExampleLibrary.all)
    func solves(example: Example) throws {
        let model = example.model
        let result = try Analysis.solve(model)
        #expect(result.kind == example.kind)
        #expect(result.warnings.isEmpty)
        #expect(result.displacements.map(\.node) == model.nodes.map(\.id))
        #expect(result.members.map(\.member) == model.members.map(\.id))
        #expect(result.reactions.map(\.node) == model.nodes.map(\.id).filter { model.support(at: $0) != nil })
        #expect(result.maxAbsDisplacement > 0)
        switch example.kind {
        case .truss:
            #expect(result.members.contains { $0.axial != 0 })
            #expect(result.beamSamples(samplesPerMember: 4).isEmpty)
        case .beam:
            #expect(result.members.contains { $0.momentStart != 0 || $0.momentEnd != 0 })
            #expect(result.beamSamples(samplesPerMember: 4).count == model.members.count * 4)
        }
        for memberResult in result.members {
            let expectedLength = try #require(model.length(of: memberResult.member))
            #expect(isClose(memberResult.length, expectedLength))
        }
    }

    @Test("梁的範例符合梁編輯操作的不變量：節點依 x 排序、y 為 0、相鄰節點以一跨相連")
    func beamExamplesAreChains() {
        for example in ExampleLibrary.all where example.kind == .beam {
            let model = example.model
            let xs = model.nodes.map(\.x)
            #expect(zip(xs, xs.dropFirst()).allSatisfy { $0 < $1 }, "\(example.id)")
            #expect(model.nodes.allSatisfy { $0.y == 0 }, "\(example.id)")
            #expect(model.members.count == model.nodes.count - 1, "\(example.id)")
            for (index, member) in model.members.enumerated() {
                #expect(member.start == model.nodes[index].id, "\(example.id)")
                #expect(member.end == model.nodes[index + 1].id, "\(example.id)")
            }
        }
    }

    @Test("海報上的桁架：題目的幾何、支承與載重")
    func posterTrussDefinition() throws {
        let model = ExampleLibrary.posterTruss.model
        #expect(model.kind == .truss)
        // A(3,0)、B(3,4) 為鉸支承；C(0,0) 受 10 kN 向下
        let a = try #require(model.nodes.first { $0.x == 3 && $0.y == 0 })
        let b = try #require(model.nodes.first { $0.x == 3 && $0.y == 4 })
        let c = try #require(model.nodes.first { $0.x == 0 && $0.y == 0 })
        #expect(model.nodes.count == 3)
        #expect(model.support(at: a.id)?.type == .pin)
        #expect(model.support(at: b.id)?.type == .pin)
        #expect(model.support(at: c.id) == nil)
        #expect(model.load(at: c.id) == NodalLoad(node: c.id, fx: 0, fy: -10, m: 0))
        #expect(model.loads.count == 1)
        #expect(model.members.count == 2)
        #expect(model.member(between: c.id, and: a.id) != nil)
        #expect(model.member(between: c.id, and: b.id) != nil)
    }

    @Test("海報上的梁：題目的幾何、支承與載重")
    func posterBeamDefinition() throws {
        let model = ExampleLibrary.posterBeam.model
        #expect(model.kind == .beam)
        // A(0) 鉸支承、C(2) 滾支承、B(4) 自由端受 5 kN 向下
        #expect(model.nodes.map(\.x) == [0, 2, 4])
        let ids = model.nodes.map(\.id)
        #expect(model.support(at: ids[0])?.type == .pin)
        #expect(model.support(at: ids[1])?.type == .rollerX)
        #expect(model.support(at: ids[2]) == nil)
        #expect(model.loads == [NodalLoad(node: ids[2], fx: 0, fy: -5, m: 0)])
        #expect(model.members.count == 2)
    }

    @Test("交叉斜撐的方形桁架是靜不定，桿件軸力與力法的封閉解相同")
    func bracedPanel() throws {
        let model = ExampleLibrary.bracedPanelTruss.model
        // 桿件數 + 反力數 > 2 × 節點數
        let restraints = model.supports.reduce(0) { $0 + $1.type.restrainedDOFs(in: .truss).count }
        #expect(model.members.count + restraints > 2 * model.nodes.count)

        let result = try Analysis.solve(model)
        // 整體平衡：10 kN 向右作用在高度 3 m
        #expect(isClose(try #require(result.reaction(at: 1)).rx, -10))
        #expect(isClose(try #require(result.reaction(at: 1)).ry, -10))
        #expect(isClose(try #require(result.reaction(at: 2)).ry, 10))
        // 力法的封閉解（各桿 EA 相同）：多餘力 X = −5√2
        // 下弦與左柱 +5、右柱與上弦 −5、上升的對角桿 +5√2、下降的對角桿 −5√2
        let root2 = (2.0).squareRoot()
        let expected: [Int: Double] = [1: 5, 2: -5, 3: -5, 4: 5, 5: 5 * root2, 6: -5 * root2]
        for (member, axial) in expected {
            #expect(isClose(try #require(result.result(for: member)).axial, axial), "桿件 \(member)")
        }
    }

    @Test("屋頂桁架：對稱載重下反力各半，兩側對稱的桿件軸力相同")
    func roofTrussSymmetry() throws {
        let result = try Analysis.solve(ExampleLibrary.roofTruss.model)
        #expect(isClose(try #require(result.reaction(at: 1)).ry, 10))
        #expect(isClose(try #require(result.reaction(at: 5)).ry, 10))
        let pairs = [(1, 4), (2, 3), (5, 8), (6, 7), (9, 11), (12, 13)]
        for (left, right) in pairs {
            let a = try #require(result.result(for: left)).axial
            let b = try #require(result.result(for: right)).axial
            #expect(isClose(a, b, relative: 1e-9, absolute: 1e-9))
        }
        // 端部上弦：垂直分量平衡 10 kN 的反力，斜率 3:4
        #expect(isClose(try #require(result.result(for: 5)).axial, -10 / 0.6))
        // 端部下弦：平衡上弦的水平分量
        #expect(isClose(try #require(result.result(for: 1)).axial, 10 / 0.6 * 0.8))
    }
}
