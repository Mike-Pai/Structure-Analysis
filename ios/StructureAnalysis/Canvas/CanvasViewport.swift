import CoreGraphics
import Foundation
import StructureKit

/// 畫布的視角：世界座標（m，y 向上）與螢幕座標（pt，y 向下）的換算。
struct CanvasViewport: Equatable {
    static let scaleRange: ClosedRange<Double> = 4...800

    /// 每公尺幾點。
    var scale: Double = 48
    /// 世界原點在螢幕上的位置。
    var origin: CGPoint = .zero
    var size: CGSize = .zero

    func toScreen(x: Double, y: Double) -> CGPoint {
        CGPoint(x: origin.x + x * scale, y: origin.y - y * scale)
    }

    func toScreen(_ node: Node) -> CGPoint { toScreen(x: node.x, y: node.y) }

    func toWorld(_ point: CGPoint) -> (x: Double, y: Double) {
        ((point.x - origin.x) / scale, (origin.y - point.y) / scale)
    }

    // MARK: 格線與吸附

    /// 1-2-5 數列中，螢幕間距至少 32 pt 的最小格距。
    private var gridParts: (mantissa: Double, exponent: Int) {
        let target = 32 / scale
        var exponent = Int(floor(log10(target)))
        while true {
            for mantissa in [1.0, 2.0, 5.0] where mantissa * pow(10, Double(exponent)) >= target * (1 - 1e-9) {
                return (mantissa, exponent)
            }
            exponent += 1
        }
    }

    var gridStep: Double { multipleOfGrid(1) }

    private func multipleOfGrid(_ count: Double) -> Double {
        let (mantissa, exponent) = gridParts
        // 用除法處理小數格距，得到 0.3 而不是 0.30000000000000004。
        return exponent < 0 ? count * mantissa / pow(10, Double(-exponent)) : count * mantissa * pow(10, Double(exponent))
    }

    func snap(_ value: Double) -> Double {
        let snapped = multipleOfGrid((value / gridStep).rounded())
        return snapped == 0 ? 0 : snapped
    }

    func snappedWorld(_ point: CGPoint) -> (x: Double, y: Double) {
        let world = toWorld(point)
        return (snap(world.x), snap(world.y))
    }

    // MARK: 視角操作

    mutating func reset(for kind: StructureKind) {
        switch kind {
        case .truss:
            scale = 48
            origin = CGPoint(x: size.width * 0.2, y: size.height * 0.7)
        case .beam:
            scale = 40
            origin = CGPoint(x: size.width * 0.15, y: size.height * 0.5)
        }
    }

    mutating func pan(by translation: CGSize) {
        origin.x += translation.width
        origin.y += translation.height
    }

    mutating func zoom(by factor: Double, around anchor: CGPoint) {
        let newScale = min(max(scale * factor, Self.scaleRange.lowerBound), Self.scaleRange.upperBound)
        let world = toWorld(anchor)
        scale = newScale
        origin = CGPoint(x: anchor.x - world.x * newScale, y: anchor.y + world.y * newScale)
    }

    /// 面板開合時，可見區中心的世界座標不變；只差一列工具選項時完全不動，避免畫面跳動。
    mutating func resize(to newSize: CGSize) {
        origin.x += (newSize.width - size.width) / 2
        if abs(newSize.height - size.height) > 80 { origin.y += (newSize.height - size.height) / 2 }
        size = newSize
    }

    /// 模型是否完整落在畫面內，並離邊緣至少 `margin`。
    func shows(_ bounds: ModelBounds, margin: CGSize = .zero) -> Bool {
        let visible = CGRect(origin: .zero, size: size).insetBy(dx: margin.width, dy: margin.height)
        return visible.contains(toScreen(x: bounds.minX, y: bounds.minY)) && visible.contains(toScreen(x: bounds.maxX, y: bounds.maxY))
    }

    mutating func fit(_ bounds: ModelBounds, padding: CGSize, scaleLimits: ClosedRange<Double> = 4...200) {
        guard size.width > 0, size.height > 0 else { return }
        let width = max(size.width - 2 * padding.width, 20)
        let height = max(size.height - 2 * padding.height, 20)
        var fitted = Double.infinity
        if bounds.width > 0 { fitted = min(fitted, width / bounds.width) }
        if bounds.height > 0 { fitted = min(fitted, height / bounds.height) }
        if !fitted.isFinite { fitted = 48 }
        scale = min(max(fitted, scaleLimits.lowerBound), scaleLimits.upperBound)
        origin = CGPoint(x: size.width / 2 - bounds.midX * scale, y: size.height / 2 + bounds.midY * scale)
    }

    /// 只平移必要的距離，讓指定的點離邊緣至少 `margin`。
    mutating func reveal(x: Double, y: Double, margin: Double = 56) {
        let point = toScreen(x: x, y: y)
        let marginX = min(margin, size.width / 2)
        let marginY = min(margin, size.height / 2)
        origin.x += min(max(point.x, marginX), size.width - marginX) - point.x
        origin.y += min(max(point.y, marginY), size.height - marginY) - point.y
    }

    // MARK: 命中判定

    static let nodeHitRadius = 22.0
    static let memberHitDistance = 14.0

    func hitTest(_ point: CGPoint, in model: StructureModel) -> Selection? {
        if let id = hitNode(point, in: model) { return .node(id) }
        if let id = hitAttachment(point, in: model) { return .node(id) }
        let nearest = model.members
            .compactMap { member -> (id: Int, distance: Double)? in
                guard let a = model.node(id: member.start), let b = model.node(id: member.end) else { return nil }
                return (member.id, Self.distance(from: point, toSegment: toScreen(a), toScreen(b)))
            }
            .min { $0.distance < $1.distance }
        if let nearest, nearest.distance <= Self.memberHitDistance { return .member(nearest.id) }
        return nil
    }

    func hitNode(_ point: CGPoint, in model: StructureModel) -> Int? {
        let nearest = model.nodes
            .map { node -> (id: Int, distance: Double) in
                let position = toScreen(node)
                return (node.id, hypot(position.x - point.x, position.y - point.y))
            }
            .min { $0.distance < $1.distance }
        guard let nearest, nearest.distance <= Self.nodeHitRadius else { return nil }
        return nearest.id
    }

    /// 點到支承符號或載重箭頭時，視為點到所屬的節點。
    private func hitAttachment(_ point: CGPoint, in model: StructureModel) -> Int? {
        for support in model.supports {
            guard let node = model.node(id: support.node) else { continue }
            let position = toScreen(node)
            let center =
                support.type == .rollerY
                ? CGPoint(x: position.x - 18, y: position.y) : CGPoint(x: position.x, y: position.y + 18)
            if hypot(center.x - point.x, center.y - point.y) <= 18 { return node.id }
        }
        for load in model.loads where load.fx != 0 || load.fy != 0 {
            guard let node = model.node(id: load.node) else { continue }
            let tip = toScreen(node)
            let length = hypot(load.fx, load.fy)
            let tail = CGPoint(x: tip.x - load.fx / length * 48, y: tip.y + load.fy / length * 48)
            if Self.distance(from: point, toSegment: tip, tail) <= Self.memberHitDistance { return node.id }
        }
        return nil
    }

    static func distance(from point: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> Double {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(point.x - a.x, point.y - a.y) }
        let t = min(max(((point.x - a.x) * dx + (point.y - a.y) * dy) / lengthSquared, 0), 1)
        return hypot(point.x - a.x - t * dx, point.y - a.y - t * dy)
    }
}
