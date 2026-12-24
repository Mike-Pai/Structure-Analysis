import Testing

@testable import StructureKit

@Suite("梁求解與封閉解比對")
struct BeamAnalysisTests {
    private let ei = Models.flexuralRigidity

    @Test("懸臂梁，自由端集中力")
    func cantilever() throws {
        let length = 3.0
        let load = 5.0
        let result = try Analysis.solve(Models.cantilever(length: length, load: load))
        #expect(result.kind == .beam)
        #expect(result.warnings.isEmpty)

        let tip = try #require(result.displacement(of: 2))
        #expect(tip.ux == 0)
        #expect(isClose(tip.uy, -load * length * length * length / (3 * ei)))
        #expect(isClose(tip.rz, -load * length * length / (2 * ei)))
        #expect(result.displacement(of: 1) == NodeDisplacement(node: 1, ux: 0, uy: 0, rz: 0))

        // 固定端：向上的反力與逆時針的反力矩
        #expect(result.reactions.count == 1)
        let fixed = try #require(result.reaction(at: 1))
        #expect(fixed.rx == 0)
        #expect(isClose(fixed.ry, load))
        #expect(isClose(fixed.mz, load * length))

        // 剪力為正的常數；固定端彎矩為負（上緣受拉），自由端為 0
        let member = try #require(result.result(for: 1))
        #expect(isClose(member.length, length))
        #expect(isClose(member.shearStart, load))
        #expect(isClose(member.shearEnd, load))
        #expect(isClose(member.momentStart, -load * length))
        #expect(member.momentEnd == 0)
        #expect(member.axial == 0 && member.stress == 0)

        #expect(isClose(result.maxAbsDisplacement, load * length * length * length / (3 * ei)))
    }

    @Test("簡支梁，中點集中力")
    func simplySupported() throws {
        let span = 6.0
        let load = 10.0
        let result = try Analysis.solve(Models.threeNodeBeam(span: span, left: .pin, right: .rollerX, load: load))

        let middle = try #require(result.displacement(of: 2))
        #expect(isClose(middle.uy, -load * span * span * span / (48 * ei)))
        #expect(middle.rz == 0)
        let endRotation = load * span * span / (16 * ei)
        #expect(isClose(try #require(result.displacement(of: 1)).rz, -endRotation))
        #expect(isClose(try #require(result.displacement(of: 3)).rz, endRotation))

        #expect(isClose(try #require(result.reaction(at: 1)).ry, load / 2))
        #expect(isClose(try #require(result.reaction(at: 3)).ry, load / 2))
        #expect(result.reactions.allSatisfy { $0.mz == 0 && $0.rx == 0 })

        // 左半跨剪力 +P/2、右半跨 −P/2；中點彎矩 +PL/4（下緣受拉）
        let left = try #require(result.result(for: 1))
        #expect(isClose(left.shearStart, load / 2))
        #expect(isClose(left.shearEnd, load / 2))
        #expect(left.momentStart == 0)
        #expect(isClose(left.momentEnd, load * span / 4))
        let right = try #require(result.result(for: 2))
        #expect(isClose(right.shearStart, -load / 2))
        #expect(isClose(right.shearEnd, -load / 2))
        #expect(isClose(right.momentStart, load * span / 4))
        #expect(right.momentEnd == 0)
    }

    @Test("兩端固定梁，中點集中力")
    func fixedFixed() throws {
        let span = 4.0
        let load = 10.0
        let result = try Analysis.solve(Models.threeNodeBeam(span: span, left: .fixed, right: .fixed, load: load))

        let middle = try #require(result.displacement(of: 2))
        #expect(isClose(middle.uy, -load * span * span * span / (192 * ei)))
        #expect(middle.rz == 0)

        let left = try #require(result.reaction(at: 1))
        #expect(isClose(left.ry, load / 2))
        #expect(isClose(left.mz, load * span / 8))
        let right = try #require(result.reaction(at: 3))
        #expect(isClose(right.ry, load / 2))
        #expect(isClose(right.mz, -load * span / 8))

        // 兩端彎矩 −PL/8、中點 +PL/8
        let first = try #require(result.result(for: 1))
        #expect(isClose(first.momentStart, -load * span / 8))
        #expect(isClose(first.momentEnd, load * span / 8))
        #expect(isClose(first.shearStart, load / 2))
        let second = try #require(result.result(for: 2))
        #expect(isClose(second.momentStart, load * span / 8))
        #expect(isClose(second.momentEnd, -load * span / 8))
        #expect(isClose(second.shearStart, -load / 2))
    }

