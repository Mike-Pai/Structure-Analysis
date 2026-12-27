import StructureKit
import SwiftUI

/// 自動蓋橋：定好格點、尺寸與材料，讓訓練好的網路把桁架蓋出來，再用 App 自己的分析檢查。
///
/// 第一版的支承固定是左端鉸支承、右端滾支承；載重是網路學過的比例，不能改。
/// 介面上的「模型」是指結構模型，所以訓練好的網路在介面上一律叫「AI」。
struct AutoDesignSheet: View {
    /// 使用者要把蓋好的橋加入模型清單。
    let onAdd: (BridgeDesign) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var session = AutoDesignSession()
    @State private var presetID = BridgePreset.all[0].id
    @State private var cellSize = 5.0
    @State private var area = 50.0
    @State private var elasticModulus = BridgeDesignRequest.defaultElasticModulus
    @State private var allowableStress = BridgeDesignRequest.defaultAllowableStress
    /// 正在輸入的欄位數。
    @State private var editingFields = 0
    /// 按下「開始蓋橋」時還有欄位在輸入：等它提交之後再開始。
    @State private var startsAfterEditing = false

    private static let topID = "auto-design-top"

    private var preset: BridgePreset { BridgePreset.preset(id: presetID) ?? BridgePreset.all[0] }

    private var request: BridgeDesignRequest {
        BridgeDesignRequest(
            preset: preset, cellSize: cellSize, area: area, elasticModulus: elasticModulus, allowableStress: allowableStress)
    }

