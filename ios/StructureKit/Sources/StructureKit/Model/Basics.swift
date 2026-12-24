import Foundation

/// 核心使用的預設值與容差。
public enum ModelDefaults {
    /// 預設彈性模數 E（GPa）。
    public static let elasticModulus: Double = 200
    /// 預設斷面積 A（cm²）。
    public static let area: Double = 10
    /// 預設慣性矩 I（cm⁴）。
    public static let inertia: Double = 1000
    /// 兩點視為重合的距離門檻（m）。
    public static let coincidenceTolerance: Double = 1e-9
}

/// 結構種類。
public enum StructureKind: String, Sendable, Hashable, Codable, CaseIterable {
    /// 2D 桁架：每個節點有 `ux`、`uy` 兩個自由度，桿件只受軸力。
    case truss
    /// 沿 x 軸的直梁：每個節點有 `uy`、`rz` 兩個自由度（Euler–Bernoulli 梁元素）。
    case beam

    /// 這種結構每個節點實際使用的自由度，依編號順序排列。
    public var activeDOFs: [DOF] {
        switch self {
        case .truss: [.ux, .uy]
        case .beam: [.uy, .rz]
        }
    }
}

/// 節點自由度。
public enum DOF: String, Sendable, Hashable, Codable, CaseIterable {
    /// x 方向位移（m，向右為正）。
    case ux
    /// y 方向位移（m，向上為正）。
    case uy
    /// 繞 z 軸的轉角（rad，逆時針為正）。
    case rz
}

/// 支承種類。
public enum SupportType: String, Sendable, Hashable, Codable, CaseIterable {
    /// 鉸支承：拘束 `ux`、`uy`。
    case pin
    /// 可沿 x 方向滑動的滾支承：拘束 `uy`。
    case rollerX
    /// 可沿 y 方向滑動的滾支承：拘束 `ux`（對梁沒有作用）。
    case rollerY
    /// 固定端：拘束 `ux`、`uy`、`rz`（桁架中等同 `pin`）。
    case fixed

    /// 這種支承在指定的結構種類中是否拘束某個自由度。
    ///
    /// 只有該種結構實際使用的自由度才可能回傳 `true`：
    /// 桁架不使用 `rz`，梁不使用 `ux`。
    public func restrains(_ dof: DOF, in kind: StructureKind) -> Bool {
        switch (kind, self, dof) {
        case (.truss, .pin, .ux), (.truss, .pin, .uy),
            (.truss, .fixed, .ux), (.truss, .fixed, .uy),
            (.truss, .rollerX, .uy),
            (.truss, .rollerY, .ux):
            true
        case (.beam, .pin, .uy),
            (.beam, .rollerX, .uy),
            (.beam, .fixed, .uy), (.beam, .fixed, .rz):
            true
        default:
            false
        }
    }

    /// 這種支承在指定的結構種類中拘束的自由度，依自由度編號順序排列。
    public func restrainedDOFs(in kind: StructureKind) -> [DOF] {
        kind.activeDOFs.filter { restrains($0, in: kind) }
    }

    /// 這種支承在指定的結構種類中是否至少拘束一個自由度。
    public func isEffective(in kind: StructureKind) -> Bool {
        !restrainedDOFs(in: kind).isEmpty
    }
}

/// 幾何計算的內部工具。
enum Geometry {
    /// 兩點之間的距離（m）。
    static func distance(_ ax: Double, _ ay: Double, _ bx: Double, _ by: Double) -> Double {
        hypot(bx - ax, by - ay)
    }

    /// 兩個節點之間的距離（m）。
    static func distance(_ a: Node, _ b: Node) -> Double {
        distance(a.x, a.y, b.x, b.y)
    }
}