    @Test("兩跨連續梁，每跨中點集中力")
    func twoSpanContinuous() throws {
        // 兩跨各 L = 4 m、P = 10 kN：端支承 5P/16、中間支承 11P/8、中間支承彎矩 −3PL/16
        let result = try Analysis.solve(ExampleLibrary.twoSpanBeam.model)
        #expect(isClose(try #require(result.reaction(at: 1)).ry, 3.125))
        #expect(isClose(try #require(result.reaction(at: 3)).ry, 13.75))
        #expect(isClose(try #require(result.reaction(at: 5)).ry, 3.125))

        #expect(isClose(try #require(result.result(for: 2)).momentEnd, -7.5))
        #expect(isClose(try #require(result.result(for: 3)).momentStart, -7.5))
        // 載重點下方的彎矩：3.125 × 2
        #expect(isClose(try #require(result.result(for: 1)).momentEnd, 6.25))
        #expect(isClose(try #require(result.result(for: 4)).momentStart, 6.25))
        // 對稱：中間支承不轉動
        #expect(try #require(result.displacement(of: 3)).rz == 0)
        #expect(try #require(result.displacement(of: 3)).uy == 0)
    }

    @Test("海報範例：外伸梁")
    func posterBeam() throws {
        let result = try Analysis.solve(ExampleLibrary.posterBeam.model)
        // 對 A 取力矩：2·Rc = 5·4
        #expect(isClose(try #require(result.reaction(at: 1)).ry, -5))
        #expect(isClose(try #require(result.reaction(at: 2)).ry, 10))
        #expect(result.reaction(at: 3) == nil)

        // 支承 C 上方彎矩 −10 kN·m；外伸段剪力 +5
        let span = try #require(result.result(for: 1))
        #expect(isClose(span.shearStart, -5))
        #expect(span.momentStart == 0)
        #expect(isClose(span.momentEnd, -10))
        let overhang = try #require(result.result(for: 2))
        #expect(isClose(overhang.shearStart, 5))
        #expect(isClose(overhang.momentStart, -10))
        #expect(overhang.momentEnd == 0)

        // 自由端位移 −P·a²·(L + a) / (3EI)，a = L = 2
        #expect(isClose(try #require(result.displacement(of: 3)).uy, -5.0 * 4 * 4 / (3 * ei)))
        // 支承 C 的轉角 −P·a·L / (3EI)
        #expect(isClose(try #require(result.displacement(of: 2)).rz, -5.0 * 2 * 2 / (3 * ei)))
    }

    @Test("簡支梁端點受彎矩：節點不動但跨內有位移")
    func endMoment() throws {
        let span = 4.0
        let moment = 8.0
        let model = StructureModel(
            kind: .beam,
            nodes: [Node(id: 1, x: 0), Node(id: 2, x: span)],
            members: [Member(id: 1, start: 1, end: 2)],
            supports: [Support(node: 1, type: .pin), Support(node: 2, type: .rollerX)],
            loads: [NodalLoad(node: 1, m: moment)]
        )
        let result = try Analysis.solve(model)

        #expect(isClose(try #require(result.displacement(of: 1)).rz, moment * span / (3 * ei)))
        #expect(isClose(try #require(result.displacement(of: 2)).rz, -moment * span / (6 * ei)))
        #expect(result.displacements.allSatisfy { $0.uy == 0 })

        #expect(isClose(try #require(result.reaction(at: 1)).ry, moment / span))
        #expect(isClose(try #require(result.reaction(at: 2)).ry, -moment / span))

        // 逆時針的外加彎矩讓梁向上拱：彎矩為負
        let member = try #require(result.result(for: 1))
        #expect(isClose(member.momentStart, -moment))
        #expect(member.momentEnd == 0)
        #expect(isClose(member.shearStart, moment / span))

        // 最大位移 M·L² / (9√3·EI) 發生在跨內
        #expect(isClose(result.maxAbsDisplacement, moment * span * span / (9 * (3.0).squareRoot() * ei)))
        #expect(isClose(result.equilibriumResidual(for: model).maxAbs, 0, absolute: 1e-9))
    }

