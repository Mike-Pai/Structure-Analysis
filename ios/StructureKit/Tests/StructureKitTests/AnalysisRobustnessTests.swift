import Testing

@testable import StructureKit

@Suite("求解的邊界情況")
struct AnalysisRobustnessTests {
    // MARK: 錯誤回報

    @Test("驗證有錯誤時回報 invalidModel，附上驗證的所有問題")
    func invalidModel() {
        var model = Models.triangle
        model.members[0].area = 0
        model.loads = []
        let expected = ModelValidator.validate(model)
        #expect(expected.map(\.code) == [.nonPositiveProperty, .noLoads])
        #expect(solveError(model) == .invalidModel(expected))
    }

    @Test("空的模型回報 invalidModel")
    func emptyModel() {
        for kind in StructureKind.allCases {
            guard case .invalidModel(let issues)? = solveError(StructureModel(kind: kind)) else {
                Issue.record("\(kind) 應該回報 invalidModel")
                continue
            }
            #expect(issues.contains { $0.code == .noNodes })
        }
    }

    @Test("不穩定：沒有斜桿的矩形桁架")
    func trussMechanism() {
        let model = Models.rectangleWithoutDiagonal
        #expect(!ModelValidator.validate(model).hasErrors)
        guard case .unstable(let node?, let dof?)? = solveError(model) else {
            Issue.record("應該回報 unstable 並指出節點與自由度")
            return
        }
        #expect(model.node(id: node) != nil)
        #expect(dof == .ux || dof == .uy)
        // 指出的自由度必須是沒有被支承拘束的
        #expect(model.support(at: node)?.type.restrains(dof, in: .truss) != true)
    }

    @Test("不穩定：三點共線的桁架，指出中間節點的 uy")
    func collinearTruss() {
        let model = StructureModel(
            kind: .truss,
            nodes: [Node(id: 11, x: 0, y: 0), Node(id: 22, x: 2, y: 0), Node(id: 33, x: 4, y: 0)],
            members: [Member(id: 1, start: 11, end: 22), Member(id: 2, start: 22, end: 33)],
            supports: [Support(node: 11, type: .pin), Support(node: 33, type: .pin)],
            loads: [NodalLoad(node: 22, fy: -1)]
        )
        #expect(solveError(model) == .unstable(node: 22, dof: .uy))
    }

    @Test("不穩定：梁分成兩段，其中一段沒有支承")
    func detachedBeamSegment() {
        let model = StructureModel(
            kind: .beam,
            nodes: [Node(id: 1, x: 0), Node(id: 2, x: 2), Node(id: 3, x: 4), Node(id: 4, x: 6)],
            members: [Member(id: 1, start: 1, end: 2), Member(id: 2, start: 3, end: 4)],
            supports: [Support(node: 1, type: .fixed)],
            loads: [NodalLoad(node: 4, fy: -1)]
        )
        #expect(!ModelValidator.validate(model).hasErrors)
        guard case .unstable(let node?, _)? = solveError(model) else {
            Issue.record("應該回報 unstable")
            return
        }
        #expect(node == 3 || node == 4)
    }

    @Test("極短的梁段接很長的梁段仍然可以計算，而且結果正確", arguments: [0.05, 0.005, 0.001, 0.0001])
    func veryShortBeamSegmentIsSolved(firstSegment: Double) throws {
        // 短梁段的 12EI/L³ 比長梁段的 4EI/L 大上十幾個數量級；奇異判定若以整個矩陣的
        // 最大對角元素為基準，這根穩定的懸臂梁就會被誤判為不穩定。
        var model = StructureModel(kind: .beam)
        for x in [0, firstSegment, 10] {
            model.addBeamNode(x: x)
        }
        model.setSupport(.fixed, at: 1)
        model.setLoad(fy: -1, at: 3)

        // 自由端位移 PL³/3EI，固定端彎矩 PL
        let result = try Analysis.solve(model)
        let tip = try #require(result.displacement(of: 3))
        #expect(isClose(tip.uy, -1000.0 / (3 * Models.flexuralRigidity), relative: 1e-6))
        #expect(isClose(try #require(result.reaction(at: 1)).mz, 10, relative: 1e-6))
    }

