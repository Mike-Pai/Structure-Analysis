import Foundation
import StructureKit
import Testing

@testable import StructureAnalysis

/// `fixtures/auto_design.json` 裡這個測試用到的部分：PyTorch 原本的網路在八種格點上的輸出。
/// 檔案由 `tools/rl_export/make_reference.py` 產生。
private struct PolicyFixture: Decodable {
    /// 一個狀態和 PyTorch 在這個狀態算出的分數。
    struct Sample: Decodable {
        /// 每根候選桿件放了沒（`0`／`1`）。
        let used: String
        /// 整座橋的 4 個數。
        let glob: [Float]
        /// PyTorch 選的桿件。
        let best: Int
        /// PyTorch 算出的每根候選桿件的分數。
        let values: [Float]
    }

    struct Rollout: Decodable {
        let actions: [Int]
        let bits: String
        let members: Int
        let util: [Double?]
        let disp: [Double?]
    }

    struct Spec: Decodable {
        let name: String
        let greedy: Rollout
        let logits: [Sample]
    }

    let specs: [Spec]

    /// 模擬器看得到 Mac 的檔案，所以和 StructureKit 的測試一樣，從這個原始檔的位置往上找 repo 根目錄。
    static func load(from sourceFile: String = #filePath) throws -> PolicyFixture {
        var directory = URL(fileURLWithPath: sourceFile).standardizedFileURL.deletingLastPathComponent()
        while true {
            let candidate = directory.appendingPathComponent("fixtures/auto_design.json")
            if let data = try? Data(contentsOf: candidate) {
                return try JSONDecoder().decode(PolicyFixture.self, from: data)
            }
            let parent = directory.deletingLastPathComponent()
            guard parent.path != directory.path else { throw CocoaError(.fileNoSuchFile) }
            directory = parent
        }
    }
}

/// 轉成 Core ML 的網路裝進 App 之後，和 PyTorch 原本的輸出比對。
@Suite("自動蓋橋：Core ML 模型")
struct AutoDesignModelTests {
    /// 轉換時在 Mac 上量到的最大差距是 0.0002（分數的範圍約 −420～+350）。
    static let logitTolerance: Float = 2e-3

    @Test func 模型的分數和PyTorch相同() throws {
        let fixture = try PolicyFixture.load()
        let policy = try CoreMLBridgePolicy()
        #expect(fixture.specs.count == 8)
        var worst: Float = 0
        for spec in fixture.specs {
            let grid = try #require(BridgePreset.preset(id: spec.name)).grid
            #expect(spec.logits.count == 4)
            for sample in spec.logits {
                let observation = BridgeObservation(grid: grid, used: sample.used.map { $0 == "1" }, global: sample.glob)
                let scores = try policy.scores(for: observation)
                #expect(scores.count == sample.values.count)
                let difference = zip(scores, sample.values).map { abs($0 - $1) }.max() ?? .infinity
                worst = max(worst, difference)
                #expect(difference <= Self.logitTolerance, "\(spec.name)：分數最多差 \(difference)")
                #expect(BridgeDesigner.best(scores, legal: observation.legal) == sample.best, "\(spec.name)：選的桿件和 PyTorch 不同")
            }
        }
        print("Core ML 和 PyTorch 的分數最多差 \(worst)")
    }

    /// 整個流程：Core ML 的網路配上 App 自己的蓋橋環境和分析，蓋出來的橋要和 PyTorch 那邊的每一根都相同。
    @Test func 八種格點蓋出來的橋和PyTorch相同而且通過檢查() throws {
        let fixture = try PolicyFixture.load()
        let policy = try CoreMLBridgePolicy()
        for spec in fixture.specs {
            let preset = try #require(BridgePreset.preset(id: spec.name))
            let design = try BridgeDesigner.design(BridgeDesignRequest(preset: preset), policy: policy)
            #expect(design.placed == spec.greedy.actions, "\(spec.name)：放的順序和 PyTorch 不同")
            var used = [Bool](repeating: false, count: preset.grid.candidates.count)
            for index in design.placed { used[index] = true }
            #expect(used.map { $0 ? "1" : "0" }.joined() == spec.greedy.bits)
            #expect(design.check.passed, "\(spec.name)：\(design.check.status)")
            #expect(design.check.memberCount == spec.greedy.members)
            let evaluation = try #require(design.check.evaluation)
            let utilization = try #require(spec.greedy.util.last ?? nil)
            let deflection = try #require(spec.greedy.disp.last ?? nil)
            #expect(abs(evaluation.utilization - utilization) <= 1e-9 * utilization)
            #expect(abs(evaluation.deflectionUtilization - deflection) <= 1e-9 * deflection)
        }
    }

    /// 換一組尺寸和材料：比例相同，模型看到的狀態就相同，蓋出來的橋也要相同。
    @Test func 換單位不會改變蓋出來的橋() throws {
        let policy = try CoreMLBridgePolicy()
        let preset = try #require(BridgePreset.preset(id: "C"))
        let reference = try BridgeDesigner.design(BridgeDesignRequest(preset: preset), policy: policy)
        let other = try BridgeDesigner.design(
            BridgeDesignRequest(preset: preset, cellSize: 2.4, area: 18.6, elasticModulus: 70, allowableStress: 95), policy: policy)
        #expect(other.placed == reference.placed)
        #expect(other.check.passed)
    }

    @Test @MainActor func 在背景蓋橋並回報進度() async throws {
        let preset = try #require(BridgePreset.preset(id: "A"))
        let outcome = await AutoDesignRunner.run(BridgeDesignRequest(preset: preset)) { _ in }
        let design = try outcome.get()
        #expect(design.check.passed)
        #expect(AutoDesignText.modelName(design).contains("4 × 2"))
        #expect(!AutoDesignText.modelName(design).contains("未通過"))

        // 條件無效時回報失敗，不會當掉。
        let invalid = await AutoDesignRunner.run(BridgeDesignRequest(preset: preset, area: 0)) { _ in }
        #expect(throws: AutoDesignRunner.Failure.designFailed) { try invalid.get() }
    }

    @Test @MainActor func 沒通過檢查的橋會在名稱裡標出來() throws {
        let preset = try #require(BridgePreset.preset(id: "A"))
        let request = BridgeDesignRequest(preset: preset)
        let empty = BridgeEnvironment(request: request).model
        let design = BridgeDesign(request: request, model: empty, placed: [], check: BridgeDesigner.check(empty, request: request))
        #expect(!design.check.passed)
        #expect(AutoDesignText.modelName(design).contains("未通過檢查"))
        #expect(!AutoDesignText.reason(design.check.status).isEmpty)
        #expect(AutoDesignText.outline(request).nodes.count == preset.grid.nodeCount)
    }
}
