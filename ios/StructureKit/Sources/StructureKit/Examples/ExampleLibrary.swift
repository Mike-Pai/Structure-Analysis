/// 一個內建範例。名稱與說明由 App 依 ``id`` 對應在地化字串。
public struct Example: Sendable, Hashable, Identifiable {
    /// 穩定的識別字串（例如 `"truss-poster"`），不會隨版本改變。
    public let id: String
    /// 結構種類（與 `model.kind` 相同）。
    public let kind: StructureKind
    /// 範例模型；單位與 ``StructureModel`` 相同（m、kN、kN·m、GPa、cm²、cm⁴）。
    public let model: StructureModel

    init(id: String, model: StructureModel) {
        self.id = id
        self.kind = model.kind
        self.model = model
    }
}

/// 內建範例。每一個都能通過驗證並成功求解；桿件性質一律使用預設值
/// （E = 200 GPa、A = 10 cm²、I = 1000 cm⁴）。
public enum ExampleLibrary {
    /// 所有內建範例，先桁架後梁。
    public static let all: [Example] = [
        posterTruss,
        warrenTruss,
        roofTruss,
        bracedPanelTruss,
        posterBeam,
        simplySupportedBeam,
        cantileverBeam,
        twoSpanBeam,
        fixedFixedBeam,
    ]

    /// 依 id 取得範例；不存在時回傳 `nil`。
    public static func example(id: String) -> Example? {
        all.first { $0.id == id }
    }

    /// 海報上的桁架（`"truss-poster"`）：C(0,0) 受 10 kN 向下，A(3,0)、B(3,4) 為鉸支承，
    /// 桿件 C–A、C–B（3-4-5 三角形）。
    public static let posterTruss = Example(
        id: "truss-poster",
        model: StructureModel(
            kind: .truss,
            nodes: [
                Node(id: 1, x: 3, y: 0),
                Node(id: 2, x: 3, y: 4),
                Node(id: 3, x: 0, y: 0),
            ],
            members: [
                Member(id: 1, start: 3, end: 1),
                Member(id: 2, start: 3, end: 2),
            ],
            supports: [
                Support(node: 1, type: .pin),
                Support(node: 2, type: .pin),
            ],
            loads: [
                NodalLoad(node: 3, fy: -10)
            ]
        )
    )

    /// Warren 桁架（`"truss-warren"`）：跨度 12 m、高 3 m，下弦兩個內節點各受 20 kN 向下。
    public static let warrenTruss = Example(
        id: "truss-warren",
        model: StructureModel(
            kind: .truss,
            nodes: [
                Node(id: 1, x: 0, y: 0),
                Node(id: 2, x: 4, y: 0),
                Node(id: 3, x: 8, y: 0),
                Node(id: 4, x: 12, y: 0),
                Node(id: 5, x: 2, y: 3),
                Node(id: 6, x: 6, y: 3),
                Node(id: 7, x: 10, y: 3),
            ],
            members: [
                Member(id: 1, start: 1, end: 2),
                Member(id: 2, start: 2, end: 3),
                Member(id: 3, start: 3, end: 4),
                Member(id: 4, start: 5, end: 6),
                Member(id: 5, start: 6, end: 7),
                Member(id: 6, start: 1, end: 5),
                Member(id: 7, start: 5, end: 2),
                Member(id: 8, start: 2, end: 6),
                Member(id: 9, start: 6, end: 3),
                Member(id: 10, start: 3, end: 7),
                Member(id: 11, start: 7, end: 4),
            ],
            supports: [
                Support(node: 1, type: .pin),
                Support(node: 4, type: .rollerX),
            ],
            loads: [
                NodalLoad(node: 2, fy: -20),
                NodalLoad(node: 3, fy: -20),
            ]
        )
    )

    /// 屋頂桁架（`"truss-roof"`）：跨度 8 m、屋脊高 3 m 的 Howe 式屋架，上弦三個節點受向下的力。
    public static let roofTruss = Example(
        id: "truss-roof",
        model: StructureModel(
            kind: .truss,
            nodes: [
                Node(id: 1, x: 0, y: 0),
                Node(id: 2, x: 2, y: 0),
                Node(id: 3, x: 4, y: 0),
                Node(id: 4, x: 6, y: 0),
                Node(id: 5, x: 8, y: 0),
                Node(id: 6, x: 2, y: 1.5),
                Node(id: 7, x: 4, y: 3),
                Node(id: 8, x: 6, y: 1.5),
            ],
            members: [
                Member(id: 1, start: 1, end: 2),
                Member(id: 2, start: 2, end: 3),
                Member(id: 3, start: 3, end: 4),
                Member(id: 4, start: 4, end: 5),
                Member(id: 5, start: 1, end: 6),
                Member(id: 6, start: 6, end: 7),
                Member(id: 7, start: 7, end: 8),
                Member(id: 8, start: 8, end: 5),
                Member(id: 9, start: 2, end: 6),
                Member(id: 10, start: 3, end: 7),
                Member(id: 11, start: 4, end: 8),
                Member(id: 12, start: 6, end: 3),
                Member(id: 13, start: 8, end: 3),
            ],
            supports: [
                Support(node: 1, type: .pin),
                Support(node: 5, type: .rollerX),
            ],
            loads: [
                NodalLoad(node: 6, fy: -5),
                NodalLoad(node: 7, fy: -10),
                NodalLoad(node: 8, fy: -5),
            ]
        )
    )

