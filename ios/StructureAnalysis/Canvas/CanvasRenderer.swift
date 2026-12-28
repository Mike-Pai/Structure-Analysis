import StructureKit
import SwiftUI

/// 支承、箭頭、彎矩的符號路徑。畫布、工具圖示與說明頁共用同一套。
enum SymbolPaths {
    /// 節點在原點、y 向下的支承符號。`stroke` 畫線，`fill` 是三角形內部。
    static func support(_ type: SupportType, wallDirection: CGVector = CGVector(dx: 0, dy: 1)) -> (stroke: Path, fill: Path) {
        var stroke = Path()
        var fill = Path()
        func ground(at y: Double, halfWidth: Double, hatch: Double = 6) {
            stroke.move(to: CGPoint(x: -halfWidth, y: y))
            stroke.addLine(to: CGPoint(x: halfWidth, y: y))
            for x in stride(from: -halfWidth + hatch - 2, through: halfWidth, by: hatch) {
                stroke.move(to: CGPoint(x: x, y: y))
                stroke.addLine(to: CGPoint(x: x - hatch + 1, y: y + hatch))
            }
        }
        func triangle(height: Double) {
            fill.addLines([.zero, CGPoint(x: -height * 0.6, y: height), CGPoint(x: height * 0.6, y: height)])
            fill.closeSubpath()
            stroke.addPath(fill)
        }
        var angle = 0.0
        switch type {
        case .pin:
            triangle(height: 20)
            ground(at: 20, halfWidth: 16)
        case .rollerX, .rollerY:
            triangle(height: 15)
            stroke.addEllipse(in: CGRect(x: -8, y: 15, width: 6, height: 6))
            stroke.addEllipse(in: CGRect(x: 2, y: 15, width: 6, height: 6))
            ground(at: 21.5, halfWidth: 16)
            // 可垂直滑動的滾支承靠在左側牆面上。
            if type == .rollerY { angle = .pi / 2 }
        case .fixed:
            ground(at: 0, halfWidth: 24, hatch: 9)
            angle = atan2(wallDirection.dy, wallDirection.dx) - .pi / 2
        }
        let rotation = CGAffineTransform(rotationAngle: angle)
        return (stroke.applying(rotation), fill.applying(rotation))
    }

    static func arrow(from tail: CGPoint, to tip: CGPoint, head: Double = 10) -> Path {
        let angle = atan2(tip.y - tail.y, tip.x - tail.x)
        var path = Path()
        path.move(to: tail)
        path.addLine(to: tip)
        for side in [-1.0, 1.0] {
            path.move(to: tip)
            path.addLine(to: CGPoint(x: tip.x - head * cos(angle + side * 0.45), y: tip.y - head * sin(angle + side * 0.45)))
        }
        return path
    }

    /// 以原點為中心的 270° 圓弧箭頭。
    static func moment(counterclockwise: Bool, radius: Double = 16) -> Path {
        var path = Path()
        let points = stride(from: 0.0, through: 270, by: 6).map { degrees -> CGPoint in
            // 螢幕 y 向下，所以取負號讓逆時針看起來真的是逆時針。
            let radians = (counterclockwise ? -45 + degrees : 225 - degrees) * .pi / 180
            return CGPoint(x: radius * cos(radians), y: -radius * sin(radians))
        }
        path.addLines(points)
        let tip = points[points.count - 1]
        let before = points[points.count - 4]
        let head = arrow(from: before, to: tip, head: 8)
        path.addPath(head)
        return path
    }
}

/// 要畫什麼。
struct RenderOptions {
    var showsGrid = true
    var isThumbnail = false
    var showsNumbers = true
    /// 載重的箭頭旁邊要不要寫數值。圖很小、載重又都一樣時關掉，數值另外用文字說明。
    var showsLoadValues = true
    var selection: Selection?
    var memberStart: Int?
    var rubberBand: (from: CGPoint, to: CGPoint)?
    var badges: [Selection: DisplayIssue.Category] = [:]
    var result: AnalysisResult?
    var showsReactions = true
    var showsForces = true
    var showsDeformed = true
    var deformationScale = 1.0
    var cursorX: Double?
    var highContrast = false
}

/// 收集所有文字，最後一起排版：重要的先放，放不下的桿件標籤換位置或省略，數值不會疊在一起。
private final class LabelLayout {
    struct Item {
        let text: String
        let candidates: [CGPoint]
        let priority: Int
        var weight = Font.Weight.regular
        var isRequired = true
    }

    var items: [Item] = []
    /// 文字要避開的東西（節點、箭頭）。
    var obstacles: [CGRect] = []