    @Test("各跨的 EI 不同：階梯形懸臂梁")
    func steppedCantilever() throws {
        // 固定端 0–2 m 為 EI₁ = 2000，2–3 m 為 EI₂ = 1000（I = 500 cm⁴），自由端受 6 kN 向下
        // δ = P·[(L³ − b³)/(3EI₁) + b³/(3EI₂)]，b = 1
        let model = StructureModel(
            kind: .beam,
            nodes: [Node(id: 1, x: 0), Node(id: 2, x: 2), Node(id: 3, x: 3)],
            members: [Member(id: 1, start: 1, end: 2), Member(id: 2, start: 2, end: 3, inertia: 500)],
            supports: [Support(node: 1, type: .fixed)],
            loads: [NodalLoad(node: 3, fy: -6)]
        )
        let result = try Analysis.solve(model)
        #expect(isClose(try #require(result.displacement(of: 3)).uy, -0.028))
    }

    @Test("單位換算：EI = E × I × 0.01")
    func unitConversion() throws {
        var model = Models.cantilever(length: 2, load: 3)
        model.updateMember(1, elasticModulus: 70, inertia: 2500)
        let result = try Analysis.solve(model)
        // EI = 70 × 2500 × 0.01 = 1750 kN·m²
        #expect(isClose(try #require(result.displacement(of: 2)).uy, -3.0 * 8 / (3 * 1750)))

        // 梁不使用 A：改成 0 也不影響
        model.updateMember(1, area: 0)
        #expect(try Analysis.solve(model) == result)
    }

    @Test("梁忽略載重中的 fx")
    func ignoresHorizontalForce() throws {
        var model = ExampleLibrary.posterBeam.model
        let reference = try Analysis.solve(model)
        model.setLoad(fx: 99, fy: -5, at: 3)
        #expect(try Analysis.solve(model) == reference)
    }

    @Test("pin 與 rollerX 在梁上作用相同")
    func pinEqualsRollerX() throws {
        let a = try Analysis.solve(Models.threeNodeBeam(span: 6, left: .pin, right: .rollerX, load: 10))
        let b = try Analysis.solve(Models.threeNodeBeam(span: 6, left: .rollerX, right: .pin, load: 10))
        #expect(a == b)
    }

    @Test("梁上的 rollerY 沒有作用：照樣回報一筆全為 0 的反力，並有警告")
    func rollerYIsIneffective() throws {
        var model = Models.threeNodeBeam(span: 6, left: .pin, right: .rollerX, load: 10)
        let reference = try Analysis.solve(model)
        model.setSupport(.rollerY, at: 2)
        let result = try Analysis.solve(model)

        #expect(result.warnings == [ValidationIssue(code: .ineffectiveSupport, nodes: [2])])
        #expect(result.reaction(at: 2) == Reaction(node: 2, rx: 0, ry: 0, mz: 0))
        #expect(result.displacements == reference.displacements)
        #expect(result.members == reference.members)
    }

    @Test("桿件起訖順序相反、節點沒有排序：結果以 x 較小的一端為起點")
    func reversedAndUnsorted() throws {
        let reference = try Analysis.solve(ExampleLibrary.posterBeam.model)
        let model = StructureModel(
            kind: .beam,
            nodes: [Node(id: 3, x: 4), Node(id: 1, x: 0), Node(id: 2, x: 2)],
            members: [Member(id: 2, start: 3, end: 2), Member(id: 1, start: 2, end: 1)],
            supports: [Support(node: 2, type: .rollerX), Support(node: 1, type: .pin)],
            loads: [NodalLoad(node: 3, fy: -5)]
        )
        let result = try Analysis.solve(model)

        #expect(result.displacements.map(\.node) == [3, 1, 2])
        #expect(result.reactions.map(\.node) == [1, 2])
        #expect(result.members.map(\.member) == [2, 1])
        for expected in reference.members {
            let actual = try #require(result.result(for: expected.member))
            #expect(isClose(actual.shearStart, expected.shearStart))
            #expect(isClose(actual.momentStart, expected.momentStart, absolute: 1e-9))
            #expect(isClose(actual.shearEnd, expected.shearEnd))
            #expect(isClose(actual.momentEnd, expected.momentEnd, absolute: 1e-9))
        }
        for expected in reference.displacements {
            let actual = try #require(result.displacement(of: expected.node))
            #expect(isClose(actual.uy, expected.uy))
            #expect(isClose(actual.rz, expected.rz))
        }
        // 取樣點仍然由左到右
        let xs = result.beamSamples(samplesPerMember: 3).map(\.x)
        #expect(xs == [0, 1, 2, 2, 3, 4])
    }
}