    var body: some View {
        NavigationStack {
            // 按鈕列放在表單下面、不疊在表單上：捲到底邊的那一列會被表單切掉，不會有半行字露在按鈕列後面。
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    Form {
                        drawingSection.id(Self.topID)
                        if let design = session.design { resultSection(design) }
                        gridSection
                        propertiesSection
                        conditionsSection
                    }
                    .accessibilityIdentifier("auto-design-form")
                    // 和檢視器一樣：點進欄位時全選，直接打新數字就能取代。等系統放好游標之後再全選。
                    .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
                        let field = note.object as? UITextField
                        Task { field?.selectAll(nil) }
                    }
                    // 蓋好之後回到最上面，圖和結論才看得到。對齊底邊會超出內容的頂端，系統會停在最上面原本的位置；
                    // 對齊頂邊的話，圖會貼到標題列下面。
                    .onChange(of: session.design) { _, design in
                        if design != nil { withAnimation { proxy.scrollTo(Self.topID, anchor: .bottom) } }
                    }
                }
                runBar
            }
            .navigationTitle("自動蓋橋")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.accessibilityIdentifier("auto-design-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("加入模型") {
                        if let design = session.design { onAdd(design) }
                    }
                    .disabled(session.design == nil)
                    .accessibilityIdentifier("auto-design-add")
                }
            }
            // 條件一改，前一次的結果就不是這組條件的了。
            .onChange(of: request) { _, request in
                if session.request != request { session.reset() }
            }
        }
        .accessibilityIdentifier("auto-design-sheet")
    }

    // MARK: 圖與結論

    private var drawingSection: some View {
        Section {
            ModelDrawing(model: session.design?.model ?? AutoDesignText.outline(request), options: AutoDesignText.drawing, padding: 34)
                .frame(height: 210)
                .frame(maxWidth: .infinity)
            if let design = session.design { verdict(design.check) }
        } footer: {
            if session.design == nil {
                Text("圓圈是可以放節點的位置。AI 會在相鄰的節點之間一支一支放桿件，橋一合格就停。")
            }
        }
    }

    /// 結論。綠色和紅色只用在圖示：系統的綠、紅配白底對比不夠，文字用一般的顏色才看得清楚。
    private func verdict(_ check: BridgeCheck) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: check.passed ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(check.passed ? .green : .red)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(check.passed ? "通過檢查" : "沒有通過檢查").font(.headline)
                if !check.passed {
                    Text(verbatim: AutoDesignText.reason(check.status))
                    Text("AI 在這組條件下蓋不出合格的橋。你還是可以把它加入模型，自己修改後再計算。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(check.passed ? "auto-design-pass" : "auto-design-fail")
    }

    private func resultSection(_ design: BridgeDesign) -> some View {
        Section {
            if let evaluation = design.check.evaluation {
                LabeledContent("最大應力") {
                    Text("\(ValueFormatter.string(evaluation.maxStress)) MPa，容許值的 \(AutoDesignText.percent(evaluation.utilization))")
                        .multilineTextAlignment(.trailing)
                }
                .accessibilityIdentifier("auto-design-stress-result")
                LabeledContent("橋面最大撓度") {
                    Text(
                        "\(ValueFormatter.string(evaluation.deflection * 1000)) mm，限制的 \(AutoDesignText.percent(evaluation.deflectionUtilization))"
                    )
                    .multilineTextAlignment(.trailing)
                }
                .accessibilityIdentifier("auto-design-deflection-result")
            }
            LabeledContent("桿件數") { Text("\(design.check.memberCount) 支") }
                .accessibilityIdentifier("auto-design-members-result")
            LabeledContent("桿件總長", value: "\(ValueFormatter.string(design.check.totalLength)) m")
            LabeledContent("鋼重", value: "\(ValueFormatter.string(design.check.steelMass)) t")
        } header: {
            Text("檢查結果")
        } footer: {
            Text("這是用這個 App 的分析重新算的，條件是下面的載重、容許應力和撓度限制。沒有檢查受壓桿件的挫屈，也沒有算自重和移動載重。鋼重用密度 7.85 t/m³ 算，不含接頭。")
        }
    }

    // MARK: 條件

    private var gridSection: some View {
        Section {
            Picker("格點", selection: $presetID) {
                ForEach(BridgePreset.all) { preset in
                    Text(verbatim: AutoDesignText.title(preset)).tag(preset.id)
                }
            }
            .accessibilityIdentifier("auto-design-preset")
        } footer: {
            Text(
                preset.isTrained
                    ? "AI 在這種格點上訓練過。"
                    : "AI 沒有在這種格點上訓練過，只在訓練完之後考過一次，那一次蓋出來的橋合格。"
            )
        }
    }

    private var propertiesSection: some View {
        Section {
            NumberField(
                title: "每格邊長", unit: "m", value: cellSize, identifier: "auto-design-cell",
                validate: AutoDesignText.rule(String(localized: "邊長"), limit: 1000), editingChanged: editingChanged
            ) { cellSize = $0 }
            NumberField(
                title: "斷面積 A", unit: "cm²", value: area, identifier: "auto-design-area",
                validate: AutoDesignText.rule("A", limit: 1e6), editingChanged: editingChanged
            ) { area = $0 }
            NumberField(
                title: "彈性模數 E", unit: "GPa", value: elasticModulus, identifier: "auto-design-modulus",
                validate: AutoDesignText.rule("E", limit: 1e6), editingChanged: editingChanged
            ) { elasticModulus = $0 }
            NumberField(
                title: "容許應力", unit: "MPa", value: allowableStress, identifier: "auto-design-stress",
                validate: AutoDesignText.rule(String(localized: "容許應力"), limit: 1e6), editingChanged: editingChanged
            ) { allowableStress = $0 }
        } header: {
            Text("尺寸與材料")
        } footer: {
            Text("所有桿件用同一種斷面和材料；拉、壓的容許應力相同。")
        }
    }

    private var conditionsSection: some View {
        Section {
            LabeledContent("支承", value: String(localized: "左端鉸支承、右端滾支承"))
            LabeledContent("跨徑 × 高度上限") {
                Text(verbatim: "\(ValueFormatter.string(request.span)) m × \(ValueFormatter.string(request.height)) m")
            }
            .accessibilityIdentifier("auto-design-size")
            LabeledContent("載重") {
                Text("橋面 \(preset.columns - 2) 個節點，各 \(ValueFormatter.string(request.nodalLoad)) kN 向下")
                    .multilineTextAlignment(.trailing)
            }
            .accessibilityIdentifier("auto-design-load")
            LabeledContent("撓度限制") {
                Text(
                    "\(ValueFormatter.string(request.deflectionLimit * 1000)) mm（跨徑的 1/\(ValueFormatter.string(request.deflectionRatio, digits: 3))）"
                )
                .multilineTextAlignment(.trailing)
            }
            .accessibilityIdentifier("auto-design-deflection-limit")
        } header: {
            Text("固定的條件")
        } footer: {
            Text(
                "這幾項不能改。載重是桿件容許軸力（容許應力 × 斷面積）的 \(AutoDesignText.percent(preset.loadRatio))，這是 AI 在這種格點上學的比例。撓度限制由容許應力和 E 換算，用鋼的數值時大約是跨徑的 1/800。"
            )
        }
    }

    // MARK: 開始

    private var runBar: some View {
        VStack(spacing: 8) {
            if case .failed(let message) = session.phase {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("auto-design-error")
            }
            Button(action: start) {
                Group {
                    if case .running(let placed) = session.phase {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("已經放了 \(placed) 支桿件…")
                        }
                    } else {
                        Label(session.design == nil ? "開始蓋橋" : "重新蓋一次", systemImage: "wand.and.stars")
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 28)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(session.isRunning || !request.isValid)
            .accessibilityIdentifier("auto-design-run")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color(uiColor: .systemGroupedBackground))
        .overlay(alignment: .top) { Divider() }
    }

    private func start() {
        guard editingFields > 0 else { return run() }
        // 還在輸入的欄位要先提交，橋才會照畫面上的數字蓋：收起鍵盤，等欄位提交之後再開始。
        startsAfterEditing = true
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func editingChanged(_ isEditing: Bool) {
        editingFields = max(0, editingFields + (isEditing ? 1 : -1))
        if editingFields == 0, startsAfterEditing {
            startsAfterEditing = false
            run()
        }
    }

    private func run() {
        guard request.isValid else { return }
        session.run(request, policy: LaunchOptions.current.usesIndexOrderPolicy ? .indexOrder : .trained)
    }
}

/// 一次自動蓋橋的進度與結果。
@Observable
final class AutoDesignSession {
    enum Phase: Equatable {
        case idle
        case running(placed: Int)
        case finished(BridgeDesign)
        case failed(String)
    }

    private(set) var phase = Phase.idle
    /// 進行中或已經完成的那一次用的條件。
    private(set) var request: BridgeDesignRequest?
    /// 每開始或重設一次就加一，用來丟掉舊的那一次回報的進度和結果。
    private var generation = 0

    /// 蓋好的橋；還沒蓋好時為 `nil`。
    var design: BridgeDesign? {
        if case .finished(let design) = phase { design } else { nil }
    }

    var isRunning: Bool {
        if case .running = phase { true } else { false }
    }

    func reset() {
        generation += 1
        request = nil
        phase = .idle
    }

    func run(_ request: BridgeDesignRequest, policy: AutoDesignRunner.PolicyKind = .trained) {
        generation += 1
        let current = generation
        self.request = request
        phase = .running(placed: 0)
        Task {
            let outcome = await AutoDesignRunner.run(request, policy: policy) { [weak self] placed in
                Task { @MainActor in self?.report(placed, generation: current) }
            }
            guard current == generation else { return }
            switch outcome {
            case .success(let design): phase = .finished(design)
            case .failure(.modelUnavailable): phase = .failed(String(localized: "AI 載入失敗，沒辦法蓋橋。"))
            case .failure(.designFailed): phase = .failed(String(localized: "蓋橋的過程出錯了，請再試一次。"))
            }
        }
    }

    private func report(_ placed: Int, generation: Int) {
        guard generation == self.generation, case .running = phase else { return }
        phase = .running(placed: placed)
    }
}

/// 在背景執行模型，不卡住畫面。
nonisolated enum AutoDesignRunner {
    /// 用哪一個模型決定下一支桿件。
    enum PolicyKind: Sendable {
        /// 訓練好的網路（Core ML）。
        case trained
        /// 測試用的替身：不看橋的狀態，照編號一支一支放。
        /// 在 6 × 3 格會放到沒有桿件可以放、應力還是超過，用來測試「沒有通過檢查」的畫面。
        case indexOrder
    }

    enum Failure: Error {
        /// Core ML 模型載不進來。
        case modelUnavailable
        /// 蓋的過程出錯（條件無效，或模型的輸出不對）。
        case designFailed
    }

    private struct IndexOrderPolicy: BridgePolicy {
        func scores(for observation: BridgeObservation) throws -> [Float] {
            observation.grid.candidates.indices.map { -Float($0) }
        }
    }

    static func run(
        _ request: BridgeDesignRequest,
        policy kind: PolicyKind = .trained,
        progress: @escaping @Sendable (Int) -> Void
    ) async -> Result<BridgeDesign, Failure> {
        await Task.detached(priority: .userInitiated) {
            let policy: any BridgePolicy
            switch kind {
            case .trained:
                guard let trained = try? CoreMLBridgePolicy() else { return .failure(.modelUnavailable) }
                policy = trained
            case .indexOrder:
                policy = IndexOrderPolicy()
            }
            do {
                return .success(try BridgeDesigner.design(request, policy: policy, progress: progress))
            } catch {
                return .failure(.designFailed)
            }
        }.value
    }
}

/// 自動蓋橋畫面用的文字與預覽圖。
enum AutoDesignText {
    /// 預覽圖：畫出支承和載重的箭頭，不畫格線、編號和載重的數值（數值寫在「固定的條件」裡）。
    static let drawing = RenderOptions(showsGrid: false, showsNumbers: false, showsLoadValues: false)

    /// 格點的名稱，例如「4 × 2 格」：跨度的格數 × 高度的格數。
    static func title(_ preset: BridgePreset) -> String {
        String(localized: "\(preset.panels) × \(preset.tiers) 格")
    }

    /// 加入模型清單時的名稱。
    static func modelName(_ design: BridgeDesign) -> String {
        let name = String(localized: "自動蓋橋 \(title(design.request.preset))")
        return design.check.passed ? name : String(localized: "\(name)（未通過檢查）")
    }

    static func percent(_ ratio: Double) -> String {
        ratio.formatted(.percent.precision(.fractionLength(0)))
    }

    static func reason(_ status: BridgeStatus) -> String {
        switch status {
        case .overStressed: String(localized: "有桿件的應力超過容許值。")
        case .overDeflected: String(localized: "橋面的撓度超過限制。")
        case .unstable: String(localized: "結構不穩定，算不出內力。")
        case .notConnected: String(localized: "有載重點或支承沒有接到桿件。")
        case .pass, .building: ""
        }
    }

    /// 正數，而且不超過上限。
    static func rule(_ symbol: String, limit: Double) -> (Double) -> String? {
        { value in
            if value <= 0 { return String(localized: "\(symbol) 必須大於 0") }
            return value > limit ? String(localized: "數值超出範圍") : nil
        }
    }

    /// 還沒蓋之前的示意圖：格點的節點、支承和載重，沒有桿件。
    static func outline(_ request: BridgeDesignRequest) -> StructureModel {
        let grid = request.preset.grid
        let cell = request.isValid ? request.cellSize : 1
        let nodes = (0..<grid.nodeCount).map {
            Node(id: $0 + 1, x: Double(grid.column(of: $0)) * cell, y: Double(grid.row(of: $0)) * cell)
        }
        return StructureModel(
            kind: .truss,
            nodes: nodes,
            supports: [Support(node: grid.pinNode + 1, type: .pin), Support(node: grid.rollerNode + 1, type: .rollerX)],
            loads: grid.loadedNodes.map { NodalLoad(node: $0 + 1, fy: request.isValid ? -request.nodalLoad : -1) }
        )
    }
}
