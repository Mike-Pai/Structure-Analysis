import Charts
import StructureKit
import SwiftUI

/// 圖例；線條樣本和畫布同色同線型，變形倍率永遠寫出來，避免被當成真實比例。
struct CanvasLegend: View {
    let editor: EditorState

    var body: some View {
        // 英文或放大字級時一行放不下，換行而不是在字中間斷開。
        FlowLayout {
            Text(verbatim: editor.kind == .truss ? "kN" : "kN、kN·m")
            if editor.kind == .truss, editor.showsForces {
                sample("拉", color: CanvasRenderer.tension, dash: [])
                sample("壓", color: CanvasRenderer.compression, dash: [6, 3])
                sample("零力", color: .secondary, dash: [1, 4])
            }
            if editor.showsDeformed, editor.result?.maxAbsDisplacement ?? 0 > 0 {
                Text("變形 ×\(ValueFormatter.string(editor.deformationScale))")
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("canvas-legend")
    }

    private func sample(_ title: LocalizedStringKey, color: Color, dash: [CGFloat]) -> some View {
        HStack(spacing: 4) {
            Path { $0.addLines([CGPoint(x: 0, y: 2), CGPoint(x: 18, y: 2)]) }
                .stroke(color, style: StrokeStyle(lineWidth: 3, dash: dash))
                .frame(width: 18, height: 4)
                .accessibilityHidden(true)
            Text(title)
        }
    }
}

struct ResultsUnavailableCard: View {
    let editor: EditorState

    var body: some View {
        VStack(spacing: 8) {
            Text("還不能計算").font(.headline)
            if let issue = editor.issues.first {
                Text(verbatim: issue.title).font(.subheadline.weight(.medium))
                Text(verbatim: issue.detail).font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("模型是空的。先加入節點和桿件。").font(.footnote).foregroundStyle(.secondary)
            }
            Button("顯示問題") { editor.showModelCheck() }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("button-show-issues")
                .padding(.top, 4)
        }
        .multilineTextAlignment(.center)
        .padding(20)
        .frame(maxWidth: 320)
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
        .padding()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("results-unavailable")
    }
}

/// 梁的一種曲線。順序是由載重一路積分的順序。
enum BeamQuantity: CaseIterable, Identifiable {
    case shear, moment, rotation, deflection

    var id: Self { self }

    var title: String {
        switch self {
        case .shear: String(localized: "剪力 V (kN)")
        case .moment: String(localized: "彎矩 M (kN·m)")
        case .rotation: String(localized: "轉角 θ (rad)")
        case .deflection: String(localized: "位移 v (m)")
        }
    }

    var symbol: String {
        switch self {
        case .shear: "V"
        case .moment: "M"
        case .rotation: "θ"
        case .deflection: "v"
        }
    }

    var unit: String {
        switch self {
        case .shear: "kN"
        case .moment: "kN·m"
        case .rotation: "rad"
        case .deflection: "m"
        }
    }

    var identifier: String {
        switch self {
        case .shear: "chart-shear"
        case .moment: "chart-moment"
        case .rotation: "chart-rotation"
        case .deflection: "chart-deflection"
        }
    }

    func value(_ sample: BeamSample) -> Double {
        switch self {
        case .shear: sample.shear
        case .moment: sample.moment
        case .rotation: sample.rotation
        case .deflection: sample.deflection
        }
    }
}

struct BeamChartData {
    let samples: [BeamSample]

    init(_ result: AnalysisResult, samplesPerMember: Int = 61) {
        samples = result.beamSamples(samplesPerMember: samplesPerMember).map(NoiseFilter(result).callAsFunction)
    }

    /// 絕對值最大的取樣點；相同時取 x 最小的。
    func peak(_ quantity: BeamQuantity) -> BeamSample? {
        let largest = samples.map { abs(quantity.value($0)) }.max() ?? 0
        return samples.first { abs(quantity.value($0)) >= largest * (1 - 1e-9) }
    }

    /// 線性內插；剛好在節點上時取右側的值，梁右端取左側。
    func value(_ quantity: BeamQuantity, at x: Double) -> Double? {
        guard let first = samples.first, let last = samples.last, x >= first.x, x <= last.x else { return nil }
        guard let left = samples.lastIndex(where: { $0.x <= x }) else { return nil }
        guard left + 1 < samples.count else { return quantity.value(last) }
        let (a, b) = (samples[left], samples[left + 1])
        guard b.x > a.x else { return quantity.value(a) }
        let t = (x - a.x) / (b.x - a.x)
        return quantity.value(a) * (1 - t) + quantity.value(b) * t
    }
}

struct BeamCharts: View {
    @Bindable var editor: EditorState
    let data: BeamChartData
    var isStatic = false

    var body: some View {
        if !isStatic {
            Text(verbatim: readout)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(editor.cursorX == nil ? .secondary : .primary)
                .accessibilityIdentifier("chart-readout")
        }
        ForEach(BeamQuantity.allCases) { quantity in
            BeamChart(
                quantity: quantity, data: data, nodes: editor.model.nodes.map(\.x), cursorX: isStatic ? .constant(nil) : $editor.cursorX)
        }
    }

    private var readout: String {
        guard let x = editor.cursorX else { return String(localized: "在圖上拖曳，查看任一位置的數值") }
        let values = BeamQuantity.allCases.compactMap { quantity in
            data.value(quantity, at: x).map { "\(quantity.symbol) \(ValueFormatter.string($0, unit: quantity.unit))" }
        }
        return (["x = \(ValueFormatter.string(x, unit: "m"))"] + values).joined(separator: " · ")
    }
}

private struct BeamChart: View {
    let quantity: BeamQuantity
    let data: BeamChartData
    let nodes: [Double]
    @Binding var cursorX: Double?

    var body: some View {
        let peak = data.peak(quantity)
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: quantity.title).font(.subheadline.weight(.semibold))
            Text(verbatim: summary(peak)).font(.caption).foregroundStyle(.secondary)
            if quantity == .moment { Text("正值：下緣受拉").font(.caption).foregroundStyle(.secondary) }
            Chart {
                ForEach(Array(data.samples.enumerated()), id: \.offset) { _, sample in
                    AreaMark(x: .value("x", sample.x), yStart: .value("0", 0), yEnd: .value(quantity.symbol, quantity.value(sample)))
                        .foregroundStyle(.tint.opacity(0.15))
                    LineMark(x: .value("x", sample.x), y: .value(quantity.symbol, quantity.value(sample)))
                        .lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
                        .foregroundStyle(.tint)
                }
                RuleMark(y: .value("0", 0)).foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1))
                if let peak, quantity.value(peak) != 0 {
                    PointMark(x: .value("x", peak.x), y: .value(quantity.symbol, quantity.value(peak))).symbolSize(40).foregroundStyle(
                        .tint)
                }
                if let cursorX { RuleMark(x: .value("x", cursorX)).foregroundStyle(.tint) }
            }
            .chartXScale(domain: (nodes.first ?? 0)...max(nodes.last ?? 1, (nodes.first ?? 0) + 1e-6), range: .plotDimension(padding: 14))
            .chartXAxis {
                AxisMarks(values: nodes) { value in
                    AxisGridLine()
                    AxisValueLabel(anchor: .top, collisionResolution: .greedy) {
                        if let x = value.as(Double.self) { Text(verbatim: ValueFormatter.string(x)) }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine()
                    AxisValueLabel { if let y = value.as(Double.self) { Text(verbatim: ValueFormatter.string(y, digits: 3)) } }
                }
            }
            .chartXSelection(value: $cursorX)
            .frame(height: 140)
            // 逐段朗讀曲線沒有幫助；直接念標題與最大值，各點數值在下面的表格。
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: quantity.title))
            .accessibilityValue(Text(verbatim: summary(peak)))
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(quantity.identifier)
    }

    private func summary(_ peak: BeamSample?) -> String {
        guard let peak, quantity.value(peak) != 0 else { return String(localized: "全部是 0") }
        return String(
            localized: "絕對值最大 \(ValueFormatter.string(quantity.value(peak), unit: quantity.unit))，在 x = \(ValueFormatter.string(peak.x)) m")
    }
}
