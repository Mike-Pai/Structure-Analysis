import StructureKit
import SwiftUI

/// 編輯狀態的檢閱器：依選取顯示節點、桿件或模型檢查。
struct InspectorView: View {
    let editor: EditorState

    var body: some View {
        Group {
            if let node = editor.selectedNode {
                NodeInspector(editor: editor, node: node).id(editor.selection)
            } else if let member = editor.selectedMember {
                MemberInspector(editor: editor, member: member).id(editor.selection)
            } else {
                ModelCheckView(editor: editor)
            }
        }
        .contentMargins(.top, 12, for: .scrollContent)
        .listSectionSpacing(.compact)
        // 點進欄位時全選，直接打新數字就能取代。
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
            // 等系統放好游標之後再全選，否則會被點擊位置蓋掉。
            let field = note.object as? UITextField
            Task { field?.selectAll(nil) }
        }
    }
}

/// 檢閱器標題列上的刪除鈕；有還原可用，所以不再確認。
struct DeleteSelectionButton: View {
    let editor: EditorState

    var body: some View {
        if let selection = editor.selection, editor.isDeletable(selection) {
            Button("刪除", systemImage: "trash", role: .destructive) { editor.delete(selection) }
                .labelStyle(.iconOnly)
                .foregroundStyle(.red)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .accessibilityIdentifier("inspector-delete")
        }
    }
}

// MARK: - 節點

private struct NodeInspector: View {
    let editor: EditorState
    let node: Node

    private var isBeam: Bool { editor.kind == .beam }

    var body: some View {
        Form {
            LoadEditor(editor: editor, load: editor.model.load(at: node.id) ?? NodalLoad(node: node.id))
            supportSection
            positionSection
        }
    }

    private var supportSection: some View {
        Section {
            let current = editor.model.support(at: node.id)?.type
            Picker("支承", selection: Binding(get: { current }, set: { editor.setSupport($0, at: node.id) })) {
                Text("無").tag(SupportType?.none)
                ForEach(SupportType.choices(for: editor.kind), id: \.self) { type in
                    Text(verbatim: type.name(in: editor.kind)).tag(SupportType?.some(type))
                }
                if let current, !SupportType.choices(for: editor.kind).contains(current) {
                    Text(verbatim: current.name(in: editor.kind)).tag(SupportType?.some(current))
                }
            }
            .accessibilityIdentifier("picker-support")
        } footer: {
            if isBeam { Text("梁只計算垂直力與彎矩，鉸支承和滾支承的結果相同。") }
        }
    }

    private var positionSection: some View {
        Section {
            coordinateRow("x", value: node.x, identifier: "node-x") { ($0, node.y) }
            if !isBeam { coordinateRow("y", value: node.y, identifier: "node-y") { (node.x, $0) } }
        } header: {
            Text("位置")
        } footer: {
            Text("也可以在畫布上拖曳這個節點來移動。")
        }
    }

    private func coordinateRow(
        _ title: LocalizedStringKey, value: Double, identifier: String, target: @escaping (Double) -> (Double, Double)
    ) -> some View {
        HStack {
            NumberField(
                title: title, unit: "m", value: value, identifier: "field-\(identifier)",
                validate: { number in
                    let (x, y) = target(number)
                    return FieldRule.coordinate(number) ?? (number == value ? nil : editor.moveRejection(node.id, toX: x, y: y))
                },
                commit: { number in
                    let (x, y) = target(number)
                    editor.moveNode(node.id, toX: x, y: y)
                    editor.revealSelection()
                })
            Stepper {
                Text(title)
            } onIncrement: {
                step(value, by: 1, target: target)
            } onDecrement: {
                step(value, by: -1, target: target)
            }
            .labelsHidden()
            .accessibilityIdentifier("stepper-\(identifier)")
        }
    }

    private func step(_ value: Double, by count: Double, target: (Double) -> (Double, Double)) {
        let (x, y) = target(value + count * editor.viewport.gridStep)
        editor.moveNode(node.id, toX: x, y: y)
        editor.revealSelection()
    }
}

private struct LoadEditor: View {
    enum ForceMode: Hashable { case polar, components }
    enum Direction: Hashable, CaseIterable {
        case down, up, left, right, custom

        init(angle: Double) {
            switch angle {
            case 0: self = .right
            case 90: self = .up
            case 180: self = .left
            case 270: self = .down
            default: self = .custom
            }
        }

