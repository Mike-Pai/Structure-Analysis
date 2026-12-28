import Foundation
import Testing

@testable import StructureKit

// MARK: - 基準檔

/// `fixtures/auto_design.json`：RL 專案原本的程式（PyTorch）在八種格點上蓋橋的紀錄，
/// 由 `tools/rl_export/make_reference.py` 產生。
struct AutoDesignFixture: Decodable, Sendable {
    /// 一座橋從頭蓋到尾的紀錄。
    struct Rollout: Decodable, Sendable {
        /// 每一步放的候選桿件。
        let actions: [Int]
        /// 模型看到的整座橋的 4 個數：第 0 筆是空橋，之後每放一根一筆。
        let globs: [[Float]]
        /// 每一步之後的機構數。
        let mech: [Int]
        /// 每一步之後的利用率；那一步沒有求解時為 `nil`。
        let util: [Double?]
        /// 每一步之後的撓度比；那一步沒有求解時為 `nil`。
        let disp: [Double?]
        /// 結束時的狀態（`PASS`、`OVER-STRESSED`…）。
        let status: String
        /// 訓練題目裡的重量：斷面積 10 × 桿長總和（一格是 1）。
        let mass: Double
        /// 桿件數。
        let members: Int
        /// 每根候選桿件放了沒（`0`／`1`）。
        let bits: String
    }

    /// 一種格點。
    struct Spec: Decodable, Sendable, CustomTestStringConvertible {
        let name: String
        let nx: Int
        let ny: Int
        let load: Double
        let nodes: Int
        let candidates: Int
        let mechEmpty: Int
        let pairs: [[Int]]
        let partner: [Int]
        /// 每一步選模型分數最高的桿件蓋出來的橋。
        let greedy: Rollout
        /// 每一步隨機選合法的桿件蓋出來的橋。
        let random: [Rollout]

        var testDescription: String { "\(name)（\(nx)×\(ny)）" }
        var rollouts: [Rollout] { [greedy] + random }
    }

    let version: Int
    let specs: [Spec]

    static let relativePath = "fixtures/auto_design.json"

    /// 整個測試程序只讀一次；讀不到時測試直接失敗並說明原因。
    static let shared: AutoDesignFixture = {
        var directory = URL(fileURLWithPath: #filePath).standardizedFileURL.deletingLastPathComponent()
        while true {
            let candidate = directory.appendingPathComponent(relativePath)
            if let data = try? Data(contentsOf: candidate) {
                do {
                    return try JSONDecoder().decode(AutoDesignFixture.self, from: data)
                } catch {
                    fatalError("\(candidate.path) 的內容不對：\(error)")
                }
            }
            let parent = directory.deletingLastPathComponent()
            if parent.path == directory.path {
                fatalError("找不到 \(relativePath)（由 tools/rl_export/make_reference.py 產生）")
            }
            directory = parent
        }
    }()
}

extension BridgeStatus {
    /// 訓練環境的狀態名稱。
    init?(trainingName: String) {
        switch trainingName {
        case "PASS": self = .pass
        case "OVER-STRESSED": self = .overStressed
        case "OVER-DEFLECTED": self = .overDeflected
        case "UNSTABLE": self = .unstable
        case "NOT-CONNECTED": self = .notConnected
        default: return nil
        }
    }
}

/// 照紀錄一步一步放的模型：每一步只有紀錄裡的那一根分數最高。
private final class ReplayPolicy: BridgePolicy {
    private let actions: [Int]
    private var step = 0

    init(_ actions: [Int]) { self.actions = actions }

    func scores(for observation: BridgeObservation) throws -> [Float] {
        var scores = [Float](repeating: 0, count: observation.grid.candidates.count)
        scores[actions[step]] = 1
        step += 1
        return scores
    }
}

/// 訓練題目裡的重量：斷面積 10 × 桿長總和（一格是 1）。
private func trainingMass(_ environment: BridgeEnvironment) -> Double {
    environment.placed.reduce(0) { $0 + 10 * environment.grid.candidates[$1].length }
}

private func request(_ spec: AutoDesignFixture.Spec, cellSize: Double = 5, area: Double = 50, e: Double = 210, stress: Double = 140) throws
    -> BridgeDesignRequest
{
    BridgeDesignRequest(
        preset: try #require(BridgePreset.preset(id: spec.name)), cellSize: cellSize, area: area, elasticModulus: e, allowableStress: stress
    )
}

// MARK: - 測試

@Suite("自動蓋橋：格點、環境與檢查")
struct AutoDesignTests {
    static let specs = AutoDesignFixture.shared.specs

