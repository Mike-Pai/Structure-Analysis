import Foundation

/// 力的「大小與方向」和「分量」互換。角度由 +x 軸起逆時針，單位為度。
struct LoadValue: Hashable {
    var fx: Double
    var fy: Double

    init(fx: Double, fy: Double) {
        self.fx = fx
        self.fy = fy
    }

    init(magnitude: Double, angle: Double) {
        // 軸向的力直接給整數倍，避免 cos 90° 留下 6e-17 之類的雜訊。
        switch Self.normalized(angle) {
        case 0: self.init(fx: magnitude, fy: 0)
        case 90: self.init(fx: 0, fy: magnitude)
        case 180: self.init(fx: -magnitude, fy: 0)
        case 270: self.init(fx: 0, fy: -magnitude)
        case let degrees:
            let radians = degrees * .pi / 180
            self.init(fx: magnitude * cos(radians), fy: magnitude * sin(radians))
        }
    }

    var magnitude: Double { hypot(fx, fy) }
    var angle: Double { Self.normalized(atan2(fy, fx) * 180 / .pi) }
    var isZero: Bool { fx == 0 && fy == 0 }

    static func normalized(_ degrees: Double) -> Double {
        let remainder = degrees.truncatingRemainder(dividingBy: 360)
        return remainder < 0 ? remainder + 360 : remainder
    }

    /// 例如「↓ 10 kN」「10 kN ∠30°」。
    var summary: String {
        let size = ValueFormatter.string(magnitude, unit: "kN")
        switch angle {
        case 0: return "→ \(size)"
        case 90: return "↑ \(size)"
        case 180: return "← \(size)"
        case 270: return "↓ \(size)"
        default: return "\(size) ∠\(ValueFormatter.string(angle))°"
        }
    }

    static func momentSummary(_ moment: Double) -> String {
        "\(moment >= 0 ? "↺" : "↻") \(ValueFormatter.string(abs(moment), unit: "kN·m"))"
    }
}
