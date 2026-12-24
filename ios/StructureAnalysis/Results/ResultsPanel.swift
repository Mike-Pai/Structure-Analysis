import StructureKit
import SwiftUI

/// 結果的文字寫法。面板與拷貝共用：一律帶正負號，並附「拉／壓」。
struct ResultsText {
    let model: StructureModel
    let reactions: [Reaction]
    let members: [MemberResult]
    let displacements: [NodeDisplacement]

    init(model: StructureModel, result: AnalysisResult) {
        self.model = model
        let clean = NoiseFilter(result)
        reactions = result.reactions.map(clean.callAsFunction)
        members = result.members.map(clean.callAsFunction)
        displacements = result.displacements.map(clean.callAsFunction)
    }

    private var isTruss: Bool { model.kind == .truss }

    func number(_ value: Double, _ unit: String) -> String { ValueFormatter.string(value, unit: unit) }

    func reaction(_ reaction: Reaction) -> String {
        if isTruss { return "Rx \(number(reaction.rx, "kN")) · Ry \(number(reaction.ry, "kN"))" }
        let vertical = "Ry \(number(reaction.ry, "kN"))"
        guard model.support(at: reaction.node)?.type == .fixed else { return vertical }
        return "\(vertical) · M \(number(reaction.mz, "kN·m"))"
    }

    func displacement(_ value: NodeDisplacement) -> String {
        isTruss
            ? "ux \(number(value.ux, "m")) · uy \(number(value.uy, "m"))" : "v \(number(value.uy, "m")) · θ \(number(value.rz, "rad"))"
    }

    func axial(_ value: MemberResult) -> String {
        if value.axial == 0 { return String(localized: "0 kN（零力桿）") }
        let size = number(value.axial, "kN")
        return value.axial > 0 ? String(localized: "\(size) 拉") : String(localized: "\(size) 壓")
    }

    func details(_ value: MemberResult) -> [String] {
        if isTruss { return ["σ \(number(value.stress, "MPa")) · L \(number(value.length, "m"))"] }
        let left = "V \(number(value.shearStart, "kN")), M \(number(value.momentStart, "kN·m"))"
        let right = "V \(number(value.shearEnd, "kN")), M \(number(value.momentEnd, "kN·m"))"
        return [String(localized: "左端 \(left)"), String(localized: "右端 \(right)")]
    }

    func nodeName(_ id: Int) -> String { String(localized: "節點 \(model.displayNumber(ofNode: id) ?? id)") }

    func memberName(_ id: Int) -> String {
        let number = model.displayNumber(ofMember: id) ?? id
        return isTruss ? String(localized: "桿件 \(number)") : String(localized: "梁段 \(number)")
    }

    static var signConvention: String {
        String(localized: "向右、向上、逆時針為正；軸力以拉為正；彎矩以下緣受拉為正。")
    }

    /// Tab 分隔的純文字，貼到備忘錄或試算表都對齊。
    func tabSeparated(name: String) -> String {
        func row(_ cells: String...) -> String { cells.joined(separator: "\t") }
        func plain(_ value: Double) -> String { ValueFormatter.string(value) }
        var lines = [name, Self.signConvention, "", String(localized: "支承反力")]
        if isTruss {
            lines.append(row(String(localized: "節點"), "Rx (kN)", "Ry (kN)"))
            lines += reactions.map { row(nodeName($0.node), plain($0.rx), plain($0.ry)) }
            lines += ["", String(localized: "桿件內力"), row(String(localized: "桿件"), "N (kN)", "σ (MPa)", "L (m)")]
            lines += members.map { row(memberName($0.member), plain($0.axial), plain($0.stress), plain($0.length)) }
            lines += ["", String(localized: "節點位移"), row(String(localized: "節點"), "ux (m)", "uy (m)")]
            lines += displacements.map { row(nodeName($0.node), plain($0.ux), plain($0.uy)) }
        } else {
            lines.append(row(String(localized: "節點"), "Ry (kN)", "M (kN·m)"))
            lines += reactions.map { row(nodeName($0.node), plain($0.ry), plain($0.mz)) }
            lines += ["", String(localized: "梁段內力"), row(String(localized: "梁段"), "V₁ (kN)", "M₁ (kN·m)", "V₂ (kN)", "M₂ (kN·m)")]
            lines += members.map {
                row(memberName($0.member), plain($0.shearStart), plain($0.momentStart), plain($0.shearEnd), plain($0.momentEnd))
            }
            lines += ["", String(localized: "節點位移"), row(String(localized: "節點"), "v (m)", "θ (rad)")]
            lines += displacements.map { row(nodeName($0.node), plain($0.uy), plain($0.rz)) }
        }
        return lines.joined(separator: "\n")
    }
}

struct ResultsPanel: View {
    @Bindable var editor: EditorState
    let name: String
    @State private var copied = 0

