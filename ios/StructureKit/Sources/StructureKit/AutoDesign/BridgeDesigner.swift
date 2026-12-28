/// 決定下一根桿件放哪裡的模型。
///
/// App 用 Core ML 載入訓練好的網路來實作；測試可以換成別的實作。
public protocol BridgePolicy {
    /// 每一根候選桿件的分數（policy 的 logit），越大代表越想放。
    ///
    /// 陣列的長度要等於 `observation.grid.candidates.count`。不能放的桿件也要有分數，會被忽略。
    func scores(for observation: BridgeObservation) throws -> [Float]
}

/// 自動蓋橋失敗的原因。
public enum BridgeDesignError: Error, Sendable, Hashable {
    /// 條件裡有不是正數的值。
    case invalidRequest
    /// 模型算不出分數。
    case policyFailed(String)
    /// 模型回傳的分數數量不對，或不是有限數。
    case invalidScores
}

/// 用 App 自己的分析檢查一座橋的結果。
public struct BridgeCheck: Sendable, Hashable {
    /// 檢查的結論：`pass` 以外都是不合格。不會是 `building`。
    public let status: BridgeStatus
    /// 應力與撓度；橋不穩定或沒接好、算不出來時為 `nil`。
    public let evaluation: BridgeEvaluation?
    /// 桿件數。
    public let memberCount: Int
    /// 桿件的總長（m）。
    public let totalLength: Double
    /// 桿件的重量（t）：鋼的密度 × 斷面積 × 總長，不含接頭。
    public let steelMass: Double

    /// 是不是合格。
    public var passed: Bool { status == .pass }
}

/// 蓋橋過程的一步：放了哪一根，放完之後橋變成什麼狀態。
public struct BridgeStep: Sendable, Hashable {
    /// 這一步放的候選桿件的編號。
    public let member: Int
    /// 放完之後的機構數；0 代表穩定。
    public let mechanisms: Int
    /// 放完之後的應力與撓度；橋還不穩定、算不出來時為 `nil`。
    public let evaluation: BridgeEvaluation?

    /// 建立一步的紀錄。
    public init(member: Int, mechanisms: Int, evaluation: BridgeEvaluation?) {
        self.member = member
        self.mechanisms = mechanisms
        self.evaluation = evaluation
    }

    /// 放完這一步之後橋的狀態：`pass`、`overStressed`、`overDeflected`，或還算不出內力的 `unstable`。
    public var status: BridgeStatus {
        guard let evaluation else { return .unstable }
        if evaluation.passes { return .pass }
        return evaluation.utilization > 1 + BridgeModelScale.passTolerance ? .overStressed : .overDeflected
    }
}

/// 自動蓋橋的結果。
public struct BridgeDesign: Sendable, Hashable {
    /// 蓋橋的條件。
    public let request: BridgeDesignRequest
    /// 蓋出來的橋（實際單位），可以直接交給編輯器。
    public let model: StructureModel
    /// 蓋的過程：依放的順序，每放一根記一步。
    public let steps: [BridgeStep]
    /// 用 App 自己的分析再檢查一次的結果。
    public let check: BridgeCheck

    /// 放的順序（候選桿件的編號）。
    public var placed: [Int] { steps.map(\.member) }

    /// 建立結果。`check` 應該是 ``BridgeDesigner/check(_:request:)`` 對 `model` 算出來的。
    public init(request: BridgeDesignRequest, model: StructureModel, steps: [BridgeStep], check: BridgeCheck) {
        self.request = request
        self.model = model
        self.steps = steps
        self.check = check
    }
}

/// 讓模型一根一根把橋蓋出來。
public enum BridgeDesigner {
    /// 從空的格點開始，每一步放模型分數最高的合法桿件，直到橋合格或沒有桿件可以放。
    ///
    /// 蓋完之後不採信過程中的判斷，另外用 ``check(_:request:)`` 把成品重新分析一次。
    ///
    /// - Parameters:
    ///   - request: 條件（實際單位）。
    ///   - policy: 決定下一根放哪裡的模型。
    /// - Throws: ``BridgeDesignError``。
    public static func design(_ request: BridgeDesignRequest, policy: some BridgePolicy) throws(BridgeDesignError) -> BridgeDesign {
        guard request.isValid else { throw .invalidRequest }
        var environment = BridgeEnvironment(request: request)
        var steps: [BridgeStep] = []
        while !environment.isFinished {
            let observation = environment.observation
            let scores: [Float]
            do {
                scores = try policy.scores(for: observation)
            } catch {
                throw .policyFailed(String(describing: error))
            }
            guard scores.count == environment.grid.candidates.count, scores.allSatisfy(\.isFinite) else { throw .invalidScores }
            guard let choice = best(scores, legal: observation.legal) else { break }
            environment.place(choice)
            steps.append(BridgeStep(member: choice, mechanisms: environment.mechanisms, evaluation: environment.evaluation))
        }
        let model = environment.model
        return BridgeDesign(request: request, model: model, steps: steps, check: check(model, request: request))
    }

    /// 合法的桿件裡分數最高的那一根；同分取編號小的。沒有合法的桿件時回傳 `nil`。
    public static func best(_ scores: [Float], legal: [Bool]) -> Int? {
        var choice: Int?
        for index in scores.indices where legal[index] {
            if let current = choice, scores[index] <= scores[current] { continue }
            choice = index
        }
        return choice
    }

    /// 用 App 自己的分析檢查一座橋：橋面節點都接上了、結構穩定、應力不超過容許值、撓度不超過限制。
    ///
    /// 只看 `model` 本身，不管它是怎麼來的；模型蓋的橋和手動改過的橋都可以檢查。
    /// `model` 的橋面節點是 y 座標為 0 的節點。
    public static func check(_ model: StructureModel, request: BridgeDesignRequest) -> BridgeCheck {
        var totalLength = 0.0
        for member in model.members { totalLength += model.length(of: member) ?? 0 }
        let steelMass = BridgeModelScale.steelDensity * request.area * 1e-4 * totalLength

        let deck = model.nodes.filter { abs($0.y) < ModelDefaults.coincidenceTolerance }
        let isConnected = deck.count == request.preset.columns && deck.allSatisfy { model.isConnected($0.id) }
        let evaluation = isConnected ? BridgeEnvironment.evaluate(model, request: request) : nil
        let status: BridgeStatus
        if !isConnected {
            status = .notConnected
        } else if let evaluation {
            if evaluation.passes {
                status = .pass
            } else {
                status = evaluation.utilization > 1 + BridgeModelScale.passTolerance ? .overStressed : .overDeflected
            }
        } else {
            status = .unstable
        }
        return BridgeCheck(
            status: status,
            evaluation: evaluation,
            memberCount: model.members.count,
            totalLength: totalLength,
            steelMass: steelMass
        )
    }
}