    @Test func 基準檔有模型學過或考過的八種格點() {
        #expect(AutoDesignFixture.shared.version == 1)
        #expect(Self.specs.map(\.name) == BridgePreset.all.map(\.id))
        #expect(BridgePreset.all.filter(\.isTrained).map(\.id) == ["A", "B", "C", "E", "F", "G"])
    }

    @Test(arguments: specs) func 格點和訓練時相同(spec: AutoDesignFixture.Spec) throws {
        let preset = try #require(BridgePreset.preset(id: spec.name))
        #expect(preset.columns == spec.nx && preset.rows == spec.ny)
        #expect(preset.modelLoad == spec.load)
        let grid = preset.grid
        #expect(grid.nodeCount == spec.nodes)
        #expect(grid.candidates.map { [$0.start, $0.end] } == spec.pairs)
        #expect(grid.partners.map { $0 ?? -1 } == spec.partner)
        #expect(grid.emptyMechanisms == spec.mechEmpty)
        #expect(grid.nodeFeatures.count == spec.nodes * 6)
        #expect(grid.candidateFeatures.count == spec.candidates * 5)
        #expect(grid.candidateOffsets.count == spec.candidates * 2)
    }

    /// 用三組不同的實際單位重播：比例相同，利用率、撓度比和機構數就要和訓練環境相同。
    @Test(arguments: specs) func 每一步的狀態和訓練環境相同(spec: AutoDesignFixture.Spec) throws {
        let requests = [
            try request(spec),
            try request(spec, cellSize: 1, area: 10, e: 200, stress: 5),
            try request(spec, cellSize: 3.7, area: 12.3, e: 70, stress: 95),
        ]
        for request in requests {
            for rollout in spec.rollouts {
                var environment = BridgeEnvironment(request: request)
                #expect(environment.observation.global == rollout.globs[0])
                for (step, action) in rollout.actions.enumerated() {
                    #expect(!environment.isFinished, "第 \(step) 步之前就結束了")
                    let didPlace = environment.place(action)
                    #expect(didPlace, "第 \(step) 步的桿件 \(action) 應該可以放")
                    #expect(environment.mechanisms == rollout.mech[step])
                    if let utilization = rollout.util[step], let deflection = rollout.disp[step] {
                        let evaluation = try #require(environment.evaluation, "第 \(step) 步應該求解得出來")
                        #expect(isClose(evaluation.utilization, utilization, relative: 1e-9))
                        #expect(isClose(evaluation.deflectionUtilization, deflection, relative: 1e-9))
                    } else {
                        #expect(environment.evaluation == nil)
                    }
                    let global = environment.observation.global
                    let expected = rollout.globs[step + 1]
                    #expect(zip(global, expected).allSatisfy { abs($0 - $1) <= 2e-6 }, "第 \(step) 步：\(global) ≠ \(expected)")
                }
                #expect(environment.isFinished)
                #expect(environment.status == BridgeStatus(trainingName: rollout.status))
                #expect(environment.used.map { $0 ? "1" : "0" }.joined() == rollout.bits)
                #expect(isClose(trainingMass(environment), rollout.mass, relative: 0, absolute: 1e-6))
                #expect(BridgeDesigner.check(environment.model, request: request).status == environment.status)
            }
        }
    }

    @Test(arguments: specs) func 蓋出來的橋是完整的模型而且通過檢查(spec: AutoDesignFixture.Spec) throws {
        let request = try request(spec)
        let design = try BridgeDesigner.design(request, policy: ReplayPolicy(spec.greedy.actions))
        #expect(design.placed == spec.greedy.actions)
        #expect(design.check.passed)

        // 過程的每一步都有紀錄，和把同樣的桿件一根一根放進環境的結果相同；橋一合格就停，所以只有最後一步合格。
        var environment = BridgeEnvironment(request: request)
        for step in design.steps {
            environment.place(step.member)
            #expect(step.mechanisms == environment.mechanisms && step.evaluation == environment.evaluation)
        }
        #expect(design.steps.first?.status == .unstable)
        #expect(design.steps.last?.status == .pass)
        #expect(design.steps.dropLast().allSatisfy { $0.status != .pass })
        #expect(design.check.memberCount == spec.greedy.members)

        let model = design.model
        #expect(ModelValidator.validate(model).isEmpty)
        #expect(model.kind == .truss)
        #expect(model.supports.map(\.type) == [.pin, .rollerX])
        #expect(model.loads.count == spec.nx - 2)
        #expect(model.loads.allSatisfy { $0.fx == 0 && $0.fy == -request.nodalLoad })
        #expect(model.members.allSatisfy { $0.area == request.area && $0.elasticModulus == request.elasticModulus })
        let bounds = try #require(model.bounds)
        #expect(bounds.minX == 0 && bounds.minY == 0 && isClose(bounds.maxX, request.span) && bounds.maxY <= request.height + 1e-9)

        let result = try Analysis.solve(model)
        #expect(result.equilibriumResidual(for: model).maxAbs <= equilibriumTolerance(for: model))
        let evaluation = try #require(design.check.evaluation)
        #expect(isClose(evaluation.maxStress, result.members.map { abs($0.stress) }.max() ?? 0))
        #expect(isClose(evaluation.utilization, try #require(spec.greedy.util.last ?? nil), relative: 1e-9))
        #expect(isClose(design.check.totalLength, spec.greedy.mass / 10 * request.cellSize, relative: 0, absolute: 1e-6))
        #expect(isClose(design.check.steelMass, 7.85 * request.area * 1e-4 * design.check.totalLength))
    }