@Suite("梁的連續曲線取樣")
struct BeamSampleTests {
    private let ei = Models.flexuralRigidity

    @Test("懸臂梁：取樣值與封閉解相同")
    func cantileverCurve() throws {
        let length = 3.0
        let load = 5.0
        let result = try Analysis.solve(Models.cantilever(length: length, load: load))
        let samples = result.beamSamples(samplesPerMember: 7)
        #expect(samples.count == 7)
        for (index, sample) in samples.enumerated() {
            let x = Double(index) * 0.5
            #expect(isClose(sample.x, x))
            #expect(sample.member == 1)
            #expect(isClose(sample.deflection, -load * x * x * (3 * length - x) / (6 * ei), absolute: 1e-14))
            #expect(isClose(sample.rotation, -load * x * (2 * length - x) / (2 * ei), absolute: 1e-14))
            #expect(isClose(sample.moment, -load * (length - x), absolute: 1e-10))
            #expect(isClose(sample.shear, load))
        }
    }

    @Test("簡支梁：集中力處有兩個 x 相同、剪力不同的點，位移、轉角、彎矩連續")
    func shearJumpAtLoad() throws {
        let span = 6.0
        let load = 10.0
        let result = try Analysis.solve(Models.threeNodeBeam(span: span, left: .pin, right: .rollerX, load: load))
        let samples = result.beamSamples(samplesPerMember: 5)
        #expect(samples.count == 10)
        #expect(samples.map(\.member) == [1, 1, 1, 1, 1, 2, 2, 2, 2, 2])

        let before = samples[4]
        let after = samples[5]
        #expect(before.x == 3 && after.x == 3)
        #expect(isClose(before.shear, load / 2))
        #expect(isClose(after.shear, -load / 2))
        #expect(before.deflection == after.deflection)
        #expect(before.rotation == after.rotation)
        #expect(isClose(before.moment, after.moment))
        #expect(isClose(before.moment, load * span / 4))

        // 左半跨：v(x) = −P·x·(3L² − 4x²) / (48EI)
        for sample in samples.prefix(5) {
            let x = sample.x
            #expect(isClose(sample.deflection, -load * x * (3 * span * span - 4 * x * x) / (48 * ei), absolute: 1e-14))
            #expect(isClose(sample.moment, load / 2 * x, absolute: 1e-10))
        }
        // 對稱
        for (left, right) in zip(samples.prefix(5), samples.suffix(5).reversed()) {
            #expect(isClose(left.deflection, right.deflection, absolute: 1e-14))
            #expect(isClose(left.rotation, -right.rotation, absolute: 1e-14))
            #expect(isClose(left.moment, right.moment, absolute: 1e-10))
        }
    }

    @Test("每支桿件兩端的取樣值就是節點位移與桿端內力", arguments: ExampleLibrary.all.filter { $0.kind == .beam })
    func endpointValues(example: Example) throws {
        let model = example.model
        let result = try Analysis.solve(model)
        let count = 6
        let samples = result.beamSamples(samplesPerMember: count)
        #expect(samples.count == model.members.count * count)

        for chunkStart in stride(from: 0, to: samples.count, by: count) {
            let first = samples[chunkStart]
            let last = samples[chunkStart + count - 1]
            #expect(first.member == last.member)
            let member = try #require(model.member(id: first.member))
            let memberResult = try #require(result.result(for: first.member))
            let start = try #require(model.node(id: member.start))
            let end = try #require(model.node(id: member.end))
            let (left, right) = start.x <= end.x ? (start, end) : (end, start)
            let leftDisplacement = try #require(result.displacement(of: left.id))
            let rightDisplacement = try #require(result.displacement(of: right.id))

            #expect(first.x == left.x)
            #expect(first.deflection == leftDisplacement.uy)
            #expect(first.rotation == leftDisplacement.rz)
            #expect(first.moment == memberResult.momentStart)
            #expect(first.shear == memberResult.shearStart)

            #expect(last.x == right.x)
            #expect(last.deflection == rightDisplacement.uy)
            #expect(last.rotation == rightDisplacement.rz)
            #expect(last.moment == memberResult.momentEnd)
            #expect(last.shear == memberResult.shearEnd)
        }
    }

