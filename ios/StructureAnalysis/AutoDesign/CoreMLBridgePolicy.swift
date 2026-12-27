import CoreML
import StructureKit

/// 用 Core ML 執行訓練好的網路（`TrussPolicy.mlpackage`），決定下一根桿件放哪裡。
///
/// 網路是由 PyTorch 轉過來的，轉換與比對的程式在 repo 的 `tools/rl_export`。
/// 輸入的形狀跟著格點變（節點數 N、候選桿件數 E）：
///
/// - `node`（N × 7）、`edge`（E × 7）、`glob`（1 × 4）：每一步都不同，由 ``BridgeObservation`` 提供。
/// - `rel`（E × 2）、`inc_s`、`inc_t`（E × N）：只和格點有關，同一種格點只建一次。
///   `inc_s[e][n]` 是 1 代表節點 n 是桿件 e 的第一端，`inc_t` 是第二端。
///
/// 輸出 `logit`（E）是每根候選桿件的分數。
nonisolated final class CoreMLBridgePolicy: BridgePolicy {
    enum Failure: Error {
        /// App 裡找不到編譯好的模型。
        case modelMissing
        /// 模型沒有回傳 `logit`，或長度不對。
        case unexpectedOutput
    }

    private let model: MLModel
    private var fixed: (grid: BridgeGrid, inputs: [String: MLFeatureValue])?

    /// 從 App 的資源載入模型。只用 CPU：網路很小，而且每一台裝置算出來的結果要一樣。
    init(bundle: Bundle = .main) throws {
        guard let url = bundle.url(forResource: "TrussPolicy", withExtension: "mlmodelc") else { throw Failure.modelMissing }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuOnly
        model = try MLModel(contentsOf: url, configuration: configuration)
    }

    func scores(for observation: BridgeObservation) throws -> [Float] {
        let grid = observation.grid
        let nodes = grid.nodeCount
        let members = grid.candidates.count
        var inputs = fixedInputs(for: grid)
        inputs["node"] = Self.value(observation.nodeInput, shape: [nodes, 7])
        inputs["edge"] = Self.value(observation.candidateInput, shape: [members, 7])
        inputs["glob"] = Self.value(observation.global, shape: [1, 4])

        let output = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: inputs))
        guard let logit = output.featureValue(for: "logit")?.multiArrayValue, logit.count == members else {
            throw Failure.unexpectedOutput
        }
        return MLShapedArray<Float>(logit).scalars
    }

    private func fixedInputs(for grid: BridgeGrid) -> [String: MLFeatureValue] {
        if let fixed, fixed.grid == grid { return fixed.inputs }
        let nodes = grid.nodeCount
        let members = grid.candidates.count
        var starts = [Float](repeating: 0, count: members * nodes)
        var ends = [Float](repeating: 0, count: members * nodes)
        for (index, candidate) in grid.candidates.enumerated() {
            starts[index * nodes + candidate.start] = 1
            ends[index * nodes + candidate.end] = 1
        }
        let inputs = [
            "rel": Self.value(grid.candidateOffsets, shape: [members, 2]),
            "inc_s": Self.value(starts, shape: [members, nodes]),
            "inc_t": Self.value(ends, shape: [members, nodes]),
        ]
        fixed = (grid, inputs)
        return inputs
    }

    private static func value(_ scalars: [Float], shape: [Int]) -> MLFeatureValue {
        MLFeatureValue(multiArray: MLMultiArray(MLShapedArray(scalars: scalars, shape: shape)))
    }
}