    func draw(in context: inout GraphicsContext) {
        for item in items.sorted(by: { $0.priority < $1.priority }) {
            // 文字一律用標籤色、襯背景色小膠囊，確保對比。
            let text = context.resolve(
                Text(verbatim: item.text).font(.caption.weight(item.weight).monospacedDigit()).foregroundStyle(.primary))
            let size = text.measure(in: CGSize(width: 200, height: 60))
            func frame(_ center: CGPoint) -> CGRect {
                CGRect(x: center.x - size.width / 2 - 3, y: center.y - size.height / 2 - 1, width: size.width + 6, height: size.height + 2)
            }
            let free = item.candidates.first { center in !obstacles.contains { $0.intersects(frame(center)) } }
            guard let center = free ?? (item.isRequired ? item.candidates.first : nil) else { continue }
            obstacles.append(frame(center))
            context.fill(Path(roundedRect: frame(center), cornerRadius: 5), with: .color(Color(uiColor: .systemBackground).opacity(0.85)))
            context.draw(text, at: center)
        }
    }
}

struct CanvasRenderer {
    let model: StructureModel
    let viewport: CanvasViewport
    let options: RenderOptions
    private let labels = LabelLayout()

    init(model: StructureModel, viewport: CanvasViewport, options: RenderOptions) {
        self.model = model
        self.viewport = viewport
        self.options = options
    }

    static let tension = Color.blue
    static let compression = Color.orange
    static let load = Color.purple
    static let reaction = Color.green

    private var memberWidth: Double { options.isThumbnail ? 1.5 : (options.highContrast ? 4 : 3) }

