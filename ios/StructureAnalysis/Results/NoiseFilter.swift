import StructureKit

/// 理論上是 0 的結果會帶有浮點雜訊（例如 1e-10 kN）。相對於整個模型小到沒有意義的值一律當成 0，
/// 畫面才不會出現假的箭頭與科學記號。
struct NoiseFilter {
    private let force: Double
    private let displacement: Double

    init(_ result: AnalysisResult) {
        let forces =
            result.reactions.flatMap { [$0.rx, $0.ry, $0.mz] }
            + result.members.flatMap { [$0.axial, $0.shearStart, $0.momentStart, $0.shearEnd, $0.momentEnd] }
        force = 1e-9 * (forces.map(abs).max() ?? 0)
        displacement = 1e-9 * result.maxAbsDisplacement
    }

    func force(_ value: Double) -> Double { abs(value) <= force ? 0 : value }
    func displacement(_ value: Double) -> Double { abs(value) <= displacement ? 0 : value }

    func callAsFunction(_ value: Reaction) -> Reaction {
        Reaction(node: value.node, rx: force(value.rx), ry: force(value.ry), mz: force(value.mz))
    }

    func callAsFunction(_ value: NodeDisplacement) -> NodeDisplacement {
        NodeDisplacement(node: value.node, ux: displacement(value.ux), uy: displacement(value.uy), rz: displacement(value.rz))
    }

    func callAsFunction(_ value: MemberResult) -> MemberResult {
        let axial = force(value.axial)
        return MemberResult(
            member: value.member, length: value.length, axial: axial, stress: axial == 0 ? 0 : value.stress,
            shearStart: force(value.shearStart), momentStart: force(value.momentStart), shearEnd: force(value.shearEnd),
            momentEnd: force(value.momentEnd))
    }

    func callAsFunction(_ value: BeamSample) -> BeamSample {
        BeamSample(
            x: value.x, deflection: displacement(value.deflection), rotation: displacement(value.rotation), moment: force(value.moment),
            shear: force(value.shear), member: value.member)
    }
}