    @Test func 條件換算成實際單位() throws {
        let presetA = try #require(BridgePreset.preset(id: "A"))
        let request = BridgeDesignRequest(preset: presetA)
        #expect(request.span == 20 && request.height == 10)
        // 預設是 5 m 一格、A = 50 cm²、E = 210 GPa、容許應力 140 MPa：容許應變剛好是 1/1500，撓度限制就是跨徑的 1/800。
        #expect(isClose(request.memberCapacity, 700))
        #expect(isClose(request.nodalLoad, 462))
        #expect(isClose(request.totalLoad, 1386))
        #expect(isClose(request.deflectionRatio, 800))
        #expect(isClose(request.deflectionLimit, 0.025))

        // 換一種材料（鋁）：容許應變變大，撓度限制跟著放寬。
        let aluminium = BridgeDesignRequest(preset: presetA, cellSize: 4, area: 20, elasticModulus: 70, allowableStress: 95)
        #expect(isClose(aluminium.memberCapacity, 190))
        #expect(isClose(aluminium.deflectionLimit, 16 * 1.875 * 95 / 70_000))
        #expect(isClose(aluminium.deflectionRatio, 70_000 / (1.875 * 95)))

        #expect(request.isValid)
        for invalid in [0.0, -1, .infinity, .nan] {
            #expect(!BridgeDesignRequest(preset: presetA, cellSize: invalid).isValid)
            #expect(!BridgeDesignRequest(preset: presetA, area: invalid).isValid)
            #expect(!BridgeDesignRequest(preset: presetA, elasticModulus: invalid).isValid)
            #expect(!BridgeDesignRequest(preset: presetA, allowableStress: invalid).isValid)
        }
    }

    @Test func 不合格的橋會被檢查出來() throws {
        let spec = try #require(Self.specs.first { $0.name == "A" })
        let request = try request(spec)
        let design = try BridgeDesigner.design(request, policy: ReplayPolicy(spec.greedy.actions))
        #expect(design.check.status == .pass)

        // 把載重加倍：同一座橋，應力超過容許值。
        var overloaded = design.model
        for index in overloaded.loads.indices { overloaded.loads[index].fy *= 2 }
        let stressed = BridgeDesigner.check(overloaded, request: request)
        #expect(stressed.status == .overStressed && !stressed.passed)
        #expect(isClose(try #require(stressed.evaluation).utilization, 2 * (try #require(design.check.evaluation)).utilization))

        // 把剛度降到很低：應力不變，撓度超過限制。
        var soft = design.model
        for index in soft.members.indices { soft.members[index].elasticModulus = 20 }
        #expect(BridgeDesigner.check(soft, request: request).status == .overDeflected)

        // 只蓋到穩定之前的那一步：橋面節點都接上了，但還是機構。
        let firstStable = try #require(spec.greedy.mech.firstIndex(of: 0))
        var unfinished = BridgeEnvironment(request: request)
        for action in spec.greedy.actions[..<firstStable] { unfinished.place(action) }
        #expect(unfinished.mechanisms > 0 && unfinished.status == .building)
        let broken = BridgeDesigner.check(unfinished.model, request: request)
        #expect(broken.status == .unstable && broken.evaluation == nil)

        // 把接在一個載重點上的桿件都拿掉：這個節點沒有接上。
        var loose = design.model
        let loaded = try #require(loose.loads.first).node
        for member in loose.members(connectedTo: loaded) { _ = loose.removeMember(member.id) }
        #expect(BridgeDesigner.check(loose, request: request).status == .notConnected)
    }