    @Test("取樣點由左到右；相鄰桿件交界處位移與轉角連續", arguments: ExampleLibrary.all.filter { $0.kind == .beam })
    func continuity(example: Example) throws {
        let result = try Analysis.solve(example.model)
        let count = 9
        let samples = result.beamSamples(samplesPerMember: count)
        let xs = samples.map(\.x)
        #expect(zip(xs, xs.dropFirst()).allSatisfy { $0 <= $1 })

        let bounds = try #require(example.model.bounds)
        #expect(xs.first == bounds.minX)
        #expect(xs.last == bounds.maxX)

        for boundary in stride(from: count, to: samples.count, by: count) {
            let before = samples[boundary - 1]
            let after = samples[boundary]
            #expect(before.x == after.x)
            #expect(before.deflection == after.deflection)
            #expect(before.rotation == after.rotation)
        }

        // 跨內：相鄰取樣點的位移差不應突然跳動（三次曲線，步長很小）
        let largest = samples.map { abs($0.deflection) }.max() ?? 0
        for (a, b) in zip(samples, samples.dropFirst()) {
            #expect(abs(a.deflection - b.deflection) <= largest * 0.6 + 1e-12)
        }
    }

    @Test("交界處沒有外加彎矩時彎矩連續；剪力的跳動等於該節點的外力加反力")
    func jumpsMatchNodalForces() throws {
        let model = ExampleLibrary.twoSpanBeam.model
        let result = try Analysis.solve(model)
        let count = 4
        let samples = result.beamSamples(samplesPerMember: count)

        for boundary in stride(from: count, to: samples.count, by: count) {
            let before = samples[boundary - 1]
            let after = samples[boundary]
            let node = try #require(model.nodes.first { $0.x == after.x })
            let applied = (model.load(at: node.id)?.fy ?? 0) + (result.reaction(at: node.id)?.ry ?? 0)
            #expect(isClose(after.shear - before.shear, applied, absolute: 1e-9))
            #expect(isClose(after.moment, before.moment, absolute: 1e-9))
        }
    }

    @Test("samplesPerMember 小於 2 時每支桿件仍取兩端")
    func minimumSampleCount() throws {
        let result = try Analysis.solve(ExampleLibrary.posterBeam.model)
        for requested in [-5, 0, 1, 2] {
            let samples = result.beamSamples(samplesPerMember: requested)
            #expect(samples.map(\.x) == [0, 2, 2, 4])
        }
        #expect(result.beamSamples(samplesPerMember: 3).map(\.x) == [0, 1, 2, 2, 3, 4])
        #expect(result.beamSamples(samplesPerMember: 1_000_000).count == 2 * 10_000)
    }

    @Test("桁架沒有取樣點")
    func trussHasNoSamples() throws {
        let result = try Analysis.solve(ExampleLibrary.posterTruss.model)
        #expect(result.beamSamples(samplesPerMember: 10).isEmpty)
    }