    @Test("梁只有一個有效拘束時，在求解之前就被驗證擋下")
    func insufficientRestraintsIsInvalid() {
        let model = Models.threeNodeBeam(span: 4, left: .pin, right: .rollerY, load: 1)
        guard case .invalidModel(let issues)? = solveError(model) else {
            Issue.record("應該回報 invalidModel")
            return
        }
        #expect(issues.contains { $0.code == .insufficientRestraints })
    }

    @Test("數值溢位時回報 numerical")
    func numericalOverflow() {
        var model = ExampleLibrary.posterTruss.model
        model.updateMember(1, elasticModulus: 1e300, area: 1e300)
        #expect(!ModelValidator.validate(model).hasErrors)
        #expect(solveError(model) == .numerical)

        var beam = ExampleLibrary.cantileverBeam.model
        beam.updateMember(1, elasticModulus: 1e300, inertia: 1e300)
        #expect(solveError(beam) == .numerical)
    }

    @Test("剛度是有限數，但位移算出來超出倍精度範圍時回報 numerical")
    func displacementOverflow() {
        // EA = 1e-297 kN，載重 1e20 kN：位移約 1e317 m，超出倍精度的上限
        var truss = ExampleLibrary.posterTruss.model
        for member in truss.members {
            truss.updateMember(member.id, elasticModulus: 1e-300)
        }
        truss.setLoad(fy: -1e20, at: 3)
        #expect(!ModelValidator.validate(truss).hasErrors)
        #expect(solveError(truss) == .numerical)

        var beam = Models.cantilever(length: 3, load: 1e20)
        beam.updateMember(1, elasticModulus: 1e-300)
        #expect(!ModelValidator.validate(beam).hasErrors)
        #expect(solveError(beam) == .numerical)

        // 同樣的剛度配上普通的載重就可以正常求解
        truss.setLoad(fy: -1e-290, at: 3)
        #expect(solveError(truss) == nil)
    }

