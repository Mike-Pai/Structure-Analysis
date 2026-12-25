import StructureKit
import SwiftUI

struct CanvasView: View {
    @Bindable var editor: EditorState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let model = editor.displayModel
        ZStack {
            Canvas { context, _ in
                CanvasRenderer(model: model, viewport: editor.viewport, options: options).draw(in: &context)
            }
            .accessibilityHidden(true)
            CanvasGestureView(
                editor: editor, reduceMotion: reduceMotion, accessibilityLabel: String(localized: "結構畫布"),
                accessibilityValue: canvasSummary)
            CanvasAccessibilityLayer(editor: editor, model: model)
                .allowsHitTesting(false)
            overlays
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .background(Color(uiColor: .systemBackground))
        .clipped()
        .onGeometryChange(for: CGSize.self, of: \.size) { editor.canvasResized(to: $0) }
        .sensoryFeedback(.error, trigger: editor.isResults && editor.result == nil && !editor.model.nodes.isEmpty) { !$0 && $1 }
        .sensoryFeedback(.impact(weight: .light), trigger: dragTarget) { $1 != nil && $0 != $1 }
    }

    private var dragTarget: Int? {
        if case .drawMember(_, _, _, let target) = editor.drag { target } else { nil }
    }

    private var options: RenderOptions {
        var options = RenderOptions()
        options.selection = editor.selection
        options.memberStart = editor.memberStart
        options.highContrast = contrast == .increased
        if case .drawMember(let start, let x, let y, _) = editor.drag, let node = editor.model.node(id: start) {
            options.rubberBand = (editor.viewport.toScreen(node), editor.viewport.toScreen(x: x, y: y))
        }
        for issue in editor.issues.reversed() where issue.category != .todo {
            if case .select(let target) = issue.action { options.badges[target] = issue.category }
        }
        if editor.isResults {
            options.result = editor.result
            options.showsReactions = editor.showsReactions
            options.showsForces = editor.showsForces
            options.showsDeformed = editor.showsDeformed
            options.deformationScale = editor.deformationScale
            options.cursorX = editor.cursorX
        }
        return options
    }

    private var canvasSummary: String {
        let model = editor.model
        let counts =
            model.kind == .truss
            ? String(
                localized: "桁架，\(model.nodes.count) 個節點、\(model.members.count) 支桿件、\(model.supports.count) 個支承、\(model.loads.count) 個載重。")
            : String(
                localized: "梁，\(model.nodes.count) 個節點、\(model.members.count) 個梁段、\(model.supports.count) 個支承、\(model.loads.count) 個載重。")
        return model.nodes.isEmpty ? counts : counts + StatusPill.text(for: editor)
    }

    // MARK: 浮層

    @ViewBuilder private var overlays: some View {
        VStack {
            HStack(alignment: .top) {
                if editor.canEdit, !editor.model.nodes.isEmpty { StatusPill(editor: editor) }
                Spacer()
                Button {
                    UIApplication.shared.performUnlessModal {
                        if reduceMotion { editor.zoomToFit() } else { withAnimation(.easeInOut(duration: 0.25)) { editor.zoomToFit() } }
                    }
                } label: {
                    Image(systemName: "arrow.up.left.and.down.right.magnifyingglass")
                        .frame(width: 44, height: 44)
                        .background(.regularMaterial, in: .circle)
                }
                .keyboardShortcut("0")
                .accessibilityLabel("符合視窗")
                .accessibilityIdentifier("button-zoom-to-fit")
            }
            Spacer()
            // 有結果時改由畫布外的圖例說明，畫布上不放會蓋住反力的東西。
            if !editor.isResults || editor.result == nil {
                HStack {
                    Text("格線 \(ValueFormatter.string(editor.viewport.gridStep, unit: "m"))")
                        .accessibilityIdentifier("canvas-grid-label")
                        .font(.caption.monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .foregroundStyle(.primary)
                        // 小字壓在格線上，用不透明底色才有足夠對比。
                        .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 8))
                    Spacer()
                }
                .padding(.bottom, 16)
                .allowsHitTesting(false)
            }
        }
        .padding(12)
        if editor.model.nodes.isEmpty {
            Text(editor.kind == .truss ? "點兩個位置，畫出第一支桿件" : "點兩個位置，定出梁的兩端")
                .font(.headline)
                .foregroundStyle(.secondary)
                .padding()
                .allowsHitTesting(false)
                .accessibilityIdentifier("canvas-empty")
        }
        if editor.isResults, editor.result == nil { ResultsUnavailableCard(editor: editor) }
        if let readout {
            Text(readout.text)
                .font(.callout.monospacedDigit().weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: .capsule)
                .fixedSize()
                .position(
                    x: min(max(readout.point.x, 90), max(editor.viewport.size.width - 90, 90)),
                    y: readout.point.y < 90 ? readout.point.y + 56 : readout.point.y - 56
                )
                .allowsHitTesting(false)
                .accessibilityIdentifier("canvas-readout")
        }
    }

    private var readout: (text: String, point: CGPoint)? {
        func coordinates(_ x: Double, _ y: Double) -> String {
            editor.kind == .beam ? "x = \(ValueFormatter.string(x)) m" : "(\(ValueFormatter.string(x)), \(ValueFormatter.string(y))) m"
        }
        switch editor.drag {
        case .moveNode(_, let x, let y): return (coordinates(x, y), editor.viewport.toScreen(x: x, y: y))
        case .drawMember(let start, let x, let y, _):
            guard let node = editor.model.node(id: start) else { return nil }
            let length = ValueFormatter.string(hypot(x - node.x, y - node.y), unit: "m")
            return ("\(coordinates(x, y))  L = \(length)", editor.viewport.toScreen(x: x, y: y))
        default: return nil
        }
    }
}

