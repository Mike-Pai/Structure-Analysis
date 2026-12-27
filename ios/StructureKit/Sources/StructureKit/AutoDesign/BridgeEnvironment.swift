/// 一座橋用 App 自己的分析算出來的結果，和條件比過之後的數字。
public struct BridgeEvaluation: Sendable, Hashable {
    /// 絕對值最大的桿件應力（MPa）。
    public let maxStress: Double
    /// 應力最大的那支桿件的 id。
    public let criticalMember: Int?
    /// 應力的利用率：最大應力 ÷ 容許應力。
    public let utilization: Double
    /// 橋面節點最大的垂直位移（m）。
    public let deflection: Double
    /// 撓度比：最大撓度 ÷ 撓度限制。
    public let deflectionUtilization: Double

    /// 應力和撓度是不是都在限制以內（含 ``BridgeModelScale/passTolerance``）。
    public var passes: Bool {
        utilization <= 1 + BridgeModelScale.passTolerance && deflectionUtilization <= 1 + BridgeModelScale.passTolerance
    }
}

/// 一座橋目前的狀態。
public enum BridgeStatus: String, Sendable, Hashable {
    /// 還在蓋。
    case building
    /// 合格：穩定，應力和撓度都在限制以內。
    case pass
    /// 有桿件的應力超過容許值。
    case overStressed
    /// 應力合格，但橋面的撓度超過限制。
    case overDeflected
    /// 不穩定（是機構），算不出內力。
    case unstable
    /// 有橋面節點（載重點或支承）沒有接到桿件。
    case notConnected
}

/// 模型每一步看到的狀態。
public struct BridgeObservation: Sendable {
    /// 格點。
    public let grid: BridgeGrid
    /// 每根候選桿件放了沒。
    public let used: [Bool]
    /// 每根候選桿件是不是被已經放的對角線擋住。
    public let blocked: [Bool]
    /// 每個節點有沒有接到桿件。
    public let touched: [Bool]
    /// 整座橋的 4 個數：機構數 ÷ 空橋的機構數、利用率 − 1、撓度比 − 1、已放的比例。
    /// 中間兩個截在 −1～1；橋還不穩定、算不出來時是 1。
    public let global: [Float]

    /// 由「哪些候選桿件放了」建立狀態；被擋住的桿件和接到桿件的節點由它推出來。
    ///
    /// - Parameters:
    ///   - grid: 格點。
    ///   - used: 每根候選桿件放了沒，長度要等於 `grid.candidates.count`。
    ///   - global: 整座橋的 4 個數，見 ``global``。
    public init(grid: BridgeGrid, used: [Bool], global: [Float]) {
        precondition(used.count == grid.candidates.count && global.count == 4, "used 或 global 的長度不對")
        self.grid = grid
        self.used = used
        self.global = global
        blocked = grid.partners.map { partner in partner.map { used[$0] } ?? false }
        var touched = [Bool](repeating: false, count: grid.nodeCount)
        for (index, candidate) in grid.candidates.enumerated() where used[index] {
            touched[candidate.start] = true
            touched[candidate.end] = true
        }
        self.touched = touched
    }

    /// 每根候選桿件現在可不可以放。
    public var legal: [Bool] { zip(used, blocked).map { !$0 && !$1 } }

    /// 節點的輸入（列優先，每個節點 7 個數）：6 個固定特徵，加上有沒有接到桿件。
    public var nodeInput: [Float] {
        let fixed = grid.nodeFeatures
        var input: [Float] = []
        input.reserveCapacity(grid.nodeCount * 7)
        for node in 0..<grid.nodeCount {
            input.append(contentsOf: fixed[(node * 6)..<(node * 6 + 6)])
            input.append(touched[node] ? 1 : 0)
        }
        return input
    }

    /// 候選桿件的輸入（列優先，每根 7 個數）：5 個固定特徵，加上放了沒、被擋住。
    public var candidateInput: [Float] {
        let fixed = grid.candidateFeatures
        var input: [Float] = []
        input.reserveCapacity(grid.candidates.count * 7)
        for index in grid.candidates.indices {
            input.append(contentsOf: fixed[(index * 5)..<(index * 5 + 5)])
            input.append(used[index] ? 1 : 0)
            input.append(blocked[index] ? 1 : 0)
        }
        return input
    }
}

