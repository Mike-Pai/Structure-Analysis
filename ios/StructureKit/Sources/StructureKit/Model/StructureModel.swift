/// 一個結構分析模型：節點、桿件、支承與節點載重。
///
/// 所有參照都使用 `id`，不使用陣列索引。JSON 形狀與核心規格第 4 節相同。
/// 屬性可以直接修改；要維持模型的不變量（不重合、不重複、不留下懸空參照），
/// 請使用 `addNode(x:y:)`、`removeNode(_:)` 等編輯方法。
public struct StructureModel: Sendable, Hashable, Codable {
    /// 結構種類。
    public var kind: StructureKind
    /// 節點。節點的顯示編號是它在這個陣列中的位置 + 1。
    public var nodes: [Node]
    /// 桿件。桿件的顯示編號是它在這個陣列中的位置 + 1。
    public var members: [Member]
    /// 支承。每個節點最多一筆。
    public var supports: [Support]
    /// 節點載重。每個節點最多一筆。
    public var loads: [NodalLoad]

    /// 建立模型；陣列省略時為空。
    public init(
        kind: StructureKind,
        nodes: [Node] = [],
        members: [Member] = [],
        supports: [Support] = [],
        loads: [NodalLoad] = []
    ) {
        self.kind = kind
        self.nodes = nodes
        self.members = members
        self.supports = supports
        self.loads = loads
    }

    private enum CodingKeys: String, CodingKey {
        case kind, nodes, members, supports, loads
    }

    /// 從 JSON 解碼。
    ///
    /// `kind` 必須存在且為已知的值；`nodes`、`members`、`supports`、`loads` 缺少時視為空陣列。
    /// 同一個節點有多筆載重時會相加成一筆（保留第一筆的位置）。
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(StructureKind.self, forKey: .kind)
        nodes = try container.decodeIfPresent([Node].self, forKey: .nodes) ?? []
        members = try container.decodeIfPresent([Member].self, forKey: .members) ?? []
        supports = try container.decodeIfPresent([Support].self, forKey: .supports) ?? []
        loads = Self.mergingLoads(try container.decodeIfPresent([NodalLoad].self, forKey: .loads) ?? [])
    }

    /// 把同一個節點的多筆載重相加成一筆，保留第一次出現的順序。
    static func mergingLoads(_ loads: [NodalLoad]) -> [NodalLoad] {
        var merged: [NodalLoad] = []
        var indexByNode: [Int: Int] = [:]
        for load in loads {
            if let index = indexByNode[load.node] {
                merged[index].fx += load.fx
                merged[index].fy += load.fy
                merged[index].m += load.m
            } else {
                indexByNode[load.node] = merged.count
                merged.append(load)
            }
        }
        return merged
    }
}

/// 模型所有節點的包圍盒（m）。
public struct ModelBounds: Sendable, Hashable, Codable {
    /// 最小 x 座標（m）。
    public let minX: Double
    /// 最小 y 座標（m）。
    public let minY: Double
    /// 最大 x 座標（m）。
    public let maxX: Double
    /// 最大 y 座標（m）。
    public let maxY: Double

    /// 建立包圍盒；座標單位為 m。
    public init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
        self.minX = minX
        self.minY = minY
        self.maxX = maxX
        self.maxY = maxY
    }

    /// 寬度（m）。
    public var width: Double { maxX - minX }
    /// 高度（m）。
    public var height: Double { maxY - minY }
    /// 中心的 x 座標（m）。
    public var midX: Double { minX + (maxX - minX) / 2 }
    /// 中心的 y 座標（m）。
    public var midY: Double { minY + (maxY - minY) / 2 }
}

// MARK: - 查詢

extension StructureModel {
    /// 依 id 取得節點；不存在時回傳 `nil`。
    public func node(id: Int) -> Node? {
        nodes.first { $0.id == id }
    }

    /// 依 id 取得桿件；不存在時回傳 `nil`。
    public func member(id: Int) -> Member? {
        members.first { $0.id == id }
    }

    /// 連接指定兩個節點的桿件（不分先後）；不存在時回傳 `nil`。
    public func member(between a: Int, and b: Int) -> Member? {
        members.first { $0.connects(a, b) }
    }

    /// 接在指定節點上的所有桿件，依 `members` 的順序。
    public func members(connectedTo nodeID: Int) -> [Member] {
        members.filter { $0.connects(nodeID) }
    }

    /// 指定節點上的支承；沒有時回傳 `nil`。
    public func support(at nodeID: Int) -> Support? {
        supports.first { $0.node == nodeID }
    }

    /// 指定節點上的載重（kN、kN·m）；沒有時回傳 `nil`。
    ///
    /// 同一個節點若有多筆載重，回傳相加後的結果。
    public func load(at nodeID: Int) -> NodalLoad? {
        var total: NodalLoad?
        for load in loads where load.node == nodeID {
            if var sum = total {
                sum.fx += load.fx
                sum.fy += load.fy
                sum.m += load.m
                total = sum
            } else {
                total = load
            }
        }
        return total
    }

    /// 桿件長度（m）；桿件或它的任一端節點不存在時回傳 `nil`。
    public func length(of memberID: Int) -> Double? {
        guard let member = member(id: memberID) else { return nil }
        return length(of: member)
    }

    /// 桿件長度（m）；任一端節點不存在時回傳 `nil`。
    public func length(of member: Member) -> Double? {
        guard let start = node(id: member.start), let end = node(id: member.end) else { return nil }
        return Geometry.distance(start, end)
    }

    /// 所有節點的包圍盒（m）；沒有節點時為 `nil`。座標不是有限數的節點不計入。
    public var bounds: ModelBounds? {
        var result: ModelBounds?
        for node in nodes where node.x.isFinite && node.y.isFinite {
            if let current = result {
                result = ModelBounds(
                    minX: min(current.minX, node.x),
                    minY: min(current.minY, node.y),
                    maxX: max(current.maxX, node.x),
                    maxY: max(current.maxY, node.y)
                )
            } else {
                result = ModelBounds(minX: node.x, minY: node.y, maxX: node.x, maxY: node.y)
            }
        }
        return result
    }

    /// 節點的顯示編號（在 `nodes` 中的位置 + 1）；節點不存在時回傳 `nil`。
    public func displayNumber(ofNode id: Int) -> Int? {
        nodes.firstIndex { $0.id == id }.map { $0 + 1 }
    }

    /// 桿件的顯示編號（在 `members` 中的位置 + 1）；桿件不存在時回傳 `nil`。
    public func displayNumber(ofMember id: Int) -> Int? {
        members.firstIndex { $0.id == id }.map { $0 + 1 }
    }

    /// 指定節點是否連到至少一支桿件。沒有連到桿件的節點不參與計算。
    public func isConnected(_ nodeID: Int) -> Bool {
        members.contains { $0.connects(nodeID) }
    }
}