/// 疊在畫布上的逐物件無障礙元素；VoiceOver 與 UI 測試都靠它找到節點與桿件。
private struct CanvasAccessibilityLayer: View {
    let editor: EditorState
    let model: StructureModel

    var body: some View {
        ZStack {
            ForEach(Array(model.nodes.enumerated()), id: \.element.id) { index, node in
                element(.node(node.id), at: editor.viewport.toScreen(node), size: CGSize(width: 44, height: 44))
                    .accessibilityLabel("節點 \(index + 1)")
                    .accessibilityValue(ObjectDescription.node(node, editor: editor))
                    .accessibilityIdentifier("canvas-node-\(node.id)")
                    .accessibilitySortPriority(Double(10_000 - index))
            }
            ForEach(Array(model.members.enumerated()), id: \.element.id) { index, member in
                if let a = model.node(id: member.start), let b = model.node(id: member.end) {
                    let middle = editor.viewport.toScreen(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                    element(.member(member.id), at: middle, size: CGSize(width: 44, height: 44))
                        .accessibilityLabel(ObjectDescription.memberLabel(member, number: index + 1, model: model))
                        .accessibilityValue(ObjectDescription.member(member, editor: editor))
                        .accessibilityIdentifier("canvas-member-\(member.id)")
                        .accessibilitySortPriority(Double(5_000 - index))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }

    private func element(_ target: Selection, at point: CGPoint, size: CGSize) -> some View {
        Color.clear
            .frame(width: size.width, height: size.height)
            .position(point)
            .accessibilityElement()
            .accessibilityAddTraits(editor.selection == target ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { editor.activate(target) }
            .accessibilityActions {
                if editor.isDeletable(target) { Button("刪除") { editor.delete(target) } }
            }
    }
}

/// 物件的 VoiceOver 說明；單位讀全名。
enum ObjectDescription {
    static func node(_ node: Node, editor: EditorState) -> String {
        let model = editor.model
        var parts = [
            model.kind == .truss
                ? String(localized: "x \(ValueFormatter.string(node.x)) 公尺，y \(ValueFormatter.string(node.y)) 公尺")
                : String(localized: "x \(ValueFormatter.string(node.x)) 公尺")
        ]
        if let support = model.support(at: node.id) { parts.append(support.type.name(in: model.kind)) }
        if let load = model.load(at: node.id) {
            if load.fx != 0 || load.fy != 0 { parts.append(String(localized: "載重 \(spokenForce(LoadValue(fx: load.fx, fy: load.fy)))")) }
            if load.m != 0 {
                let size = ValueFormatter.string(abs(load.m))
                parts.append(load.m > 0 ? String(localized: "彎矩逆時針 \(size) 千牛頓公尺") : String(localized: "彎矩順時針 \(size) 千牛頓公尺"))
            }
        }
        if editor.isResults, let result = editor.result, let raw = result.reaction(at: node.id) {
            let reaction = NoiseFilter(result)(raw)
            parts.append(String(localized: "反力 \(spokenForce(LoadValue(fx: reaction.rx, fy: reaction.ry)))"))
        }
        return parts.joined(separator: String(localized: "，"))
    }

    private static func spokenForce(_ load: LoadValue) -> String {
        let size = ValueFormatter.string(load.magnitude)
        switch load.angle {
        case 0: return String(localized: "\(size) 千牛頓向右")
        case 90: return String(localized: "\(size) 千牛頓向上")
        case 180: return String(localized: "\(size) 千牛頓向左")
        case 270: return String(localized: "\(size) 千牛頓向下")
        default: return String(localized: "\(size) 千牛頓，方向 \(ValueFormatter.string(load.angle)) 度")
        }
    }

    static func memberLabel(_ member: Member, number: Int, model: StructureModel) -> String {
        let start = model.displayNumber(ofNode: member.start) ?? 0
        let end = model.displayNumber(ofNode: member.end) ?? 0
        return model.kind == .truss
            ? String(localized: "桿件 \(number)，節點 \(start) 到節點 \(end)") : String(localized: "梁段 \(number)，節點 \(start) 到節點 \(end)")
    }

    static func member(_ member: Member, editor: EditorState) -> String {
        if editor.isResults, editor.kind == .truss, let result = editor.result, let value = result.result(for: member.id) {
            let axial = NoiseFilter(result).force(value.axial)
            let size = ValueFormatter.string(abs(axial))
            if axial == 0 { return String(localized: "零力桿") }
            return axial > 0 ? String(localized: "拉力 \(size) 千牛頓") : String(localized: "壓力 \(size) 千牛頓")
        }
        return String(localized: "長度 \(ValueFormatter.string(editor.model.length(of: member) ?? 0)) 公尺")
    }
}
