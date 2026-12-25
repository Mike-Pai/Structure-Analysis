import StructureKit
import SwiftUI

/// 畫布左上角的狀態：問題、下一步、提醒或可以計算。
struct StatusPill: View {
    let editor: EditorState

    var body: some View {
        Button {
            editor.showModelCheck()
        } label: {
            Self.label(for: editor)
                .font(.footnote.weight(.medium))
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(.regularMaterial, in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("status-pill")
    }

    static func label(for editor: EditorState) -> some View {
        let category = editor.issues.first?.category
        return Label {
            Text(verbatim: text(for: editor))
        } icon: {
            Image(systemName: category?.symbol ?? "checkmark.circle.fill").foregroundStyle(category?.color ?? .green)
        }
    }

    static func text(for editor: EditorState) -> String {
        if editor.model.nodes.isEmpty { return String(localized: "空的模型") }
        guard let first = editor.issues.first else { return String(localized: "可以計算") }
        switch first.category {
        case .problem: return String(localized: "\(editor.issues.count { $0.category == .problem }) 個問題")
        case .todo: return first.nextStep ?? first.title
        case .warning: return String(localized: "可以計算 · \(editor.issues.count) 個提醒")
        }
    }
}

/// 編輯狀態畫布下方的三列：工具選項、提示、工具盤。
struct EditingControls: View {
    @Bindable var editor: EditorState
    let onEnterCoordinates: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            options
            Text(verbatim: editor.hint)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("hint-bar")
            HStack(spacing: 4) {
                ForEach(Array(EditorTool.tools(for: editor.kind).enumerated()), id: \.element) { index, tool in
                    ToolButton(tool: tool, isSelected: editor.tool == tool) {
                        UIApplication.shared.performUnlessModal { editor.tool = tool }
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                }
            }
            .padding(4)
            .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 16))
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity)
        .background(Color(uiColor: .systemBackground))
    }

    @ViewBuilder private var options: some View {
        switch editor.tool {
        case .node:
            Button("輸入座標…", action: onEnterCoordinates)
                .frame(minHeight: 44)
                .accessibilityIdentifier("button-node-by-coordinates")
        case .support:
            Picker("支承種類", selection: $editor.supportChoice) {
                Text("鉸支承").tag(SupportType?.some(.pin))
                if editor.kind == .truss {
                    Text("滾支承 ↔\u{FE0E}").tag(SupportType?.some(.rollerX))
                    Text("滾支承 ↕\u{FE0E}").tag(SupportType?.some(.rollerY))
                } else {
                    Text("滾支承").tag(SupportType?.some(.rollerX))
                    Text("固定端").tag(SupportType?.some(.fixed))
                }
                Text("移除").tag(SupportType?.none)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("picker-support-type")
        case .load where editor.kind == .beam:
            Picker("載重種類", selection: $editor.loadKind) {
                Text("力").tag(LoadKind.force)
                Text("彎矩").tag(LoadKind.moment)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("picker-load-kind")
        default: EmptyView()
        }
    }
}

private struct ToolButton: View {
    let tool: EditorTool
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                ToolGlyph(tool: tool).frame(width: 28, height: 24)
                Text(tool.title).font(.caption.weight(isSelected ? .bold : .regular)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .background(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 12))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(tool.title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(tool.identifier)
        .accessibilityShowsLargeContentViewer {
            Text(tool.title)
        }
    }
}

/// 工具圖示沿用課本的畫法，與畫布同一套符號。
struct ToolGlyph: View {
    let tool: EditorTool

    var body: some View {
        if tool == .select {
            Image(systemName: "hand.point.up.left").font(.title3)
        } else {
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                func dot(_ point: CGPoint, _ radius: Double) {
                    context.fill(
                        Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius)),
                        with: .foreground)
                }
                let style = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                switch tool {
                case .node: dot(center, 5)
                case .member:
                    let a = CGPoint(x: 5, y: size.height - 5)
                    let b = CGPoint(x: size.width - 5, y: 5)
                    context.stroke(Path { $0.addLines([a, b]) }, with: .foreground, style: style)
                    dot(a, 3.5)
                    dot(b, 3.5)
                case .support:
                    let symbol = SymbolPaths.support(.pin)
                    let transform = CGAffineTransform(translationX: center.x, y: 1).scaledBy(x: 0.82, y: 0.82)
                    context.stroke(symbol.stroke.applying(transform), with: .foreground, lineWidth: 1.7)
                default:
                    context.stroke(
                        SymbolPaths.arrow(from: CGPoint(x: center.x, y: 2), to: CGPoint(x: center.x, y: size.height - 2), head: 8),
                        with: .foreground, style: style)
                }
            }
        }
    }
}

/// 不靠手勢新增節點的路徑。
struct AddNodeSheet: View {
    let editor: EditorState
    @Environment(\.dismiss) private var dismiss
    @State private var x = ""
    @State private var y = ""
    @State private var error: String?
    @FocusState private var focus: Int?

    private var values: (Double, Double)? {
        guard let x = ValueFormatter.parse(x), FieldRule.coordinate(x) == nil else { return nil }
        if editor.kind == .beam { return (x, 0) }
        guard let y = ValueFormatter.parse(y), FieldRule.coordinate(y) == nil else { return nil }
        return (x, y)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    field("x", text: $x, tag: 0, identifier: "add-node-x")
                    if editor.kind == .truss { field("y", text: $y, tag: 1, identifier: "add-node-y") }
                } footer: {
                    if let error {
                        Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red).accessibilityIdentifier("add-node-error")
                    }
                }
            }
            .navigationTitle("加入節點")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.accessibilityIdentifier("add-node-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("加入", action: add).disabled(values == nil).accessibilityIdentifier("add-node-confirm")
                }
            }
        }
        .presentationDetents([.medium])
        .onAppear { focus = 0 }
    }

    private func field(_ title: String, text: Binding<String>, tag: Int, identifier: String) -> some View {
        LabeledContent {
            HStack {
                TextField("0", text: text)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.numbersAndPunctuation)
                    .submitLabel(tag == 0 && editor.kind == .truss ? .next : .done)
                    .focused($focus, equals: tag)
                    .onSubmit { if tag == 0, editor.kind == .truss { focus = 1 } else { add() } }
                    .onChange(of: text.wrappedValue) { error = nil }
                    .accessibilityLabel(Text(verbatim: title))
                    .accessibilityIdentifier(identifier)
                Text(verbatim: "m").foregroundStyle(.secondary)
            }
        } label: {
            Text(verbatim: title)
        }
    }

    private func add() {
        guard let (x, y) = values else { return }
        error = editor.addNode(x: x, y: y)
        if error == nil {
            editor.viewport.reveal(x: x, y: y)
            dismiss()
        }
    }
}