    @Test func 沒有桿件可以放時以不合格結束() throws {
        // 不看橋的狀態、照編號一根一根放：在 6 × 3 格會放到沒有桿件可以放，應力還是超過。
        // App 的介面測試用同一個做法來檢查「沒有通過檢查」的畫面。
        struct IndexOrder: BridgePolicy {
            func scores(for observation: BridgeObservation) throws -> [Float] {
                observation.grid.candidates.indices.map { -Float($0) }
            }
        }
        let preset = try #require(BridgePreset.preset(id: "C"))
        let design = try BridgeDesigner.design(BridgeDesignRequest(preset: preset), policy: IndexOrder())
        #expect(design.check.status == .overStressed && !design.check.passed)
        #expect(isClose(try #require(design.check.evaluation).utilization, 1.1))
        // 81 根候選桿件裡有 18 對交叉的對角線，所以最多放 63 根。
        #expect(design.placed.count == 63 && design.model.members.count == 63)
        #expect(design.steps.count == 63 && design.steps.last?.status == .overStressed)
        #expect(design.steps.allSatisfy { $0.status != .pass })

        var environment = BridgeEnvironment(request: design.request)
        for index in design.placed { environment.place(index) }
        #expect(environment.isFinished && !environment.legal.contains(true))
        #expect(environment.status == .overStressed)
    }

    @Test func 模型出錯時回報原因() throws {
        struct Failing: BridgePolicy {
            struct Broken: Error {}
            func scores(for observation: BridgeObservation) throws -> [Float] { throw Broken() }
        }
        struct WrongCount: BridgePolicy {
            func scores(for observation: BridgeObservation) throws -> [Float] { [1, 2, 3] }
        }
        struct NotFinite: BridgePolicy {
            func scores(for observation: BridgeObservation) throws -> [Float] {
                [Float](repeating: .nan, count: observation.grid.candidates.count)
            }
        }
        let preset = try #require(BridgePreset.preset(id: "A"))
        let request = BridgeDesignRequest(preset: preset)
        #expect(throws: BridgeDesignError.invalidRequest) {
            try BridgeDesigner.design(BridgeDesignRequest(preset: preset, area: 0), policy: WrongCount())
        }
        #expect(throws: BridgeDesignError.invalidScores) { try BridgeDesigner.design(request, policy: WrongCount()) }
        #expect(throws: BridgeDesignError.invalidScores) { try BridgeDesigner.design(request, policy: NotFinite()) }
        do {
            _ = try BridgeDesigner.design(request, policy: Failing())
            Issue.record("應該丟出錯誤")
        } catch {
            guard case .policyFailed = error else {
                Issue.record("錯誤種類不對：\(error)")
                return
            }
        }
    }

    @Test func 只在合法的桿件裡選分數最高的() {
        #expect(BridgeDesigner.best([1, 5, 3], legal: [true, true, true]) == 1)
        #expect(BridgeDesigner.best([1, 5, 3], legal: [true, false, true]) == 2)
        #expect(BridgeDesigner.best([2, 2, 2], legal: [false, true, true]) == 1)
        #expect(BridgeDesigner.best([-3, -1], legal: [true, true]) == 1)
        #expect(BridgeDesigner.best([1, 2], legal: [false, false]) == nil)
    }

    @Test func 不能放的桿件不會改變橋() throws {
        let preset = try #require(BridgePreset.preset(id: "A"))
        var environment = BridgeEnvironment(request: BridgeDesignRequest(preset: preset))
        let diagonal = try #require(preset.grid.candidates.firstIndex { $0.direction == .diagonalUp })
        let partner = try #require(preset.grid.partners[diagonal])
        let first = environment.place(diagonal)
        #expect(first)
        #expect(environment.blocked[partner] && !environment.legal[partner] && !environment.legal[diagonal])
        let before = environment.placed
        let refused = [diagonal, partner, -1, preset.grid.candidates.count].map { environment.place($0) }
        #expect(refused == [false, false, false, false])
        #expect(environment.placed == before)
        #expect(environment.status == .building)
    }

    @Test func 逐列累加的秩() {
        var rank = RankTracker()
        let rows: [[Double]] = [[1, 0, 0], [1, 1, 0], [3, -2, 0], [0, 0, 0], [0, 0, 1e-3], [5, 6, 7]]
        let added = rows.map { rank.add($0) }
        #expect(added == [true, true, false, false, true, false])
        #expect(rank.count == 3)
    }

    @Test func 判斷合格時留一點容許誤差() {
        let onLimit = BridgeEvaluation(maxStress: 1, criticalMember: 1, utilization: 1 + 4e-14, deflection: 0, deflectionUtilization: 1)
        #expect(onLimit.passes)
        let over = BridgeEvaluation(maxStress: 1, criticalMember: 1, utilization: 1.000001, deflection: 0, deflectionUtilization: 0.5)
        #expect(!over.passes)
        let sagging = BridgeEvaluation(maxStress: 1, criticalMember: 1, utilization: 0.5, deflection: 0, deflectionUtilization: 1.01)
        #expect(!sagging.passes)
    }
}