    @Test("亂數產生的各種模型（多半不合法）都不會讓驗證、求解或編輯操作當掉")
    func garbageModelsDoNotCrash() {
        var generator = SeededGenerator(seed: 7)
        let ids = [1, 2, 3, 4, 5, 1, 2, 3, 0, -1, Int.max, Int.min]
        let sane: [Double] = [0, 1, 2, 3, 4, -1, 2.5, 200, 10, 1000]
        let wild: [Double] = [1e-10, -1e-10, 1e300, -1e300, .infinity, -.infinity, .nan, -0.0, 5e-324]
        var solved = 0
        var unstable = 0
        var invalid = 0

        let types = SupportType.allCases
        for iteration in 0..<4000 {
            func id() -> Int {
                ids[generator.int(below: generator.int(below: 8) == 0 ? ids.count : 5)]
            }
            func value() -> Double {
                generator.int(below: 12) == 0
                    ? wild[generator.int(below: wild.count)]
                    : sane[generator.int(below: sane.count)]
            }
            var model: StructureModel
            if iteration % 2 == 0 {
                // 從合法的範例出發，隨機破壞 0 到 2 個地方
                model = ExampleLibrary.all[generator.int(below: ExampleLibrary.all.count)].model
                for _ in 0..<generator.int(below: 3) {
                    let nodeIndex = generator.int(below: model.nodes.count)
                    let memberIndex = generator.int(below: model.members.count)
                    switch generator.int(below: 12) {
                    case 0: model.nodes[nodeIndex].x = value()
                    case 1: model.nodes[nodeIndex].y = value()
                    case 2: model.members[memberIndex].start = id()
                    case 3: model.members[memberIndex].elasticModulus = value()
                    case 4: model.members[memberIndex].area = value()
                    case 5: model.members[memberIndex].inertia = value()
                    case 6: model.supports.append(Support(node: id(), type: types[generator.int(below: types.count)]))
                    case 7: model.supports.remove(at: generator.int(below: model.supports.count))
                    case 8: model.loads.append(NodalLoad(node: id(), fx: value(), fy: value(), m: value()))
                    case 9: model.members.remove(at: memberIndex)
                    case 10: model.nodes.append(Node(id: id(), x: value(), y: value()))
                    default: model.members.append(Member(id: id(), start: id(), end: id()))
                    }
                    if model.nodes.isEmpty || model.members.isEmpty || model.supports.isEmpty { break }
                }
            } else {
                // 完全隨機拼湊
                let kind: StructureKind = generator.int(below: 2) == 0 ? .truss : .beam
                model = StructureModel(kind: kind)
                for _ in 0..<generator.int(below: 6) {
                    model.nodes.append(Node(id: id(), x: value(), y: kind == .beam && generator.int(below: 4) > 0 ? 0 : value()))
                }
                for _ in 0..<generator.int(below: 6) {
                    model.members.append(
                        Member(id: id(), start: id(), end: id(), elasticModulus: value(), area: value(), inertia: value())
                    )
                }
                for _ in 0..<generator.int(below: 4) {
                    model.supports.append(Support(node: id(), type: types[generator.int(below: types.count)]))
                }
                for _ in 0..<generator.int(below: 4) {
                    model.loads.append(NodalLoad(node: id(), fx: value(), fy: value(), m: value()))
                }
            }

            let issues = ModelValidator.validate(model)
            do {
                let result = try Analysis.solve(model)
                solved += 1
                #expect(!issues.hasErrors)
                #expect(result.warnings == issues)
                #expect(result.allValues.allSatisfy { $0.isFinite && !isNegativeZero($0) })
                #expect(result.displacements.count == model.nodes.filter { model.isConnected($0.id) }.count)
                #expect(result.members.count == model.members.count)
                let residual = result.equilibriumResidual(for: model)
                #expect(residual.fx.isFinite && residual.fy.isFinite && residual.m.isFinite)
            } catch {
                switch error {
                case .invalidModel(let reported):
                    invalid += 1
                    #expect(issues.hasErrors)
                    // 用雜湊比較：問題裡的 id 都是整數，不受 NaN 影響
                    #expect(reported == issues)
                case .unstable, .numerical:
                    unstable += 1
                    #expect(!issues.hasErrors)
                }
            }

            // 編輯操作與查詢也不能當掉
            var edited = model
            edited.addNode(x: value(), y: value())
            edited.addMember(from: id(), to: id())
            edited.moveNode(id(), toX: value(), y: value())
            edited.setSupport(generator.int(below: 2) == 0 ? .pin : nil, at: id())
            edited.setLoad(fx: value(), fy: value(), m: value(), at: id())
            edited.updateMember(id(), elasticModulus: value(), area: value(), inertia: value())
            edited.addBeamNode(x: value())
            edited.moveBeamNode(id(), toX: value())
            edited.removeBeamNode(id())
            edited.removeMember(id())
            edited.removeNode(id())
            _ = edited.bounds
            _ = edited.length(of: id())
            _ = edited.load(at: id())
            _ = edited.displayNumber(ofNode: id())
            _ = ModelValidator.validate(edited)
            _ = solveError(edited)
        }
        // 三種結果都要真的出現過，這個測試才有意義
        #expect(solved > 50)
        #expect(unstable > 0)
        #expect(invalid > 50)
    }

    // MARK: K_ff 為 0×0