/// 蓋橋的環境：一次放一根桿件，橋第一次合格就結束。
///
/// 規則和訓練模型時的環境（RL 專案 `scale_study/specs.py` 的 `BuildEnv`）相同，
/// 只是全部用實際單位，內力和位移由 ``Analysis`` 計算：
///
/// - 已經放的、會和已放的對角線交叉的桿件不能放。
/// - 每放一根就算機構數；機構數是 0（穩定，而且橋面節點都接上了）才求解。
/// - 求解後應力和撓度都合格，就結束；沒有桿件可以放了也結束。
public struct BridgeEnvironment: Sendable {
    /// 蓋橋的條件。
    public let request: BridgeDesignRequest
    /// 格點。
    public let grid: BridgeGrid
    /// 每根候選桿件放了沒。
    public private(set) var used: [Bool]
    /// 放的順序（候選桿件的編號）。
    public private(set) var placed: [Int] = []
    /// 目前的機構數：還能不受力自由運動的獨立方式有幾種。
    public private(set) var mechanisms: Int
    /// 最近一次求解的結果；橋還不穩定時為 `nil`。
    public private(set) var evaluation: BridgeEvaluation?

    private var touched: [Bool]
    private var rank = RankTracker()

    /// 從空的格點開始。
    public init(request: BridgeDesignRequest) {
        self.request = request
        grid = request.preset.grid
        used = [Bool](repeating: false, count: grid.candidates.count)
        touched = [Bool](repeating: false, count: grid.nodeCount)
        mechanisms = grid.emptyMechanisms
    }

    /// 每根候選桿件是不是被已經放的對角線擋住。
    public var blocked: [Bool] {
        grid.partners.map { partner in partner.map { used[$0] } ?? false }
    }

    /// 每根候選桿件現在可不可以放。
    public var legal: [Bool] {
        zip(used, blocked).map { !$0 && !$1 }
    }

    /// 這座橋現在是不是合格。
    public var isPassing: Bool { evaluation?.passes ?? false }

    /// 是不是結束了：合格，或沒有桿件可以放。
    public var isFinished: Bool { isPassing || !legal.contains(true) }

    /// 目前的狀態。還沒結束時是 `building`。
    public var status: BridgeStatus {
        if isPassing { return .pass }
        guard isFinished else { return .building }
        return failure
    }

    /// 不合格的原因（不管結束了沒）。
    var failure: BridgeStatus {
        if let evaluation {
            return evaluation.utilization > 1 + BridgeModelScale.passTolerance ? .overStressed : .overDeflected
        }
        return grid.deckNodes.allSatisfy { touched[$0] } ? .unstable : .notConnected
    }

    /// 模型看到的狀態。
    public var observation: BridgeObservation {
        let clipped: (Double?) -> Float = { value in
            guard let value else { return 1 }
            return Float(min(max(value - 1, -1), 1))
        }
        return BridgeObservation(
            grid: grid,
            used: used,
            global: [
                Float(Double(mechanisms) / Double(grid.emptyMechanisms)),
                clipped(evaluation?.utilization),
                clipped(evaluation?.deflectionUtilization),
                Float(Double(placed.count) / Double(grid.candidates.count)),
            ]
        )
    }

    /// 放一根候選桿件。不能放（已經放了、被擋住或編號不存在）時回傳 `false`，橋不變。
    @discardableResult
    public mutating func place(_ index: Int) -> Bool {
        guard grid.candidates.indices.contains(index), legal[index] else { return false }
        let candidate = grid.candidates[index]
        used[index] = true
        placed.append(index)
        touched[candidate.start] = true
        touched[candidate.end] = true
        rank.add(compatibilityRow(candidate))

        // 機構數 = 結構裡可動的自由度數 − 相容矩陣的秩。橋面節點不管有沒有接到桿件都算在結構裡。
        var freedoms = 0
        for node in 0..<grid.nodeCount where touched[node] || grid.deckNodes.contains(node) {
            if !grid.isRestrained(node: node, vertical: false) { freedoms += 1 }
            if !grid.isRestrained(node: node, vertical: true) { freedoms += 1 }
        }
        mechanisms = freedoms - rank.count
        evaluation = mechanisms == 0 ? Self.evaluate(model, request: request) : nil
        return true
    }

