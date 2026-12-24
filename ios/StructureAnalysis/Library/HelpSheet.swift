import StructureKit
import SwiftUI

struct HelpSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("長度、位移", value: "m")
                    LabeledContent("力", value: "kN")
                    LabeledContent("彎矩", value: "kN·m")
                    LabeledContent("彈性模數 E", value: "GPa")
                    LabeledContent("斷面積 A", value: "cm²")
                    LabeledContent("慣性矩 I", value: "cm⁴")
                    LabeledContent("轉角", value: "rad")
                    LabeledContent("應力", value: "MPa")
                } header: {
                    Text("單位")
                } footer: {
                    Text("單位固定，不能切換。")
                }
                Section("正負號") {
                    Text("x 向右、y 向上為正。")
                    Text("彎矩載重與轉角以逆時針為正。")
                    Text("桿件軸力以拉為正，壓為負。")
                    Text("梁的彎矩以下緣受拉為正；剪力以斷面左側向上為正。")
                    Text("反力是支承作用在結構上的力。")
                }
                Section {
                    support(.pin, "鉸支承", "擋住水平與垂直移動，可以轉動。")
                    support(.rollerX, "滾支承 ↔\u{FE0E}", "可以水平滑動，只擋住垂直移動。")
                    support(.rollerY, "滾支承 ↕\u{FE0E}", "可以垂直滑動，只擋住水平移動。")
                    support(.fixed, "固定端", "擋住移動與轉動，只用在梁。")
                } header: {
                    Text("支承符號")
                }
                Section("操作") {
                    Text("單指拖曳空白處可以平移，雙指捏合可以縮放。")
                    Text("用「選取」工具點兩下空白處，會把整個結構縮放到畫面內。")
                    Text("要移動節點，先用「選取」工具點它，再拖曳。")
                    Text("需要精確座標時，用「節點」工具的「輸入座標…」，或在檢閱器修改。")
                }
            }
            .navigationTitle("說明")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("help-close")
                }
            }
        }
        .accessibilityIdentifier("help-sheet")
    }

    private func support(_ type: SupportType, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        HStack(spacing: 16) {
            Canvas { context, size in
                let symbol = SymbolPaths.support(type)
                let offset = CGAffineTransform(
                    translationX: size.width / 2 + (type == .rollerY ? 10 : 0), y: type == .rollerY ? size.height / 2 : 8)
                context.stroke(symbol.stroke.applying(offset), with: .color(.primary), lineWidth: type == .fixed ? 3 : 2)
                context.fill(Path(ellipseIn: CGRect(x: -4, y: -4, width: 8, height: 8)).applying(offset), with: .color(.primary))
            }
            .frame(width: 44, height: 44)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
