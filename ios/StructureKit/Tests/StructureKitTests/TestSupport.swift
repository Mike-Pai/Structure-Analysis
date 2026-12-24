import Foundation
import Testing

@testable import StructureKit

/// 與封閉解比對：`|實際 − 期望| ≤ absolute + relative × |期望|`。
func isClose(_ actual: Double, _ expected: Double, relative: Double = 1e-9, absolute: Double = 1e-12) -> Bool {
    abs(actual - expected) <= absolute + relative * abs(expected)
}

/// 是否為 `-0.0`。
func isNegativeZero(_ value: Double) -> Bool {
    value == 0 && value.sign == .minus
}

/// 從 JSON 字串解碼模型。
func decodeModel(_ json: String) throws -> StructureModel {
    try JSONDecoder().decode(StructureModel.self, from: Data(json.utf8))
}

/// 驗證後出現的所有代碼。
func issueCodes(_ model: StructureModel) -> Set<ValidationIssue.Code> {
    Set(ModelValidator.validate(model).map(\.code))
}

/// 求解並回傳錯誤；成功時回傳 `nil`。
func solveError(_ model: StructureModel) -> AnalysisError? {
    do {
        _ = try Analysis.solve(model)
        return nil
    } catch {
        return error
    }
}

/// 規格第 8 節的整體平衡門檻：`1e-6 × max(1, 最大外力絕對值)`。
func equilibriumTolerance(for model: StructureModel) -> Double {
    let largest = model.loads.reduce(0.0) { max($0, abs($1.fx), abs($1.fy), abs($1.m)) }
    return 1e-6 * max(1, largest)
}

extension Example: CustomTestStringConvertible {
    /// 參數化測試中以 id 顯示。
    public var testDescription: String { id }
}

extension AnalysisResult {
    /// 結果中所有的數值，包含取樣曲線。
    var allValues: [Double] {
        var values: [Double] = [maxAbsDisplacement]
        for item in displacements {
            values += [item.ux, item.uy, item.rz]
        }
        for item in reactions {
            values += [item.rx, item.ry, item.mz]
        }
        for item in members {
            values += [
                item.length, item.axial, item.stress,
                item.shearStart, item.momentStart, item.shearEnd, item.momentEnd,
            ]
        }
        for item in beamSamples(samplesPerMember: 7) {
            values += [item.x, item.deflection, item.rotation, item.moment, item.shear]
        }
        return values
    }
}

/// 測試用的固定亂數（線性同餘），讓隨機操作序列每次都相同。
struct SeededGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state >> 33
    }

    /// 0..<upperBound 的整數。
    mutating func int(below upperBound: Int) -> Int {
        Int(next() % UInt64(max(upperBound, 1)))
    }
}

/// 測試常用的模型。E、A、I 都是預設值：EA = 200 000 kN、EI = 2000 kN·m²。
enum Models {
    static let axialRigidity = 200_000.0
    static let flexuralRigidity = 2000.0

    /// 左端固定的懸臂梁，自由端受向下的力。
    static func cantilever(length: Double, load: Double) -> StructureModel {
        StructureModel(
            kind: .beam,
            nodes: [Node(id: 1, x: 0), Node(id: 2, x: length)],
            members: [Member(id: 1, start: 1, end: 2)],
            supports: [Support(node: 1, type: .fixed)],
            loads: [NodalLoad(node: 2, fy: -load)]
        )
    }

    /// 三個節點的梁（兩端與中點），支承種類與中點向下的力由參數決定。
    static func threeNodeBeam(span: Double, left: SupportType, right: SupportType, load: Double) -> StructureModel {
        StructureModel(
            kind: .beam,
            nodes: [Node(id: 1, x: 0), Node(id: 2, x: span / 2), Node(id: 3, x: span)],
            members: [Member(id: 1, start: 1, end: 2), Member(id: 2, start: 2, end: 3)],
            supports: [Support(node: 1, type: left), Support(node: 3, type: right)],
            loads: [NodalLoad(node: 2, fy: -load)]
        )
    }

    /// 沒有斜桿的矩形桁架：拘束數足夠但會變成機構。
    static var rectangleWithoutDiagonal: StructureModel {
        StructureModel(
            kind: .truss,
            nodes: [
                Node(id: 1, x: 0, y: 0), Node(id: 2, x: 4, y: 0),
                Node(id: 3, x: 4, y: 3), Node(id: 4, x: 0, y: 3),
            ],
            members: [
                Member(id: 1, start: 1, end: 2), Member(id: 2, start: 2, end: 3),
                Member(id: 3, start: 3, end: 4), Member(id: 4, start: 4, end: 1),
            ],
            supports: [Support(node: 1, type: .pin), Support(node: 2, type: .rollerX)],
            loads: [NodalLoad(node: 4, fx: 5)]
        )
    }

    /// 一個最小的合法桁架（三角形），給驗證測試當作起點。
    static var triangle: StructureModel {
        StructureModel(
            kind: .truss,
            nodes: [Node(id: 1, x: 0, y: 0), Node(id: 2, x: 4, y: 0), Node(id: 3, x: 0, y: 3)],
            members: [
                Member(id: 1, start: 1, end: 2), Member(id: 2, start: 2, end: 3), Member(id: 3, start: 3, end: 1),
            ],
            supports: [Support(node: 1, type: .pin), Support(node: 2, type: .rollerX)],
            loads: [NodalLoad(node: 3, fx: 6, fy: -8)]
        )
    }
}