    @Test("桁架所有自由度都被拘束：位移為 0，反力等於負的外力")
    func fullyRestrainedTruss() throws {
        let model = StructureModel(
            kind: .truss,
            nodes: [Node(id: 1, x: 0, y: 0), Node(id: 2, x: 3, y: 4)],
            members: [Member(id: 1, start: 1, end: 2)],
            supports: [Support(node: 1, type: .pin), Support(node: 2, type: .fixed)],
            loads: [NodalLoad(node: 1, fx: 1, fy: 2), NodalLoad(node: 2, fx: -3, fy: 4)]
        )
        let result = try Analysis.solve(model)
        #expect(
            result.displacements == [
                NodeDisplacement(node: 1, ux: 0, uy: 0, rz: 0),
                NodeDisplacement(node: 2, ux: 0, uy: 0, rz: 0),
            ])
        #expect(
            result.reactions == [
                Reaction(node: 1, rx: -1, ry: -2, mz: 0),
                Reaction(node: 2, rx: 3, ry: -4, mz: 0),
            ])
        #expect(result.members.map(\.axial) == [0])
        #expect(result.maxAbsDisplacement == 0)
        #expect(result.equilibriumResidual(for: model) == EquilibriumResidual(fx: 0, fy: 0, m: 0))
    }

    @Test("梁所有自由度都被拘束")
    func fullyRestrainedBeam() throws {
        let model = StructureModel(
            kind: .beam,
            nodes: [Node(id: 1, x: 0), Node(id: 2, x: 5)],
            members: [Member(id: 1, start: 1, end: 2)],
            supports: [Support(node: 1, type: .fixed), Support(node: 2, type: .fixed)],
            loads: [NodalLoad(node: 2, fy: -5, m: 2)]
        )
        let result = try Analysis.solve(model)
        #expect(result.displacements.allSatisfy { $0.uy == 0 && $0.rz == 0 })
        #expect(
            result.reactions == [
                Reaction(node: 1, rx: 0, ry: 0, mz: 0),
                Reaction(node: 2, rx: 0, ry: 5, mz: -2),
            ])
        let member = try #require(result.result(for: 1))
        #expect(member.shearStart == 0 && member.momentStart == 0 && member.shearEnd == 0 && member.momentEnd == 0)
        #expect(result.equilibriumResidual(for: model).maxAbs == 0)
    }

    // MARK: 載重的處理

    @Test("沒有載重：照樣求解，結果全為 0，並有 noLoads 警告")
    func noLoads() throws {
        var model = ExampleLibrary.roofTruss.model
        model.loads = []
        let result = try Analysis.solve(model)
        #expect(result.warnings == [ValidationIssue(code: .noLoads)])
        #expect(result.displacements.count == model.nodes.count)
        #expect(result.displacements.allSatisfy { $0.ux == 0 && $0.uy == 0 })
        #expect(result.reactions.allSatisfy { $0.rx == 0 && $0.ry == 0 })
        #expect(result.members.allSatisfy { $0.axial == 0 && $0.stress == 0 })
        #expect(result.members.allSatisfy { $0.length > 0 })
    }

    @Test("直接作用在受拘束自由度上的外力要從反力扣掉")
    func loadOnRestrainedDOF() throws {
        var model = ExampleLibrary.posterTruss.model
        model.setLoad(fx: 3, fy: -4, at: 1)
        let result = try Analysis.solve(model)
        let a = try #require(result.reaction(at: 1))
        #expect(isClose(a.rx, -10.5))
        #expect(isClose(a.ry, 4))
        // 其餘結果不受影響
        #expect(isClose(try #require(result.result(for: 2)).axial, 12.5))
        #expect(result.equilibriumResidual(for: model).maxAbs <= equilibriumTolerance(for: model))
    }

    @Test("梁支承上的外力與外加彎矩")
    func beamLoadOnSupport() throws {
        var model = Models.cantilever(length: 3, load: 5)
        model.setLoad(fy: -7, m: 4, at: 1)
        let result = try Analysis.solve(model)
        let fixed = try #require(result.reaction(at: 1))
        #expect(isClose(fixed.ry, 12))
        #expect(isClose(fixed.mz, 11))
        #expect(result.equilibriumResidual(for: model).maxAbs <= equilibriumTolerance(for: model))
    }

    @Test("同一個節點有多筆載重（直接建立的模型）：求解時相加")
    func duplicateLoadsAreSummed() throws {
        var model = ExampleLibrary.posterTruss.model
        let reference = try Analysis.solve(model)
        model.loads = [NodalLoad(node: 3, fy: -4), NodalLoad(node: 3, fy: -6)]
        let result = try Analysis.solve(model)
        #expect(result == reference)
        #expect(result.equilibriumResidual(for: model).maxAbs <= equilibriumTolerance(for: model))
    }

    // MARK: 沒有連到桿件的節點

    @Test("沒有連到桿件的節點不參與計算，身上的支承與載重都被忽略")
    func unconnectedNode() throws {
        let reference = try Analysis.solve(Models.triangle)
        var model = Models.triangle
        model.nodes.insert(Node(id: 50, x: -3, y: 7), at: 1)
        model.supports.append(Support(node: 50, type: .fixed))
        model.loads.append(NodalLoad(node: 50, fx: 100, fy: 100, m: 100))

        let result = try Analysis.solve(model)
        #expect(result.warnings == [ValidationIssue(code: .unconnectedNode, nodes: [50])])
        #expect(result.displacement(of: 50) == nil)
        #expect(result.reaction(at: 50) == nil)
        #expect(result.displacements == reference.displacements)
        #expect(result.reactions == reference.reactions)
        #expect(result.members == reference.members)
        #expect(result.equilibriumResidual(for: model).maxAbs <= equilibriumTolerance(for: Models.triangle))
    }

    // MARK: id 與排列

    /// 把模型的 id 換掉並把所有陣列反過來排。
    private func scrambled(_ model: StructureModel) -> (model: StructureModel, node: (Int) -> Int, member: (Int) -> Int) {
        let node: (Int) -> Int = { $0 * 37 + 5 }
        let member: (Int) -> Int = { 1000 - $0 * 13 }
        let result = StructureModel(
            kind: model.kind,
            nodes: model.nodes.reversed().map { Node(id: node($0.id), x: $0.x, y: $0.y) },
            members: model.members.reversed().map {
                Member(
                    id: member($0.id), start: node($0.end), end: node($0.start),
                    elasticModulus: $0.elasticModulus, area: $0.area, inertia: $0.inertia
                )
            },
            supports: model.supports.reversed().map { Support(node: node($0.node), type: $0.type) },
            loads: model.loads.reversed().map { NodalLoad(node: node($0.node), fx: $0.fx, fy: $0.fy, m: $0.m) }
        )
        return (result, node, member)
    }

    @Test("id 不連續、陣列順序與桿件方向都打亂後，結果依 id 對應仍然相同", arguments: ExampleLibrary.all)
    func scrambledIDsAndOrder(example: Example) throws {
        let reference = try Analysis.solve(example.model)
        let (model, mapNode, mapMember) = scrambled(example.model)
        let result = try Analysis.solve(model)

        #expect(result.displacements.map(\.node) == model.nodes.map(\.id))
        #expect(result.members.map(\.member) == model.members.map(\.id))

        for expected in reference.displacements {
            let actual = try #require(result.displacement(of: mapNode(expected.node)))
            #expect(isClose(actual.ux, expected.ux, relative: 1e-8, absolute: 1e-12))
            #expect(isClose(actual.uy, expected.uy, relative: 1e-8, absolute: 1e-12))
            #expect(isClose(actual.rz, expected.rz, relative: 1e-8, absolute: 1e-12))
        }
        for expected in reference.reactions {
            let actual = try #require(result.reaction(at: mapNode(expected.node)))
            #expect(isClose(actual.rx, expected.rx, relative: 1e-8, absolute: 1e-9))
            #expect(isClose(actual.ry, expected.ry, relative: 1e-8, absolute: 1e-9))
            #expect(isClose(actual.mz, expected.mz, relative: 1e-8, absolute: 1e-9))
        }
        #expect(result.reactions.count == reference.reactions.count)
        for expected in reference.members {
            let actual = try #require(result.result(for: mapMember(expected.member)))
            #expect(isClose(actual.length, expected.length))
            #expect(isClose(actual.axial, expected.axial, relative: 1e-8, absolute: 1e-9))
            #expect(isClose(actual.stress, expected.stress, relative: 1e-8, absolute: 1e-9))
            #expect(isClose(actual.shearStart, expected.shearStart, relative: 1e-8, absolute: 1e-9))
            #expect(isClose(actual.momentStart, expected.momentStart, relative: 1e-8, absolute: 1e-9))
            #expect(isClose(actual.shearEnd, expected.shearEnd, relative: 1e-8, absolute: 1e-9))
            #expect(isClose(actual.momentEnd, expected.momentEnd, relative: 1e-8, absolute: 1e-9))
        }
        #expect(isClose(result.maxAbsDisplacement, reference.maxAbsDisplacement, relative: 1e-8))
        #expect(result.equilibriumResidual(for: model).maxAbs <= equilibriumTolerance(for: model))
    }

    // MARK: 輸出的數值

    @Test("結果中沒有 -0.0、非有限數，也沒有絕對值小於 1e-12 的非零數", arguments: ExampleLibrary.all)
    func tidyOutput(example: Example) throws {
        let result = try Analysis.solve(example.model)
        for value in result.allValues {
            #expect(value.isFinite)
            #expect(!isNegativeZero(value))
            #expect(value == 0 || abs(value) >= 1e-12)
        }
        let residual = result.equilibriumResidual(for: example.model)
        for value in [residual.fx, residual.fy, residual.m] {
            #expect(value.isFinite)
            #expect(!isNegativeZero(value))
        }
    }

    @Test("容易算出 -0.0 的情況：對稱、零載重、全拘束")
    func noNegativeZero() throws {
        var mirrored = ExampleLibrary.posterTruss.model
        mirrored.nodes = mirrored.nodes.map { Node(id: $0.id, x: -$0.x, y: -$0.y) }
        mirrored.loads = [NodalLoad(node: 3, fx: -0.0, fy: 10, m: -0.0)]

        // 座標取負號後，原本在 0 的節點變成 -0.0
        var mirroredBeam = ExampleLibrary.posterBeam.model
        mirroredBeam.nodes = mirroredBeam.nodes.map { Node(id: $0.id, x: -$0.x, y: -$0.y) }

        var unloaded = ExampleLibrary.twoSpanBeam.model
        unloaded.loads = [NodalLoad(node: 2, fx: -0.0, fy: -0.0, m: -0.0)]

        var restrained = ExampleLibrary.fixedFixedBeam.model
        restrained.setSupport(.fixed, at: 2)

        for model in [mirrored, mirroredBeam, unloaded, restrained] {
            let result = try Analysis.solve(model)
            #expect(result.allValues.allSatisfy { $0.isFinite && !isNegativeZero($0) })
            let residual = result.equilibriumResidual(for: model)
            #expect(!isNegativeZero(residual.fx) && !isNegativeZero(residual.fy) && !isNegativeZero(residual.m))
        }
    }

    @Test("極小的結果整理成 0.0")
    func tinyValuesBecomeZero() throws {
        // 1e-9 kN 的力產生的位移遠小於 1e-12 m
        var model = ExampleLibrary.posterTruss.model
        model.loads = [NodalLoad(node: 3, fy: -1e-9)]
        let result = try Analysis.solve(model)
        #expect(result.warnings.isEmpty)
        #expect(result.displacements.allSatisfy { $0.ux == 0 && $0.uy == 0 })
        // 軸力約 1e-9 kN，仍然保留
        #expect(isClose(try #require(result.result(for: 2)).axial, 1.25e-9))
        #expect(result.maxAbsDisplacement == 0)
    }

    // MARK: 整體平衡

    @Test("每個內建範例都滿足整體平衡", arguments: ExampleLibrary.all)
    func equilibrium(example: Example) throws {
        let result = try Analysis.solve(example.model)
        let residual = result.equilibriumResidual(for: example.model)
        let tolerance = equilibriumTolerance(for: example.model)
        #expect(abs(residual.fx) <= tolerance)
        #expect(abs(residual.fy) <= tolerance)
        #expect(abs(residual.m) <= tolerance)
        #expect(residual.maxAbs == max(abs(residual.fx), abs(residual.fy), abs(residual.m)))
    }

    @Test("平衡檢查真的會用到模型的載重：換一組載重就不平衡")
    func residualDetectsImbalance() throws {
        let model = ExampleLibrary.posterTruss.model
        let result = try Analysis.solve(model)
        var heavier = model
        heavier.setLoad(fx: 2, fy: -25, at: 3)
        let residual = result.equilibriumResidual(for: heavier)
        #expect(isClose(residual.fx, 2))
        #expect(isClose(residual.fy, -15))
        // 節點 3 在原點，力矩和不變
        #expect(abs(residual.m) <= 1e-9)
    }

    @Test("節點不在原點附近、同時有力與彎矩時的整體平衡")
    func equilibriumAwayFromOrigin() throws {
        var beam = StructureModel(kind: .beam)
        for x in [100.0, 101.5, 104.0, 107.25] {
            beam.addBeamNode(x: x)
        }
        beam.setSupport(.pin, at: 1)
        beam.setSupport(.rollerX, at: 3)
        beam.setLoad(fy: -12, m: 7, at: 2)
        beam.setLoad(fy: 3, m: -20, at: 4)
        beam.setLoad(fy: -2, m: 5, at: 1)
        let beamResult = try Analysis.solve(beam)
        #expect(beamResult.equilibriumResidual(for: beam).maxAbs <= equilibriumTolerance(for: beam))

        var truss = ExampleLibrary.roofTruss.model
        truss.nodes = truss.nodes.map { Node(id: $0.id, x: $0.x - 250, y: $0.y + 80) }
        truss.setLoad(fx: 9, fy: -4, at: 7)
        truss.setLoad(fx: -3, fy: -6, at: 1)
        let trussResult = try Analysis.solve(truss)
        #expect(trussResult.equilibriumResidual(for: truss).maxAbs <= equilibriumTolerance(for: truss))
    }
}