    /// 交叉斜撐的方形桁架（`"truss-braced-panel"`）：3 m × 3 m，兩支對角桿，一次靜不定；
    /// 左上角受 10 kN 向右。
    public static let bracedPanelTruss = Example(
        id: "truss-braced-panel",
        model: StructureModel(
            kind: .truss,
            nodes: [
                Node(id: 1, x: 0, y: 0),
                Node(id: 2, x: 3, y: 0),
                Node(id: 3, x: 3, y: 3),
                Node(id: 4, x: 0, y: 3),
            ],
            members: [
                Member(id: 1, start: 1, end: 2),
                Member(id: 2, start: 2, end: 3),
                Member(id: 3, start: 3, end: 4),
                Member(id: 4, start: 4, end: 1),
                Member(id: 5, start: 1, end: 3),
                Member(id: 6, start: 2, end: 4),
            ],
            supports: [
                Support(node: 1, type: .pin),
                Support(node: 2, type: .rollerX),
            ],
            loads: [
                NodalLoad(node: 4, fx: 10)
            ]
        )
    )

    /// 海報上的梁（`"beam-poster"`）：A(0) 鉸支承、C(2) 滾支承、B(4) 自由端受 5 kN 向下的外伸梁。
    public static let posterBeam = Example(
        id: "beam-poster",
        model: StructureModel(
            kind: .beam,
            nodes: [
                Node(id: 1, x: 0),
                Node(id: 2, x: 2),
                Node(id: 3, x: 4),
            ],
            members: [
                Member(id: 1, start: 1, end: 2),
                Member(id: 2, start: 2, end: 3),
            ],
            supports: [
                Support(node: 1, type: .pin),
                Support(node: 2, type: .rollerX),
            ],
            loads: [
                NodalLoad(node: 3, fy: -5)
            ]
        )
    )

    /// 簡支梁（`"beam-simply-supported"`）：跨度 6 m，中點受 10 kN 向下。
    public static let simplySupportedBeam = Example(
        id: "beam-simply-supported",
        model: StructureModel(
            kind: .beam,
            nodes: [
                Node(id: 1, x: 0),
                Node(id: 2, x: 3),
                Node(id: 3, x: 6),
            ],
            members: [
                Member(id: 1, start: 1, end: 2),
                Member(id: 2, start: 2, end: 3),
            ],
            supports: [
                Support(node: 1, type: .pin),
                Support(node: 3, type: .rollerX),
            ],
            loads: [
                NodalLoad(node: 2, fy: -10)
            ]
        )
    )

    /// 懸臂梁（`"beam-cantilever"`）：左端固定、長 3 m，自由端受 5 kN 向下。
    public static let cantileverBeam = Example(
        id: "beam-cantilever",
        model: StructureModel(
            kind: .beam,
            nodes: [
                Node(id: 1, x: 0),
                Node(id: 2, x: 3),
            ],
            members: [
                Member(id: 1, start: 1, end: 2)
            ],
            supports: [
                Support(node: 1, type: .fixed)
            ],
            loads: [
                NodalLoad(node: 2, fy: -5)
            ]
        )
    )

    /// 兩跨連續梁（`"beam-two-span"`）：兩跨各 4 m，三個支承，每跨中點受 10 kN 向下。
    public static let twoSpanBeam = Example(
        id: "beam-two-span",
        model: StructureModel(
            kind: .beam,
            nodes: [
                Node(id: 1, x: 0),
                Node(id: 2, x: 2),
                Node(id: 3, x: 4),
                Node(id: 4, x: 6),
                Node(id: 5, x: 8),
            ],
            members: [
                Member(id: 1, start: 1, end: 2),
                Member(id: 2, start: 2, end: 3),
                Member(id: 3, start: 3, end: 4),
                Member(id: 4, start: 4, end: 5),
            ],
            supports: [
                Support(node: 1, type: .pin),
                Support(node: 3, type: .rollerX),
                Support(node: 5, type: .rollerX),
            ],
            loads: [
                NodalLoad(node: 2, fy: -10),
                NodalLoad(node: 4, fy: -10),
            ]
        )
    )

    /// 兩端固定梁（`"beam-fixed-fixed"`）：跨度 4 m，中點受 10 kN 向下。
    public static let fixedFixedBeam = Example(
        id: "beam-fixed-fixed",
        model: StructureModel(
            kind: .beam,
            nodes: [
                Node(id: 1, x: 0),
                Node(id: 2, x: 2),
                Node(id: 3, x: 4),
            ],
            members: [
                Member(id: 1, start: 1, end: 2),
                Member(id: 2, start: 2, end: 3),
            ],
            supports: [
                Support(node: 1, type: .fixed),
                Support(node: 3, type: .fixed),
            ],
            loads: [
                NodalLoad(node: 2, fy: -10)
            ]
        )
    )
}
