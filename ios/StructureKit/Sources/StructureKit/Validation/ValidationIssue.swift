/// 模型驗證發現的一個問題。
///
/// 套件不提供給使用者看的文字；App 依 ``code`` 對應在地化字串。
public struct ValidationIssue: Sendable, Hashable, Codable {
    /// 嚴重程度。
    public enum Severity: String, Sendable, Hashable, Codable, CaseIterable {
        /// 錯誤：只要有任何一個，就不求解。
        case error
        /// 警告：不阻止求解。
        case warning
    }

    /// 問題代碼；`rawValue` 與核心規格第 5 節的字串完全相同。
    public enum Code: String, Sendable, Hashable, Codable, CaseIterable {
        /// 沒有節點。
        case noNodes
        /// 沒有桿件。
        case noMembers
        /// 節點 id 重複。
        case duplicateNodeID
        /// 桿件 id 重複。
        case duplicateMemberID
        /// 桿件、支承或載重參照了不存在的節點。
        case missingNode
        /// 桿件兩端是同一個節點，或兩端座標距離小於 1e-9 m。
        case zeroLengthMember
        /// 兩支桿件連接同一對節點（不分先後）。
        case duplicateMember
        /// 兩個不同節點的座標距離小於 1e-9 m。
        case coincidentNodes
        /// 桁架桿件的 E 或 A ≤ 0、梁桿件的 E 或 I ≤ 0，或 E、A、I 任何一個不是有限數。
        case nonPositiveProperty
        /// 座標或載重不是有限數。
        case nonFiniteValue
        /// 同一個節點有多筆支承。
        case duplicateSupport
        /// 沒有任何有效支承。
        case noSupports
        /// 梁的節點不在 x 軸上（|y| > 1e-9 m）。
        case beamNodeOffAxis
        /// 梁的兩支桿件在 x 軸上的區間有正長度的重疊。
        case overlappingMembers
        /// 受拘束的自由度數不足：桁架少於 3，梁少於 2。
        case insufficientRestraints
        /// 節點沒有連到任何桿件；它不參與計算，身上的支承與載重都被忽略。
        case unconnectedNode
        /// 沒有任何會產生作用的非零載重；照樣求解，結果全為 0。
        case noLoads
        /// 梁上的 `rollerY` 支承沒有作用。
        case ineffectiveSupport

        /// 這個代碼的嚴重程度。
        public var severity: Severity {
            switch self {
            case .unconnectedNode, .noLoads, .ineffectiveSupport: .warning
            default: .error
            }
        }
    }

    /// 嚴重程度；由 ``code`` 決定。
    public let severity: Severity
    /// 問題代碼。
    public let code: Code
    /// 相關節點的 id（可能為空）。
    public let nodes: [Int]
    /// 相關桿件的 id（可能為空）。
    public let members: [Int]

    /// 建立一個問題；嚴重程度由代碼決定。
    public init(code: Code, nodes: [Int] = [], members: [Int] = []) {
        self.severity = code.severity
        self.code = code
        self.nodes = nodes
        self.members = members
    }

    private enum CodingKeys: String, CodingKey {
        case severity, code, nodes, members
    }

    /// 從 JSON 解碼；只有 `code` 是必要的，`nodes`、`members` 缺少時為空，嚴重程度一律由代碼決定。
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let code = try container.decode(Code.self, forKey: .code)
        self.init(
            code: code,
            nodes: try container.decodeIfPresent([Int].self, forKey: .nodes) ?? [],
            members: try container.decodeIfPresent([Int].self, forKey: .members) ?? []
        )
    }
}

extension Sequence where Element == ValidationIssue {
    /// 是否含有任何錯誤（有錯誤就不能求解）。
    public var hasErrors: Bool {
        contains { $0.severity == .error }
    }

    /// 只取出錯誤。
    public var errors: [ValidationIssue] {
        filter { $0.severity == .error }
    }

    /// 只取出警告。
    public var warnings: [ValidationIssue] {
        filter { $0.severity == .warning }
    }
}