    /// 目前這座橋的模型（實際單位）。
    ///
    /// 節點只放橋面節點和有接到桿件的節點，依格點的編號順序；桿件依候選桿件的順序。
    /// 橋面節點即使還沒接到桿件也會放進去，支承和載重才不會不見。
    public var model: StructureModel {
        var idByNode: [Int: Int] = [:]
        var nodes: [Node] = []
        for node in 0..<grid.nodeCount where touched[node] || grid.deckNodes.contains(node) {
            let id = nodes.count + 1
            idByNode[node] = id
            nodes.append(
                Node(id: id, x: Double(grid.column(of: node)) * request.cellSize, y: Double(grid.row(of: node)) * request.cellSize))
        }
        var members: [Member] = []
        for (index, candidate) in grid.candidates.enumerated() where used[index] {
            guard let start = idByNode[candidate.start], let end = idByNode[candidate.end] else { continue }
            members.append(
                Member(id: members.count + 1, start: start, end: end, elasticModulus: request.elasticModulus, area: request.area)
            )
        }
        var supports: [Support] = []
        if let pin = idByNode[grid.pinNode] { supports.append(Support(node: pin, type: .pin)) }
        if let roller = idByNode[grid.rollerNode] { supports.append(Support(node: roller, type: .rollerX)) }
        let loads = grid.loadedNodes.compactMap { node in idByNode[node].map { NodalLoad(node: $0, fy: -request.nodalLoad) } }
        return StructureModel(kind: .truss, nodes: nodes, members: members, supports: supports, loads: loads)
    }

    /// 用 App 自己的分析求解一座橋，和條件比較；求不出來（不穩定或模型有錯）時回傳 `nil`。
    ///
    /// 橋面節點是 `model` 裡 y 座標為 0 的節點。
    public static func evaluate(_ model: StructureModel, request: BridgeDesignRequest) -> BridgeEvaluation? {
        guard let result = try? Analysis.solve(model) else { return nil }
        var maxStress = 0.0
        var criticalMember: Int?
        for member in result.members where abs(member.stress) > maxStress {
            maxStress = abs(member.stress)
            criticalMember = member.member
        }
        var deflection = 0.0
        for node in model.nodes where abs(node.y) < ModelDefaults.coincidenceTolerance {
            if let displacement = result.displacement(of: node.id) { deflection = max(deflection, abs(displacement.uy)) }
        }
        return BridgeEvaluation(
            maxStress: maxStress,
            criticalMember: criticalMember,
            utilization: maxStress / request.allowableStress,
            deflection: deflection,
            deflectionUtilization: deflection / request.deflectionLimit
        )
    }

    /// 相容矩陣裡這根桿件的那一列：它乘上所有節點的位移就是桿件的伸長量。被支承拘束的自由度填 0。
    private func compatibilityRow(_ candidate: BridgeGrid.Candidate) -> [Double] {
        var row = [Double](repeating: 0, count: grid.nodeCount * 2)
        let cosine = candidate.offset.x / candidate.length
        let sine = candidate.offset.y / candidate.length
        for (node, sign) in [(candidate.start, -1.0), (candidate.end, 1.0)] {
            if !grid.isRestrained(node: node, vertical: false) { row[node * 2] = sign * cosine }
            if !grid.isRestrained(node: node, vertical: true) { row[node * 2 + 1] = sign * sine }
        }
        return row
    }
}

/// 一列一列加進來的矩陣的秩。
///
/// 每一列先用已經留下來的列消去，剩下的最大元素夠大就留下來當新的主元列。
/// 桿件只會增加不會減少，所以不用每一步重算整個矩陣。
struct RankTracker: Sendable {
    /// 消去後剩下的最大元素不超過這個值，就當成和前面的列線性相依。
    static let tolerance = 1e-9

    private var rows: [[Double]] = []
    private var pivots: [Int] = []

    /// 目前的秩。
    var count: Int { rows.count }

    /// 加一列；它讓秩增加時回傳 `true`。
    @discardableResult
    mutating func add(_ row: [Double]) -> Bool {
        var reduced = row
        for (basis, pivot) in zip(rows, pivots) where reduced[pivot] != 0 {
            let factor = reduced[pivot] / basis[pivot]
            for column in reduced.indices where basis[column] != 0 {
                reduced[column] -= factor * basis[column]
            }
            reduced[pivot] = 0
        }
        var pivot = 0
        var largest = 0.0
        for (column, value) in reduced.enumerated() where abs(value) > largest {
            largest = abs(value)
            pivot = column
        }
        guard largest > Self.tolerance else { return false }
        rows.append(reduced)
        pivots.append(pivot)
        return true
    }
}