        var angle: Double? {
            switch self {
            case .down: 270
            case .up: 90
            case .left: 180
            case .right: 0
            case .custom: nil
            }
        }

        var symbol: String {
            switch self {
            case .down: "↓"
            case .up: "↑"
            case .left: "←"
            case .right: "→"
            case .custom: ""
            }
        }

        var name: LocalizedStringKey {
            switch self {
            case .down: "向下"
            case .up: "向上"
            case .left: "向左"
            case .right: "向右"
            case .custom: "自訂角度"
            }
        }
    }

    let editor: EditorState
    let load: NodalLoad
    @State private var mode = ForceMode.polar
    /// 大小為 0 時，力本身沒有方向，先記住使用者選的。
    @State private var pendingAngle = 270.0
    @State private var isCustomAngle = false
    @State private var pendingMomentSign = 1.0

    private var isBeam: Bool { editor.kind == .beam }
    private var force: LoadValue { LoadValue(fx: load.fx, fy: load.fy) }
    private var angle: Double { force.isZero ? pendingAngle : force.angle }
    private var momentSign: Double { load.m == 0 ? pendingMomentSign : (load.m > 0 ? 1 : -1) }

    var body: some View {
        Section {
            if !isBeam {
                Picker("輸入方式", selection: $mode) {
                    Text("大小與方向").tag(ForceMode.polar)
                    Text("分量").tag(ForceMode.components)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityIdentifier("picker-force-mode")
            }
            if mode == .polar { polarRows } else { componentRows }
            Text(verbatim: summary)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("label-force-summary")
        } header: {
            Text("力")
        } footer: {
            if mode == .components { Text("向右、向上為正。") }
        }
        if isBeam { momentSection }
        if !load.isZero {
            Section {
                Button("移除載重", role: .destructive) { editor.setLoad(fx: 0, fy: 0, m: 0, at: load.node) }
                    .accessibilityIdentifier("button-remove-load")
            }
        }
    }

    @ViewBuilder private var polarRows: some View {
        NumberField(title: "大小", unit: "kN", value: force.magnitude, identifier: "field-force-magnitude", validate: FieldRule.magnitude) {
            set(LoadValue(magnitude: $0, angle: angle))
        }
        Picker("方向", selection: direction) {
            ForEach(isBeam ? [.down, .up] : Direction.allCases, id: \.self) { direction in
                directionLabel(direction).accessibilityLabel(Text(direction.name)).tag(direction)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityIdentifier("picker-force-direction")
        if !isBeam, direction.wrappedValue == .custom {
            NumberField(title: "角度", unit: "°", value: angle, identifier: "field-force-angle", validate: FieldRule.general) {
                setAngle($0)
            }
        }
    }

    private func directionLabel(_ direction: Direction) -> Text {
        direction == .custom ? Text("角度") : Text(verbatim: direction.symbol)
    }

    @ViewBuilder private var componentRows: some View {
        NumberField(title: "Fx", unit: "kN", value: load.fx, identifier: "field-force-fx", validate: FieldRule.general) {
            set(LoadValue(fx: $0, fy: load.fy))
        }
        NumberField(title: "Fy", unit: "kN", value: load.fy, identifier: "field-force-fy", validate: FieldRule.general) {
            set(LoadValue(fx: load.fx, fy: $0))
        }
    }

    private var momentSection: some View {
        Section("彎矩") {
            NumberField(title: "大小", unit: "kN·m", value: abs(load.m), identifier: "field-moment-magnitude", validate: FieldRule.magnitude)
            {
                editor.setLoad(fx: load.fx, fy: load.fy, m: $0 * momentSign, at: load.node)
            }
            Picker(
                "方向",
                selection: Binding(
                    get: { momentSign },
                    set: { sign in
                        pendingMomentSign = sign
                        if load.m != 0 { editor.setLoad(fx: load.fx, fy: load.fy, m: abs(load.m) * sign, at: load.node) }
                    })
            ) {
                Text("↺ 逆時針").tag(1.0)
                Text("↻ 順時針").tag(-1.0)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("picker-moment-direction")
        }
    }

    private var direction: Binding<Direction> {
        Binding(
            get: { isCustomAngle ? .custom : Direction(angle: angle) },
            set: { choice in
                isCustomAngle = choice == .custom
                if let angle = choice.angle { setAngle(angle) }
            })
    }

    private func setAngle(_ angle: Double) {
        pendingAngle = LoadValue.normalized(angle)
        if !force.isZero { set(LoadValue(magnitude: force.magnitude, angle: angle)) }
    }

    private func set(_ value: LoadValue) {
        editor.setLoad(fx: value.fx, fy: value.fy, m: load.m, at: load.node)
    }

    /// 永遠顯示另一種寫法，方便和手算對照。
    private var summary: String {
        if mode == .components {
            let size = ValueFormatter.string(force.magnitude, unit: "kN")
            return force.isZero ? String(localized: "合力 0 kN") : String(localized: "合力 \(size)，方向 \(ValueFormatter.string(force.angle))°")
        }
        let fy = "Fy = \(ValueFormatter.string(load.fy, unit: "kN"))"
        return isBeam ? fy : "Fx = \(ValueFormatter.string(load.fx, unit: "kN")), \(fy)"
    }
}

// MARK: - 桿件

private struct MemberInspector: View {
    let editor: EditorState
    let member: Member

    private var isTruss: Bool { editor.kind == .truss }

    var body: some View {
        let model = editor.model
        Form {
            Section {
                NumberField(
                    title: "彈性模數 E", unit: "GPa", value: member.elasticModulus, identifier: "field-member-e",
                    validate: FieldRule.positive("E")
                ) {
                    editor.updateMember(member.id, elasticModulus: $0)
                }
                if isTruss {
                    NumberField(
                        title: "斷面積 A", unit: "cm²", value: member.area, identifier: "field-member-a", validate: FieldRule.positive("A")
                    ) {
                        editor.updateMember(member.id, area: $0)
                    }
                } else {
                    NumberField(
                        title: "慣性矩 I", unit: "cm⁴", value: member.inertia, identifier: "field-member-i", validate: FieldRule.positive("I")
                    ) {
                        editor.updateMember(member.id, inertia: $0)
                    }
                }
            } footer: {
                if !isTruss { Text("要合併兩個梁段，請刪除它們之間的節點。") }
            }
            if model.members.count > 1 {
                Section {
                    Button(isTruss ? "套用到所有桿件" : "套用到所有梁段") { editor.applyPropertiesToAll(from: member.id) }
                        .accessibilityIdentifier("button-apply-to-all")
                }
            }
            Section {
                LabeledContent("連接") {
                    Text("節點 \(model.displayNumber(ofNode: member.start) ?? 0) – 節點 \(model.displayNumber(ofNode: member.end) ?? 0)")
                }
                .accessibilityIdentifier("label-member-ends")
                LabeledContent("長度", value: ValueFormatter.string(model.length(of: member) ?? 0, unit: "m"))
                    .accessibilityIdentifier("label-member-length")
                if isTruss, let angle { LabeledContent("角度", value: "\(ValueFormatter.string(angle))°") }
            }
        }
    }

    /// 與 +x 軸的夾角，0 到 180 度，方便對照題目圖。
    private var angle: Double? {
        guard let a = editor.model.node(id: member.start), let b = editor.model.node(id: member.end) else { return nil }
        let degrees = LoadValue.normalized(atan2(b.y - a.y, b.x - a.x) * 180 / .pi)
        return degrees >= 180 ? degrees - 180 : degrees
    }
}

// MARK: - 模型檢查

struct ModelCheckView: View {
    let editor: EditorState

    var body: some View {
        List {
            Section {
                StatusPill.label(for: editor).accessibilityIdentifier("model-check-status")
            }
            if !editor.issues.isEmpty { Section { IssueRows(editor: editor, issues: editor.issues) } }
        }
    }
}

struct IssueRows: View {
    let editor: EditorState
    let issues: [DisplayIssue]

    var body: some View {
        ForEach(Array(issues.enumerated()), id: \.element.id) { index, issue in
            Button {
                editor.resolve(issue)
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: issue.title).foregroundStyle(Color.primary)
                        Text(verbatim: issue.detail).font(.footnote).foregroundStyle(Color.secondary)
                    }
                } icon: {
                    Image(systemName: issue.category.symbol).foregroundStyle(issue.category.color)
                }
            }
            .accessibilityIdentifier("issue-row-\(index)")
        }
    }
}
