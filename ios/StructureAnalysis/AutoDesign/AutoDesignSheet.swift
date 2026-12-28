import StructureKit
import SwiftUI

/// 自動蓋橋：定好格點、尺寸與材料，讓訓練好的網路把桁架蓋出來，再用 App 自己的分析檢查。
///
/// 網路算一座橋不到一秒，所以算完之後照它放的順序一支一支畫出來，讓人看得到過程；可以跳過。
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

    /// 正在播放過程的那座橋，和已經畫出來的支數。
    private var playing: (design: BridgeDesign, shown: Int)? {
        if case .playing(let design, let shown) = session.phase { (design, shown) } else { nil }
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
                    // 一開始蓋就回到最上面，才看得到過程；蓋好時再回去一次，圖和結論才看得到。
                    // 對齊底邊會超出內容的頂端，系統會停在最上面原本的位置；對齊頂邊的話，圖會貼到標題列下面。
                    .onChange(of: session.isBusy) { _, isBusy in
                        if isBusy { withAnimation { proxy.scrollTo(Self.topID, anchor: .bottom) } }
                    }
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
            drawing
                .frame(height: 210)
                .frame(maxWidth: .infinity)
            if let playing { progress(playing.design, shown: playing.shown) }
            if let design = session.design { verdict(design.check) }
        } footer: {
            if session.design == nil {
                Text("圓圈是可以放節點的位置。AI 會在相鄰的節點之間一支一支放桿件，橋一合格就停。")
            }
        }
    }

    /// 還沒蓋：格點的示意圖。播放過程：示意圖加上已經放的桿件，剛放的那一支標出來。蓋好：成品。
    ///
    /// 三種圖都照整個格點的範圍取景：成品沒用到最上面幾排的時候，播完換成成品，橋才不會跳位置。
    private var drawing: ModelDrawing {
        var options = AutoDesignText.drawing
        let model: StructureModel
        let outline: StructureModel
        if let design = session.design {
            model = design.model
            outline = AutoDesignText.outline(design.request)
        } else if let playing {
            // 示意圖裡桿件的編號就是放的順序，所以剛放的那一支是第 shown 號。
            if playing.shown > 0 { options.selection = .member(playing.shown) }
            model = AutoDesignText.outline(playing.design.request, placed: playing.design.placed.prefix(playing.shown))
            outline = model
        } else {
            model = AutoDesignText.outline(request)
            outline = model
        }
        return ModelDrawing(model: model, options: options, padding: 34, frame: outline.bounds)
    }

    /// 播放過程時的進度：放到第幾支，和放完這一支之後橋的狀態。
    private func progress(_ design: BridgeDesign, shown: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("已放 \(shown)／\(design.steps.count) 支").font(.headline).monospacedDigit()
                Spacer(minLength: 12)
                if shown > 0 {
                    Text(verbatim: AutoDesignText.state(design.steps[shown - 1]))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                }
            }
            ProgressView(value: Double(shown), total: Double(design.steps.count))
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("auto-design-step")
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
            if playing != nil {
                Button {
                    session.skip()
                } label: {
                    Label("直接看結果", systemImage: "forward.end.fill").frame(maxWidth: .infinity, minHeight: 28)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .accessibilityIdentifier("auto-design-skip")
            } else {
                Button(action: start) {
                    Group {
                        if session.phase == .running {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("AI 正在算…")
                            }
                        } else {
                            Label(session.design == nil ? "開始蓋橋" : "重新蓋一次", systemImage: "wand.and.stars")
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 28)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(session.phase == .running || !request.isValid)
                .accessibilityIdentifier("auto-design-run")
            }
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
        /// AI 正在算。
        case running
        /// 算好了，正在照 AI 放的順序一支一支畫出來；`shown` 是已經畫出來的支數。
        case playing(BridgeDesign, shown: Int)
        case finished(BridgeDesign)
        case failed(String)
    }

    private(set) var phase = Phase.idle
    /// 進行中或已經完成的那一次用的條件。
    private(set) var request: BridgeDesignRequest?
    /// 每開始或重設一次就加一，用來丟掉舊的那一次的結果和播放。
    private var generation = 0
    private var playback: Task<Void, Never>?
    /// 播放的時間乘上這個倍數；測試用小的數字，不用真的等。
    private let playbackScale: Double

    init(playbackScale: Double = 1) {
        self.playbackScale = playbackScale
    }

    /// 蓋好、而且過程播完（或跳過）的橋；在那之前為 `nil`。
    var design: BridgeDesign? {
        if case .finished(let design) = phase { design } else { nil }
    }

    /// 正在算，或正在播放過程。
    var isBusy: Bool {
        switch phase {
        case .running, .playing: true
        case .idle, .finished, .failed: false
        }
    }

    func reset() {
        playback?.cancel()
        generation += 1
        request = nil
        phase = .idle
    }

    /// 開始蓋。`showsProcess` 為 `false` 時不播放過程，算好就直接顯示結果。
    func run(_ request: BridgeDesignRequest, policy: AutoDesignRunner.PolicyKind = .trained, showsProcess: Bool = true) {
        playback?.cancel()
        generation += 1
        let current = generation
        self.request = request
        phase = .running
        Task {
            let outcome = await AutoDesignRunner.run(request, policy: policy)
            guard current == generation else { return }
            switch outcome {
            case .success(let design):
                if showsProcess, !design.steps.isEmpty { play(design, generation: current) } else { phase = .finished(design) }
            case .failure(.modelUnavailable): phase = .failed(String(localized: "AI 載入失敗，沒辦法蓋橋。"))
            case .failure(.designFailed): phase = .failed(String(localized: "蓋橋的過程出錯了，請再試一次。"))
            }
        }
    }

    /// 不看剩下的過程，直接顯示結果。
    func skip() {
        guard case .playing(let design, _) = phase else { return }
        playback?.cancel()
        phase = .finished(design)
    }

    /// 播放時相鄰兩支桿件隔多久：一支最多 0.2 秒；桿件多的橋隔得短一點，整段不超過 8 秒左右。
    static func interval(for count: Int) -> Duration {
        .seconds(max(0.03, min(0.2, 8 / Double(max(count, 1)))))
    }

    /// 開始播放前先停一下：畫面這時候正在捲回最上面。
    private static let leadIn = Duration.seconds(0.5)
    /// 最後一支放上去之後停一下，再換成成品和結論。
    private static let hold = Duration.seconds(0.7)

    private func play(_ design: BridgeDesign, generation current: Int) {
        let count = design.steps.count
        let interval = Self.interval(for: count) * playbackScale
        phase = .playing(design, shown: 0)
        playback = Task { [weak self, playbackScale] in
            try? await Task.sleep(for: Self.leadIn * playbackScale)
            for shown in 1...count {
                guard let self, !Task.isCancelled, current == self.generation else { return }
                self.phase = .playing(design, shown: shown)
                try? await Task.sleep(for: shown == count ? Self.hold * playbackScale : interval)
            }
            guard let self, !Task.isCancelled, current == self.generation else { return }
            self.phase = .finished(design)
        }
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

    static func run(_ request: BridgeDesignRequest, policy kind: PolicyKind = .trained) async -> Result<BridgeDesign, Failure> {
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
                return .success(try BridgeDesigner.design(request, policy: policy))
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

    /// 播放過程時，放完一支之後橋的狀態。
    static func state(_ step: BridgeStep) -> String {
        guard let evaluation = step.evaluation else { return String(localized: "還不穩定") }
        switch step.status {
        case .pass: return String(localized: "合格")
        case .overStressed: return String(localized: "應力是容許值的 \(percent(evaluation.utilization))")
        default: return String(localized: "撓度是限制的 \(percent(evaluation.deflectionUtilization))")
        }
    }

    /// 正數，而且不超過上限。
    static func rule(_ symbol: String, limit: Double) -> (Double) -> String? {
        { value in
            if value <= 0 { return String(localized: "\(symbol) 必須大於 0") }
            return value > limit ? String(localized: "數值超出範圍") : nil
        }
    }

    /// 示意圖：格點上每一個可以放節點的位置、支承和載重，加上 `placed` 這幾根候選桿件。
    ///
    /// `placed` 是空的就是還沒蓋之前的樣子；播放過程時傳已經放的那幾根，桿件的編號是放的順序（從 1 開始）。
    static func outline(_ request: BridgeDesignRequest, placed: some Sequence<Int> = EmptyCollection()) -> StructureModel {
        let grid = request.preset.grid
        let cell = request.isValid ? request.cellSize : 1
        let nodes = (0..<grid.nodeCount).map {
            Node(id: $0 + 1, x: Double(grid.column(of: $0)) * cell, y: Double(grid.row(of: $0)) * cell)
        }
        let members = placed.enumerated().map { order, index in
            let candidate = grid.candidates[index]
            return Member(
                id: order + 1, start: candidate.start + 1, end: candidate.end + 1,
                elasticModulus: request.elasticModulus, area: request.area)
        }
        return StructureModel(
            kind: .truss,
            nodes: nodes,
            members: members,
            supports: [Support(node: grid.pinNode + 1, type: .pin), Support(node: grid.rollerNode + 1, type: .rollerX)],
            loads: grid.loadedNodes.map { NodalLoad(node: $0 + 1, fy: request.isValid ? -request.nodalLoad : -1) }
        )
    }
}
