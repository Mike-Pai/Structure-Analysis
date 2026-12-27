/// 自動蓋橋用的格點：`columns × rows` 個節點，每一格是正方形。
///
/// 定義和訓練模型的環境（RL 專案的 `truss_env.py`、`gnn_study/graphs.py`）完全相同，
/// 模型才看得懂：
///
/// - 節點由左下角開始、一列一列往上編號（第 `row` 列第 `column` 欄是 `row × columns + column`）。
/// - 最下面一列是橋面：左端是鉸支承、右端是滾支承，中間的節點都有向下的載重。
/// - 候選桿件是相鄰節點之間的連線：橫的、直的，以及每一格的兩條對角線。
///   同一格的兩條對角線會交叉，只能放其中一條。
public struct BridgeGrid: Sendable, Hashable {
    /// 候選桿件的方向。
    public enum Direction: Sendable, Hashable {
        /// 水平。
        case horizontal
        /// 垂直。
        case vertical
        /// 往右上的斜桿。
        case diagonalUp
        /// 往左上的斜桿（由右下到左上）。
        case diagonalDown
    }

    /// 一根候選桿件：兩端的節點編號（`start < end`）與方向。
    public struct Candidate: Sendable, Hashable {
        /// 編號較小的那一端。
        public let start: Int
        /// 編號較大的那一端。
        public let end: Int
        /// 方向。
        public let direction: Direction

        /// 從 `start` 指向 `end` 的向量，以一格的邊長為單位。
        public var offset: (x: Double, y: Double) {
            switch direction {
            case .horizontal: (1, 0)
            case .vertical: (0, 1)
            case .diagonalUp: (1, 1)
            case .diagonalDown: (-1, 1)
            }
        }

        /// 長度，以一格的邊長為單位（1 或 √2）。
        public var length: Double {
            switch direction {
            case .horizontal, .vertical: 1
            case .diagonalUp, .diagonalDown: 2.0.squareRoot()
            }
        }
    }

    /// 節點的欄數（跨度是 `columns − 1` 格）。
    public let columns: Int
    /// 節點的列數（高度是 `rows − 1` 格）。
    public let rows: Int
    /// 所有候選桿件，順序就是模型輸出的順序。
    public let candidates: [Candidate]
    /// 和每一根候選桿件交叉的另一根（同一格的另一條對角線）；沒有時為 `nil`。
    public let partners: [Int?]

    /// 建立格點；至少要 3 欄、2 列。
    public init(columns: Int, rows: Int) {
        precondition(columns >= 3 && rows >= 2, "格點至少要 3 欄、2 列")
        self.columns = columns
        self.rows = rows

        // 順序和 Python 的 combinations(range(n), 2) 篩出相鄰節點的結果相同：
        // 對每個節點，依序是右邊、左上、正上、右上。
        var candidates: [Candidate] = []
        for node in 0..<(columns * rows) {
            let column = node % columns
            let hasRight = column + 1 < columns
            let hasAbove = node / columns + 1 < rows
            if hasRight { candidates.append(Candidate(start: node, end: node + 1, direction: .horizontal)) }
            if hasAbove {
                if column > 0 { candidates.append(Candidate(start: node, end: node + columns - 1, direction: .diagonalDown)) }
                candidates.append(Candidate(start: node, end: node + columns, direction: .vertical))
                if hasRight { candidates.append(Candidate(start: node, end: node + columns + 1, direction: .diagonalUp)) }
            }
        }
        self.candidates = candidates

        var indexByStart: [Int: [Direction: Int]] = [:]
        for (index, candidate) in candidates.enumerated() {
            indexByStart[candidate.start, default: [:]][candidate.direction] = index
        }
        // 左下角在 node 的那一格：node → 右上，和 node + 1 → 左上 互相交叉。
        partners = candidates.map { candidate in
            switch candidate.direction {
            case .diagonalUp: indexByStart[candidate.start + 1]?[.diagonalDown]
            case .diagonalDown: indexByStart[candidate.start - 1]?[.diagonalUp]
            case .horizontal, .vertical: nil
            }
        }
    }

    /// 節點總數。
    public var nodeCount: Int { columns * rows }

    /// 節點在第幾欄（0 起算，由左到右）。
    public func column(of node: Int) -> Int { node % columns }

    /// 節點在第幾列（0 起算，由下到上）。
    public func row(of node: Int) -> Int { node / columns }

    /// 鉸支承所在的節點（左下角）。
    public var pinNode: Int { 0 }

    /// 滾支承所在的節點（右下角）。
    public var rollerNode: Int { columns - 1 }

    /// 橋面（最下面一列）的節點。這些節點一定要接到桿件。
    public var deckNodes: Range<Int> { 0..<columns }

    /// 有載重的節點：橋面上除了兩個支承以外的節點。
    public var loadedNodes: Range<Int> { 1..<(columns - 1) }

    /// 空的格點有幾個機構：橋面節點還沒被拘束的自由度數。
    public var emptyMechanisms: Int { 2 * columns - 3 }

    /// 節點的自由度（`ux`、`uy`）是不是被支承拘束。
    func isRestrained(node: Int, vertical: Bool) -> Bool {
        node == pinNode || (node == rollerNode && vertical)
    }

    /// 每個節點給模型看的 6 個固定特徵（列優先）：
    /// x ÷ 跨度、y ÷ 高度、鉸支承、滾支承、載重點、橋面。
    public var nodeFeatures: [Float] {
        var features: [Float] = []
        features.reserveCapacity(nodeCount * 6)
        for node in 0..<nodeCount {
            let column = column(of: node)
            let row = row(of: node)
            features.append(Float(Double(column) / Double(columns - 1)))
            features.append(Float(Double(row) / Double(rows - 1)))
            features.append(node == pinNode ? 1 : 0)
            features.append(node == rollerNode ? 1 : 0)
            features.append(loadedNodes.contains(node) ? 1 : 0)
            features.append(row == 0 ? 1 : 0)
        }
        return features
    }

    /// 每根候選桿件給模型看的 5 個固定特徵（列優先）：
    /// 水平、垂直、往右上、往左上、長度（以一格的邊長為單位）。
    public var candidateFeatures: [Float] {
        var features: [Float] = []
        features.reserveCapacity(candidates.count * 5)
        for candidate in candidates {
            features.append(candidate.direction == .horizontal ? 1 : 0)
            features.append(candidate.direction == .vertical ? 1 : 0)
            features.append(candidate.direction == .diagonalUp ? 1 : 0)
            features.append(candidate.direction == .diagonalDown ? 1 : 0)
            features.append(Float(candidate.length))
        }
        return features
    }

    /// 每根候選桿件從第一端指向第二端的向量（列優先，以一格的邊長為單位）。
    public var candidateOffsets: [Float] {
        candidates.flatMap { [Float($0.offset.x), Float($0.offset.y)] }
    }
}