    func draw(in context: inout GraphicsContext) {
        if options.showsGrid { drawGrid(in: &context) }
        if let cursorX = options.cursorX { drawCursor(at: cursorX, in: &context) }
        for (index, member) in model.members.enumerated() { drawMember(member, number: index + 1, in: &context) }
        for support in model.supports { drawSupport(support, in: &context) }
        if options.result != nil, options.showsDeformed { drawDeformedShape(in: &context) }
        if !options.isThumbnail {
            for load in model.loads { drawLoad(load, in: &context) }
            if options.result != nil, options.showsReactions { drawReactions(in: &context) }
        }
        if let band = options.rubberBand {
            context.stroke(
                line(band.from, band.to), with: .color(.accentColor), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [2, 6]))
        }
        for (index, node) in model.nodes.enumerated() { drawNode(node, number: index + 1, in: &context) }
        if !options.isThumbnail { addMemberLabels() }
        labels.draw(in: &context)
        for (target, category) in options.badges { drawBadge(target, category, in: &context) }
    }

    // MARK: 格線

    private func drawGrid(in context: inout GraphicsContext) {
        let step = viewport.gridStep
        let size = viewport.size
        guard step * viewport.scale >= 8 else { return }
        let topLeft = viewport.toWorld(.zero)
        let bottomRight = viewport.toWorld(CGPoint(x: size.width, y: size.height))
        let lineColor = Color(uiColor: options.highContrast ? .opaqueSeparator : .separator)
        let columns =
            Int((topLeft.x / step).rounded(.up))...max(Int((topLeft.x / step).rounded(.up)), Int((bottomRight.x / step).rounded(.down)))
        let rows =
            Int((bottomRight.y / step).rounded(.up))...max(Int((bottomRight.y / step).rounded(.up)), Int((topLeft.y / step).rounded(.down)))

        for column in columns {
            let x = viewport.toScreen(x: Double(column) * step, y: 0).x
            context.stroke(
                line(CGPoint(x: x, y: 0), CGPoint(x: x, y: size.height)), with: .color(column == 0 ? .secondary : lineColor),
                lineWidth: column == 0 ? 1 : 0.5)
        }
        for row in rows {
            let y = viewport.toScreen(x: 0, y: Double(row) * step).y
            context.stroke(
                line(CGPoint(x: 0, y: y), CGPoint(x: size.width, y: y)), with: .color(row == 0 ? .secondary : lineColor),
                lineWidth: row == 0 ? 1 : 0.5)
        }
        // 刻度數字釘在邊緣，每兩格標一個。
        for column in columns where column.isMultiple(of: 2) {
            let value = Double(column) * step
            let x = viewport.toScreen(x: value, y: 0).x
            guard x > 64, x < size.width - 20 else { continue }
            context.draw(tick(value), at: CGPoint(x: x, y: size.height - 10))
        }
        if model.kind == .truss {
            for row in rows where row.isMultiple(of: 2) {
                let value = Double(row) * step
                let y = viewport.toScreen(x: 0, y: value).y
                guard y > 60, y < size.height - 48 else { continue }
                context.draw(tick(value), at: CGPoint(x: 6, y: y), anchor: .leading)
            }
        }
    }

    private func tick(_ value: Double) -> Text {
        Text(verbatim: ValueFormatter.string(value)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
    }

    private func drawCursor(at x: Double, in context: inout GraphicsContext) {
        let screenX = viewport.toScreen(x: x, y: 0).x
        context.stroke(
            line(CGPoint(x: screenX, y: 0), CGPoint(x: screenX, y: viewport.size.height)), with: .color(.accentColor), lineWidth: 1.5)
    }

    // MARK: 桿件

    private func ends(of member: Member) -> (CGPoint, CGPoint)? {
        guard let a = model.node(id: member.start), let b = model.node(id: member.end) else { return nil }
        return (viewport.toScreen(a), viewport.toScreen(b))
    }

    private func isZeroForce(_ result: MemberResult) -> Bool {
        options.result.map { NoiseFilter($0).force(result.axial) == 0 } ?? false
    }

    private func drawMember(_ member: Member, number: Int, in context: inout GraphicsContext) {
        guard let (a, b) = ends(of: member) else { return }
        let isSelected = options.selection == .member(member.id)
        var color = Color.primary
        var style = StrokeStyle(lineWidth: isSelected ? 5 : memberWidth, lineCap: .round)
        if model.kind == .truss, options.showsForces, let result = options.result?.result(for: member.id) {
            if isZeroForce(result) {
                color = .secondary
                style.dash = [1, 7]
            } else if result.axial > 0 {
                color = Self.tension
            } else {
                color = Self.compression
                style.lineCap = .butt
                style.dash = [8, 5]
            }
        }
        if isSelected {
            context.stroke(line(a, b), with: .color(.accentColor.opacity(0.3)), style: StrokeStyle(lineWidth: 13, lineCap: .round))
        }
        context.stroke(line(a, b), with: .color(color), style: style)
    }

    private func addMemberLabels() {
        for (index, member) in model.members.enumerated() {
            guard let (a, b) = ends(of: member) else { continue }
            func along(_ offset: Double) -> [CGPoint] {
                [0.5, 0.36, 0.64, 0.25, 0.75].map { CGPoint(x: a.x + (b.x - a.x) * $0, y: a.y + (b.y - a.y) * $0 + offset) }
            }
            func add(_ text: String, at candidates: [CGPoint]) {
                let isSelected = options.selection == .member(member.id)
                labels.items.append(.init(text: text, candidates: candidates, priority: isSelected ? 0 : 3, isRequired: isSelected))
            }
            let length = hypot(b.x - a.x, b.y - a.y)
            if model.kind == .beam {
                guard length >= 44, options.showsNumbers, let meters = model.length(of: member) else { continue }
                add(ValueFormatter.string(meters, unit: "m"), at: along(16))
            } else if let result = options.result?.result(for: member.id), options.showsForces {
                guard length >= 40 else { continue }
                add(Self.forceLabel(result, isZero: isZeroForce(result)), at: along(0) + along(-14) + along(14))
            } else if options.showsNumbers, length >= 40 {
                add("\(index + 1)", at: along(0))
            }
        }
    }

    /// 畫布上只寫大小加「拉／壓」，不寫正負號。
    static func forceLabel(_ result: MemberResult, isZero: Bool) -> String {
        if isZero { return "0" }
        let size = ValueFormatter.string(abs(result.axial))
        return result.axial > 0 ? String(localized: "拉 \(size)") : String(localized: "壓 \(size)")
    }

    // MARK: 支承與載重

    private func drawSupport(_ support: Support, in context: inout GraphicsContext) {
        guard let node = model.node(id: support.node) else { return }
        let symbol = SymbolPaths.support(support.type, wallDirection: wallDirection(at: node))
        var local = context
        let position = viewport.toScreen(node)
        local.translateBy(x: position.x, y: position.y)
        if options.isThumbnail { local.scaleBy(x: 0.4, y: 0.4) }
        local.fill(symbol.fill, with: .color(Color(uiColor: .secondarySystemFill)))
        local.stroke(symbol.stroke, with: .color(.primary), lineWidth: support.type == .fixed ? 2.5 : 2)
    }

    /// 固定端畫在梁的外側；中間節點則畫在下方。
    private func wallDirection(at node: Node) -> CGVector {
        let neighbors = model.members(connectedTo: node.id).compactMap { $0.otherEnd(from: node.id) }.compactMap { model.node(id: $0) }
        guard model.kind == .beam, neighbors.count == 1 else { return CGVector(dx: 0, dy: 1) }
        return CGVector(dx: neighbors[0].x > node.x ? -1 : 1, dy: 0)
    }

    private func drawLoad(_ load: NodalLoad, in context: inout GraphicsContext) {
        guard let node = model.node(id: load.node) else { return }
        let tip = viewport.toScreen(node)
        let size = hypot(load.fx, load.fy)
        if size > 0 {
            let direction = CGVector(dx: load.fx / size, dy: -load.fy / size)
            let tail = CGPoint(x: tip.x - direction.dx * 52, y: tip.y - direction.dy * 52)
            let end = CGPoint(x: tip.x - direction.dx * 8, y: tip.y - direction.dy * 8)
            drawArrow(SymbolPaths.arrow(from: tail, to: end), color: Self.load, in: &context)
            // 接近水平的力把數值放在箭頭上方，貼近畫面邊緣時才不會被切掉。
            let text =
                abs(direction.dx) > 0.7
                ? CGPoint(x: tail.x + direction.dx * 18, y: min(tail.y, end.y) - 15)
                : CGPoint(x: tail.x - direction.dx * 20, y: tail.y - direction.dy * 10)
            if options.showsLoadValues { addValue(ValueFormatter.string(size, unit: "kN"), at: text) }
        }
        if load.m != 0 {
            drawMoment(
                load.m, at: tip, color: Self.load, labelOffset: CGSize(width: 0, height: size > 0 && load.fy < 0 ? 44 : -28), in: &context)
        }
    }

    private func drawMoment(_ moment: Double, at point: CGPoint, color: Color, labelOffset: CGSize, in context: inout GraphicsContext) {
        drawArrow(SymbolPaths.moment(counterclockwise: moment > 0).offsetBy(dx: point.x, dy: point.y), color: color, in: &context)
        addValue(
            ValueFormatter.string(abs(moment), unit: "kN·m"), at: CGPoint(x: point.x + labelOffset.width, y: point.y + labelOffset.height))
    }

    private func drawArrow(_ path: Path, color: Color, in context: inout GraphicsContext) {
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        let frame = path.boundingRect
        // 斜箭頭的外框太大，不當成障礙。
        if min(frame.width, frame.height) < 24 { labels.obstacles.append(frame) }
    }

    /// 外力與反力的數值一定要顯示；被擋住時往上下左右挪。
    private func addValue(_ text: String, at point: CGPoint) {
        let offsets = [(0.0, 0.0), (0, -16), (0, 16), (-28, 0), (28, 0), (0, -32), (0, 32)]
        labels.items.append(.init(text: text, candidates: offsets.map { CGPoint(x: point.x + $0.0, y: point.y + $0.1) }, priority: 2))
    }

    // MARK: 結果

    private func drawReactions(in context: inout GraphicsContext) {
        guard let result = options.result else { return }
        let centerX = model.bounds?.midX ?? 0
        for reaction in result.reactions.map(NoiseFilter(result).callAsFunction) {
            guard let node = model.node(id: reaction.node) else { continue }
            let position = viewport.toScreen(node)
            if reaction.ry != 0 {
                let near = CGPoint(x: position.x, y: position.y + 32)
                let far = CGPoint(x: position.x, y: position.y + 70)
                let path = reaction.ry > 0 ? SymbolPaths.arrow(from: far, to: near) : SymbolPaths.arrow(from: near, to: far)
                drawArrow(path, color: Self.reaction, in: &context)
                addValue(ValueFormatter.string(abs(reaction.ry), unit: "kN"), at: CGPoint(x: position.x, y: position.y + 82))
            }
            if reaction.rx != 0 {
                let side = node.x < centerX ? -1.0 : 1.0
                let near = CGPoint(x: position.x + side * 24, y: position.y)
                let far = CGPoint(x: position.x + side * 62, y: position.y)
                let pointsOutward = (reaction.rx > 0) == (side > 0)
                let path = pointsOutward ? SymbolPaths.arrow(from: near, to: far) : SymbolPaths.arrow(from: far, to: near)
                drawArrow(path, color: Self.reaction, in: &context)
                addValue(ValueFormatter.string(abs(reaction.rx), unit: "kN"), at: CGPoint(x: position.x + side * 48, y: position.y - 16))
            }
            if reaction.mz != 0 {
                drawMoment(reaction.mz, at: position, color: Self.reaction, labelOffset: CGSize(width: 0, height: -30), in: &context)
            }
        }
    }

    private func drawDeformedShape(in context: inout GraphicsContext) {
        guard let result = options.result, result.maxAbsDisplacement > 0 else { return }
        let scale = options.deformationScale
        let style = StrokeStyle(lineWidth: 2, lineCap: .round, dash: [5, 4])
        if model.kind == .beam {
            var path = Path()
            var lastMember: Int?
            var lastX = -Double.infinity
            for sample in result.beamSamples(samplesPerMember: 41) {
                let point = viewport.toScreen(x: sample.x, y: sample.deflection * scale)
                // 不相連的梁段之間不連線。
                if lastMember == nil || (sample.member != lastMember && abs(sample.x - lastX) > 1e-9) {
                    path.move(to: point)
                } else {
                    path.addLine(to: point)
                }
                lastMember = sample.member
                lastX = sample.x
            }
            context.stroke(path, with: .color(.secondary), style: style)
        }
        func displaced(_ id: Int) -> CGPoint? {
            guard let node = model.node(id: id), let d = result.displacement(of: id) else { return nil }
            return viewport.toScreen(x: node.x + d.ux * scale, y: node.y + d.uy * scale)
        }
        if model.kind == .truss {
            for member in model.members {
                if let a = displaced(member.start), let b = displaced(member.end) {
                    context.stroke(line(a, b), with: .color(.secondary), style: style)
                }
            }
        }
        for node in model.nodes {
            if let point = displaced(node.id) {
                context.stroke(circle(point, radius: 4), with: .color(.secondary), lineWidth: 1.5)
            }
        }
    }

    // MARK: 節點

    private func drawNode(_ node: Node, number: Int, in context: inout GraphicsContext) {
        let position = viewport.toScreen(node)
        let background = Color(uiColor: .systemBackground)
        if options.isThumbnail {
            context.fill(circle(position, radius: 2), with: .color(.primary))
            return
        }
        if options.selection == .node(node.id) {
            context.fill(circle(position, radius: 20), with: .color(.accentColor.opacity(0.18)))
            context.stroke(circle(position, radius: 20), with: .color(.accentColor), lineWidth: 2)
        } else if options.memberStart == node.id {
            context.stroke(circle(position, radius: 13), with: .color(.accentColor), lineWidth: 3)
        }
        context.fill(circle(position, radius: 7), with: .color(background))
        if model.isConnected(node.id) {
            context.fill(circle(position, radius: 5), with: .color(.primary))
        } else {
            context.stroke(circle(position, radius: 4.5), with: .color(.primary), lineWidth: 2)
        }
        labels.obstacles.append(CGRect(x: position.x - 6, y: position.y - 6, width: 12, height: 12))
        if options.showsNumbers {
            let candidates = [(15.0, -15.0), (-15, -15), (15, 15), (-15, 15)].map { CGPoint(x: position.x + $0.0, y: position.y + $0.1) }
            labels.items.append(.init(text: "\(number)", candidates: candidates, priority: 1, weight: .semibold))
        }
    }

    private func drawBadge(_ target: Selection, _ category: DisplayIssue.Category, in context: inout GraphicsContext) {
        var point = CGPoint.zero
        switch target {
        case .node(let id):
            guard let node = model.node(id: id) else { return }
            point = viewport.toScreen(node)
            point.x -= 16
            point.y -= 16
        case .member(let id):
            guard let member = model.member(id: id), let (a, b) = ends(of: member) else { return }
            point = CGPoint(x: (a.x + b.x) / 2 + 20, y: (a.y + b.y) / 2 - 14)
        }
        context.draw(Text(Image(systemName: category.symbol)).font(.body).foregroundStyle(category.color), at: point)
    }

    // MARK: 小工具

    private func line(_ a: CGPoint, _ b: CGPoint) -> Path {
        Path {
            $0.move(to: a)
            $0.addLine(to: b)
        }
    }

    private func circle(_ center: CGPoint, radius: Double) -> Path {
        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }
}

/// 不能互動的結構圖：清單縮圖、範例與分享圖片用。
struct ModelDrawing: View {
    let model: StructureModel
    var options = RenderOptions(showsGrid: false, isThumbnail: true)
    var padding = 13.0
    /// 取景的範圍；`nil` 時用模型自己的範圍。幾張圖要對齊（例如同一座橋蓋到一半和蓋好）時指定同一個範圍。
    var frame: ModelBounds?

    var body: some View {
        Canvas { context, size in
            guard let bounds = frame ?? model.bounds else { return }
            var viewport = CanvasViewport()
            viewport.size = size
            viewport.fit(bounds, padding: CGSize(width: padding, height: padding), scaleLimits: 0.0001...100_000)
            CanvasRenderer(model: model, viewport: viewport, options: options).draw(in: &context)
        }
        .accessibilityHidden(true)
    }
}