    @Test("四條取樣曲線彼此一致：EI·v″ = M、dM/dx = V、v′ = 轉角（正負號慣例的交叉檢查）")
    func sampledCurvesAreMutuallyConsistent() throws {
        // 各跨 EI 不同、桿件起訖順序相反、節點沒有排序，支承上也有載重
        let stepped = StructureModel(
            kind: .beam,
            nodes: [Node(id: 40, x: 7.5), Node(id: 10, x: -1), Node(id: 30, x: 4), Node(id: 20, x: 1.5)],
            members: [
                Member(id: 3, start: 40, end: 30, elasticModulus: 70, inertia: 5200),
                Member(id: 1, start: 20, end: 10, elasticModulus: 210, inertia: 800),
                Member(id: 2, start: 20, end: 30, elasticModulus: 30, inertia: 24000),
            ],
            supports: [Support(node: 10, type: .fixed), Support(node: 30, type: .rollerX)],
            loads: [
                NodalLoad(node: 20, fy: -12, m: 5), NodalLoad(node: 40, fy: 7, m: -3), NodalLoad(node: 30, fy: -4, m: 2),
            ]
        )
        let models = ExampleLibrary.all.filter { $0.kind == .beam }.map(\.model) + [stepped]
        let count = 11

        for model in models {
            let result = try Analysis.solve(model)
            let samples = result.beamSamples(samplesPerMember: count)
            #expect(samples.count == model.members.count * count)

            for first in stride(from: 0, to: samples.count, by: count) {
                let span = Array(samples[first..<(first + count)])
                let member = try #require(model.member(id: span[0].member))
                let rigidity = member.flexuralRigidity
                #expect(span.allSatisfy { $0.member == member.id })

                for index in 1..<(count - 1) {
                    let step = span[index + 1].x - span[index].x
                    let before = span[index - 1]
                    let here = span[index]
                    let after = span[index + 1]

                    // 三次曲線的二階中央差分就是二階導數：EI·v″ = M（下緣受拉為正）
                    let curvature = (after.deflection - 2 * here.deflection + before.deflection) / (step * step)
                    #expect(isClose(rigidity * curvature, here.moment, relative: 1e-6, absolute: 1e-7))

                    // 彎矩是直線，斜率就是剪力
                    let slope = (after.moment - before.moment) / (2 * step)
                    #expect(isClose(slope, here.shear, relative: 1e-9, absolute: 1e-9))

                    // 三次曲線的一階中央差分比導數多出 h²·v‴/6，而 EI·v‴ = V
                    let difference = (after.deflection - before.deflection) / (2 * step)
                    let rotation = difference - step * step * here.shear / (6 * rigidity)
                    #expect(isClose(rotation, here.rotation, relative: 1e-6, absolute: 1e-10))
                }
            }
        }
    }

    @Test("一跨撓度曲線的最大絕對值與密集取樣相符，包含純三次、二次、直線等退化情況")
    func maxAbsDeflectionMatchesDenseSampling() {
        func segment(_ values: (Double, Double, Double, Double), length: Double) -> BeamSegment {
            BeamSegment(
                member: 1, startX: 0, endX: length, length: length,
                startDeflection: values.0, startRotation: values.1,
                endDeflection: values.2, endRotation: values.3,
                startShear: 0, startMoment: 0, endShear: 0, endMoment: 0
            )
        }
        // (左端位移, 左端轉角, 右端位移, 右端轉角)，長度 2
        var cases: [(Double, Double, Double, Double)] = [
            (0, 0, 1, 1.5),  // v = ξ³：導數在 ξ = 0 有重根
            (0, 0, 1, 1),  // v = ξ²
            (1, 0.5, 2, 0.5),  // 直線
            (0, 0, 0, 0),  // 全為 0
            (0, 1, 0, -1),  // 對稱拋物線，極值在中點
            (0, 1, 0, 1),  // S 形：跨內有一正一負兩個極值
            (-1, 4, 1, 4),  // 極值在跨內，而且比兩端都大
            (3, 0, -3, 0),  // 兩端水平，極值就在端點
        ]
        var generator = SeededGenerator(seed: 2024)
        for _ in 0..<300 {
            func value() -> Double { Double(generator.int(below: 2001)) / 100 - 10 }
            cases.append((value(), value(), value(), value()))
        }

        for values in cases {
            for length in [2.0, 0.37, 11.5] {
                let span = segment(values, length: length)
                let steps = 20_000
                var sampled = 0.0
                for step in 0...steps {
                    sampled = max(sampled, abs(span.deflection(at: Double(step) / Double(steps))))
                }
                let exact = span.maxAbsDeflection
                // 解析解不會比取樣小；取樣間距造成的落差遠小於 1e-6
                #expect(exact >= sampled - 1e-12 * max(1, sampled))
                #expect(exact <= sampled + 1e-6 * max(1, sampled))
            }
        }
    }
}
