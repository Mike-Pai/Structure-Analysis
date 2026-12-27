/// 模型學過或考過的一種格點，以及它在那種格點上學的載重。
///
/// 模型是在沒有單位的題目上訓練的：每一格 1 × 1、斷面積 10、容許應力 5，
/// 所以一根桿件的容許軸力是 50；每種格點有一個固定的載重（加在橋面的每個內部節點上）。
/// 換到實際單位時只留下比例：載重是「桿件容許軸力的幾倍」。
public struct BridgePreset: Sendable, Hashable, Identifiable {
    /// 訓練時的規格名稱（`"A"`～`"H"`）。
    public let id: String
    /// 節點的欄數。
    public let columns: Int
    /// 節點的列數。
    public let rows: Int
    /// 訓練時每個橋面節點的載重（沒有單位；桿件的容許軸力是 50）。
    public let modelLoad: Double
    /// 模型是不是在這種格點上訓練過。沒訓練過的只在訓練後拿來考過。
    public let isTrained: Bool

    /// 跨度有幾格。
    public var panels: Int { columns - 1 }
    /// 高度最多幾格。
    public var tiers: Int { rows - 1 }
    /// 這種格點。
    public var grid: BridgeGrid { BridgeGrid(columns: columns, rows: rows) }
    /// 每個橋面節點的載重是桿件容許軸力的幾倍。
    public var loadRatio: Double { modelLoad / BridgeModelScale.memberCapacity }

    /// 模型學過或考過的八種格點，由小到大。
    public static let all: [BridgePreset] = [
        BridgePreset(id: "A", columns: 5, rows: 3, modelLoad: 33, isTrained: true),
        BridgePreset(id: "B", columns: 7, rows: 3, modelLoad: 17, isTrained: true),
        BridgePreset(id: "C", columns: 7, rows: 4, modelLoad: 22, isTrained: true),
        BridgePreset(id: "D", columns: 9, rows: 4, modelLoad: 14, isTrained: false),
        BridgePreset(id: "E", columns: 11, rows: 5, modelLoad: 11, isTrained: true),
        BridgePreset(id: "F", columns: 13, rows: 5, modelLoad: 8, isTrained: true),
        BridgePreset(id: "G", columns: 13, rows: 6, modelLoad: 8, isTrained: true),
        BridgePreset(id: "H", columns: 15, rows: 7, modelLoad: 6, isTrained: false),
    ]

    /// 依名稱取得格點；不存在時回傳 `nil`。
    public static func preset(id: String) -> BridgePreset? {
        all.first { $0.id == id }
    }
}

/// 訓練模型的題目裡用的數字（沒有單位）。只有它們之間的比例會帶到實際單位。
public enum BridgeModelScale {
    /// 一根桿件的容許軸力：斷面積 10 × 容許應力 5。
    public static let memberCapacity: Double = 50
    /// 應力用到容許值時的應變：容許應力 5 ÷ 彈性模數 200。
    public static let allowableStrain: Double = 5.0 / 200.0
    /// 撓度限制 ÷ 跨度。
    ///
    /// 訓練時的定法是「撓度限制 ÷ 跨度」和「容許應變」的比例與公路橋梁設計規範的鋼材相同：
    /// 規範是跨徑的 1/800，鋼材的容許應變是 1400 ÷ 2.1×10⁶ = 1/1500。
    public static let deflectionPerSpan: Double = 1.0 / 800.0 * allowableStrain * 1500
    /// 合格的容許誤差：利用率或撓度比不超過 `1 + passTolerance` 就算合格。
    ///
    /// 應力剛好等於容許值的橋，計算的最後一位會決定它算不算超過；留一點誤差，結果才不會跟著機器或單位變。
    public static let passTolerance: Double = 1e-9
    /// 鋼的密度（t/m³），只用來換算重量。
    public static let steelDensity: Double = 7.85
}

/// 一次自動蓋橋的條件，全部是實際單位。
///
/// 使用者決定格點、每一格多大、桿件的斷面積與材料；載重和撓度限制由模型學過的比例換算出來：
///
/// - 每個橋面節點的載重 = `preset.loadRatio` × 桿件的容許軸力（容許應力 × 斷面積）。
/// - 撓度限制 = 跨徑 ÷ 800 ×（容許應力 ÷ E）÷（1/1500）。
///
/// 支承固定是左端鉸支承、右端滾支承。
public struct BridgeDesignRequest: Sendable, Hashable {
    /// 格點。
    public var preset: BridgePreset
    /// 每一格的邊長（m）。
    public var cellSize: Double
    /// 每根桿件的斷面積 A（cm²）。
    public var area: Double
    /// 彈性模數 E（GPa）。
    public var elasticModulus: Double
    /// 容許應力（MPa）；拉、壓相同。
    public var allowableStress: Double

    /// 預設的彈性模數（GPa）。
    ///
    /// 預設的材料是公路橋梁設計規範的鋼材（E = 2.1×10⁶ kgf/cm²、容許應力 1,400 kgf/cm²）取整數的 SI 值：
    /// 210 GPa 與 140 MPa。這一組的容許應變剛好是 1/1500，撓度限制就是跨徑的 1/800。
    public static let defaultElasticModulus: Double = 210
    /// 預設的容許應力（MPa），見 ``defaultElasticModulus``。
    public static let defaultAllowableStress: Double = 140

    /// 建立條件；單位見各屬性。
    public init(
        preset: BridgePreset,
        cellSize: Double = 5,
        area: Double = 50,
        elasticModulus: Double = BridgeDesignRequest.defaultElasticModulus,
        allowableStress: Double = BridgeDesignRequest.defaultAllowableStress
    ) {
        self.preset = preset
        self.cellSize = cellSize
        self.area = area
        self.elasticModulus = elasticModulus
        self.allowableStress = allowableStress
    }

    /// 四個數值是不是都是正的有限數。
    public var isValid: Bool {
        [cellSize, area, elasticModulus, allowableStress].allSatisfy { $0.isFinite && $0 > 0 }
    }

    /// 跨徑（m）。
    public var span: Double { Double(preset.panels) * cellSize }
    /// 高度的上限（m）：格點最上面一列的高度。
    public var height: Double { Double(preset.tiers) * cellSize }
    /// 一根桿件的容許軸力（kN）。
    public var memberCapacity: Double { allowableStress * area / 10 }
    /// 每個橋面內部節點向下的載重（kN）。
    public var nodalLoad: Double { preset.loadRatio * memberCapacity }
    /// 橋面上的總載重（kN）。
    public var totalLoad: Double { nodalLoad * Double(preset.columns - 2) }
    /// 容許應變：容許應力 ÷ E。
    public var allowableStrain: Double { allowableStress / (elasticModulus * 1000) }
    /// 撓度限制（m）：橋面節點的垂直位移不能超過這個值。
    public var deflectionLimit: Double {
        span * BridgeModelScale.deflectionPerSpan * allowableStrain / BridgeModelScale.allowableStrain
    }
    /// 撓度限制是跨徑的幾分之一。
    public var deflectionRatio: Double { span / deflectionLimit }
}
