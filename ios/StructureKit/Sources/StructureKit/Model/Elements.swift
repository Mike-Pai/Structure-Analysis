/// 節點。
public struct Node: Sendable, Hashable, Codable, Identifiable {
    /// 節點 id（正整數，在模型內唯一，不必連續）。
    public let id: Int
    /// x 座標（m，向右為正）。
    public var x: Double
    /// y 座標（m，向上為正）。梁的節點一律為 0。
    public var y: Double

    /// 建立節點；座標單位為 m。
    public init(id: Int, x: Double, y: Double = 0) {
        self.id = id
        self.x = x
        self.y = y
    }
}

/// 桿件（桁架桿或梁的一跨）。
public struct Member: Sendable, Hashable, Codable, Identifiable {
    /// 桿件 id（正整數，在模型內唯一，不必連續）。
    public let id: Int
    /// 起點節點的 id。
    public var start: Int
    /// 終點節點的 id。
    public var end: Int
    /// 彈性模數 E（GPa）。
    public var elasticModulus: Double
    /// 斷面積 A（cm²）。只有桁架使用。
    public var area: Double
    /// 慣性矩 I（cm⁴）。只有梁使用。
    public var inertia: Double

    /// 建立桿件；E 的單位為 GPa、A 為 cm²、I 為 cm⁴，省略時使用 ``ModelDefaults``。
    public init(
        id: Int,
        start: Int,
        end: Int,
        elasticModulus: Double = ModelDefaults.elasticModulus,
        area: Double = ModelDefaults.area,
        inertia: Double = ModelDefaults.inertia
    ) {
        self.id = id
        self.start = start
        self.end = end
        self.elasticModulus = elasticModulus
        self.area = area
        self.inertia = inertia
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case start
        case end
        case elasticModulus = "E"
        case area = "A"
        case inertia = "I"
    }

    /// 從 JSON 解碼；缺少 `E`、`A`、`I` 時使用 ``ModelDefaults``。
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        start = try container.decode(Int.self, forKey: .start)
        end = try container.decode(Int.self, forKey: .end)
        elasticModulus =
            try container.decodeIfPresent(Double.self, forKey: .elasticModulus)
            ?? ModelDefaults.elasticModulus
        area = try container.decodeIfPresent(Double.self, forKey: .area) ?? ModelDefaults.area
        inertia = try container.decodeIfPresent(Double.self, forKey: .inertia) ?? ModelDefaults.inertia
    }

    /// 軸向剛度 EA（kN）。
    public var axialRigidity: Double {
        elasticModulus * area * 100
    }

    /// 撓曲剛度 EI（kN·m²）。
    public var flexuralRigidity: Double {
        elasticModulus * inertia * 0.01
    }

    /// 這支桿件是否接在指定節點上。
    public func connects(_ nodeID: Int) -> Bool {
        start == nodeID || end == nodeID
    }

    /// 這支桿件是否連接指定的兩個節點（不分先後）。
    public func connects(_ a: Int, _ b: Int) -> Bool {
        (start == a && end == b) || (start == b && end == a)
    }

    /// 從指定節點看過去的另一端節點 id；這支桿件沒有接在該節點上時回傳 `nil`。
    public func otherEnd(from nodeID: Int) -> Int? {
        if start == nodeID { return end }
        if end == nodeID { return start }
        return nil
    }
}

/// 節點上的支承。每個節點最多一筆。
public struct Support: Sendable, Hashable, Codable, Identifiable {
    /// 所在節點的 id。
    public var node: Int
    /// 支承種類。
    public var type: SupportType

    /// 以所在節點的 id 作為識別。
    public var id: Int { node }

    /// 建立支承。
    public init(node: Int, type: SupportType) {
        self.node = node
        self.type = type
    }
}

/// 節點上的集中載重。每個節點最多一筆。
public struct NodalLoad: Sendable, Hashable, Codable, Identifiable {
    /// 所在節點的 id。
    public var node: Int
    /// x 方向的力（kN，向右為正）。梁忽略這一項。
    public var fx: Double
    /// y 方向的力（kN，向上為正）。
    public var fy: Double
    /// 彎矩（kN·m，逆時針為正）。桁架忽略這一項。
    public var m: Double

    /// 以所在節點的 id 作為識別。
    public var id: Int { node }

    /// 建立節點載重；力的單位為 kN，彎矩為 kN·m。
    public init(node: Int, fx: Double = 0, fy: Double = 0, m: Double = 0) {
        self.node = node
        self.fx = fx
        self.fy = fy
        self.m = m
    }

    private enum CodingKeys: String, CodingKey {
        case node, fx, fy, m
    }

    /// 從 JSON 解碼；缺少 `fx`、`fy`、`m` 時視為 0。
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        node = try container.decode(Int.self, forKey: .node)
        fx = try container.decodeIfPresent(Double.self, forKey: .fx) ?? 0
        fy = try container.decodeIfPresent(Double.self, forKey: .fy) ?? 0
        m = try container.decodeIfPresent(Double.self, forKey: .m) ?? 0
    }

    /// 三個分量是否全為 0。
    public var isZero: Bool {
        fx == 0 && fy == 0 && m == 0
    }
}