    var body: some View {
        if let result = editor.result {
            let text = ResultsText(model: editor.model, result: result)
            List {
                selectionSection(text)
                if !editor.issues.isEmpty { Section { IssueRows(editor: editor, issues: editor.issues) } }
                if DeformationScale.exceedsSmallDisplacement(for: editor.model, result: result) {
                    Section {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("位移太大，結果只能參考").font(.headline)
                                Text("最大位移超過結構尺寸的 1/20，不符合小變形假設。檢查 E、A、I 與外力的單位和大小。")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("results-large-displacement")
                    }
                }
                if editor.kind == .beam {
                    Section("內力與變形圖") { BeamCharts(editor: editor, data: BeamChartData(result)) }
                }
                Section("支承反力") {
                    ForEach(text.reactions) { reaction in
                        row(
                            .node(reaction.node), title: text.nodeName(reaction.node), value: text.reaction(reaction),
                            identifier: "results-reaction-\(reaction.node)")
                    }
                }
                Section(editor.kind == .truss ? "桿件內力" : "梁段內力") {
                    ForEach(text.members) { member in
                        row(
                            .member(member.member), title: text.memberName(member.member),
                            value: editor.kind == .truss ? text.axial(member) : nil, details: text.details(member),
                            identifier: "results-member-\(member.member)")
                    }
                }
                Section("節點位移") {
                    ForEach(text.displacements) { value in
                        row(
                            .node(value.node), title: text.nodeName(value.node), value: text.displacement(value),
                            identifier: "results-displacement-\(value.node)")
                    }
                }
                displaySection(result)
                Section {
                    Button("拷貝全部結果", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = text.tabSeparated(name: name)
                        copied += 1
                        AccessibilityNotification.Announcement(String(localized: "已拷貝")).post()
                    }
                    .sensoryFeedback(.success, trigger: copied)
                    .accessibilityIdentifier("button-copy-results")
                } footer: {
                    Text(verbatim: ResultsText.signConvention)
                }
            }
            .contentMargins(.top, 12, for: .scrollContent)
            .listSectionSpacing(.compact)
            .accessibilityIdentifier("results-panel")
        } else {
            ModelCheckView(editor: editor)
        }
    }

    private func selectionSection(_ text: ResultsText) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                switch editor.selection {
                case .node(let id):
                    Text(verbatim: text.nodeName(id)).font(.headline)
                    if let displacement = text.displacements.first(where: { $0.node == id }) {
                        if let reaction = text.reactions.first(where: { $0.node == id }) { Text("反力　\(text.reaction(reaction))") }
                        Text("位移　\(text.displacement(displacement))")
                    } else {
                        Text("這個節點沒有連到桿件，不參與計算。")
                    }
                case .member(let id):
                    Text(verbatim: text.memberName(id)).font(.headline)
                    if let member = text.members.first(where: { $0.member == id }) {
                        if editor.kind == .truss { Text("軸力　\(text.axial(member))") }
                        ForEach(text.details(member), id: \.self) { Text(verbatim: $0) }
                    }
                case nil:
                    Text("點一下節點或桿件查看數值").foregroundStyle(.secondary)
                }
            }
            .monospacedDigit()
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("results-selected")
        }
    }

    private func row(_ target: Selection, title: String, value: String?, details: [String] = [], identifier: String) -> some View {
        Button {
            editor.selection = target
            editor.revealSelection()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                LabeledContent {
                    if let value { Text(verbatim: value).monospacedDigit() }
                } label: {
                    Text(verbatim: title).foregroundStyle(Color.primary)
                }
                ForEach(details, id: \.self) { Text(verbatim: $0).font(.footnote.monospacedDigit()).foregroundStyle(Color.secondary) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowBackground(editor.selection == target ? Color.accentColor.opacity(0.15) : nil)
        .contextMenu {
            Button("拷貝", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = ([title, value].compactMap { $0 } + details).joined(separator: "\t")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(editor.selection == target ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(identifier)
    }

    private func displaySection(_ result: AnalysisResult) -> some View {
        Section {
            Toggle("反力", isOn: $editor.showsReactions).accessibilityIdentifier("toggle-show-reactions")
            if editor.kind == .truss {
                Toggle("桿件內力", isOn: $editor.showsForces).accessibilityIdentifier("toggle-show-forces")
            }
            Toggle("變形圖", isOn: $editor.showsDeformed)
                .disabled(result.maxAbsDisplacement == 0)
                .accessibilityIdentifier("toggle-show-deformed")
            Picker("變形倍率", selection: $editor.fixedDeformationScale) {
                Text("自動").tag(Double?.none)
                ForEach(DeformationScale.choices, id: \.self) { Text(verbatim: "×\(Int($0))").tag(Double?.some($0)) }
            }
            .disabled(result.maxAbsDisplacement == 0 || !editor.showsDeformed)
            .accessibilityIdentifier("picker-deform-scale")
        } header: {
            Text("顯示")
        } footer: {
            if result.maxAbsDisplacement == 0 { Text("位移全部是 0") }
        }
    }
}

/// 交作業與列印用的圖片：固定淺色白底，附圖例與正負號說明。
struct ResultsImage: View {
    let editor: EditorState
    let result: AnalysisResult
    let name: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: name).font(.title2.bold())
            ModelDrawing(model: editor.model, options: options, padding: 96).frame(height: editor.kind == .truss ? 420 : 260)
            CanvasLegend(editor: editor).font(.caption)
            if editor.kind == .beam { BeamCharts(editor: editor, data: BeamChartData(result), isStatic: true) }
            Text(verbatim: ResultsText.signConvention).font(.caption).foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 600)
        .background(.white)
        .environment(\.colorScheme, .light)
    }

    private var options: RenderOptions {
        RenderOptions(
            showsGrid: false, result: result, showsReactions: editor.showsReactions, showsForces: editor.showsForces,
            showsDeformed: editor.showsDeformed, deformationScale: editor.deformationScale)
    }

    static func renderer(editor: EditorState, result: AnalysisResult, name: String) -> ImageRenderer<ResultsImage> {
        let renderer = ImageRenderer(content: ResultsImage(editor: editor, result: result, name: name))
        renderer.scale = 2
        return renderer
    }

    static func render(editor: EditorState, name: String) -> Image? {
        editor.result.flatMap { renderer(editor: editor, result: $0, name: name).uiImage }.map(Image.init(uiImage:))
    }
}
