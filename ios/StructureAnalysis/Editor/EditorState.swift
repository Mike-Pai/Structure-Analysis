import StructureKit
import SwiftUI

/// 一個開啟中的模型，以及所有編輯命令。每個命令都是一步可還原的動作。
@Observable
final class EditorState {
    let kind: StructureKind
    private(set) var model: StructureModel
    private(set) var result: AnalysisResult?
    private(set) var issues: [DisplayIssue] = []

    var mode: EditorMode = .edit { didSet { if mode != oldValue { modeChanged() } } }
    var tool: EditorTool { didSet { if tool != oldValue { toolChanged() } } }
    var selection: Selection? { didSet { if selection != oldValue { selectionChanged() } } }
    var showsModelCheck = false
    private(set) var memberStart: Int?

    var supportChoice: SupportType? = .pin { didSet { notice = nil } }
    var loadKind: LoadKind = .force { didSet { notice = nil } }
    private(set) var currentForce = LoadValue(fx: 0, fy: -10)
    private(set) var currentMoment = 10.0

    /// 剛才的動作做不到時的說明；下一個動作就會清掉。
    private(set) var notice: String?

    var viewport = CanvasViewport()
    private var hasPlacedViewport = false
    /// 視角仍是「符合視窗」的結果，使用者還沒有自己平移或縮放。
    private var isFitted = false
    /// 上次調整畫布大小時的狀態。編輯與結果的版面不同，切換時一律視為大幅改變。
    private var lastLayoutMode: EditorMode?
    private(set) var drag: CanvasDrag?

    var showsReactions = true
    var showsForces = true
    var showsDeformed = true
    /// `nil` 表示自動。
    var fixedDeformationScale: Double?
    /// 梁圖表的游標位置（m）。
    var cursorX: Double?

    @ObservationIgnored let undoManager = UndoManager()
    private(set) var canUndo = false
    private(set) var canRedo = false
    @ObservationIgnored var onChange: (StructureModel) -> Void = { _ in }

    private struct Snapshot {
        let model: StructureModel
        let selection: Selection?
    }

    init(model: StructureModel, mode: EditorMode = .edit) {
        self.model = model
        self.kind = model.kind
        self.tool = model.nodes.isEmpty ? (model.kind == .truss ? .member : .node) : .select
        self.mode = mode
        undoManager.groupsByEvent = false
        analyze()
    }

    // MARK: - 狀態

    /// 目前選取物件的名稱，例如「節點 3」。
    var selectionTitle: String? {
        switch selection {
        case .node(let id): String(localized: "節點 \(model.displayNumber(ofNode: id) ?? id)")
        case .member(let id):
            kind == .truss
                ? String(localized: "桿件 \(model.displayNumber(ofMember: id) ?? id)")
                : String(localized: "梁段 \(model.displayNumber(ofMember: id) ?? id)")
        case nil: nil
        }
    }

    var isResults: Bool { mode == .results }
    var canEdit: Bool { mode == .edit }

    /// 拖曳中的節點先顯示在新位置，放開才提交。
    var displayModel: StructureModel {
        guard case .moveNode(let id, let x, let y) = drag else { return model }
        var preview = model
        move(id, toX: x, y: y, in: &preview)
        return preview
    }

    var selectedNode: Node? {
        guard case .node(let id) = selection else { return nil }
        return model.node(id: id)
    }

    var selectedMember: Member? {
        guard case .member(let id) = selection else { return nil }
        return model.member(id: id)
    }

    var deformationScale: Double {
        guard let result else { return 1 }
        return fixedDeformationScale ?? DeformationScale.automatic(for: model, result: result)
    }

    /// 提示列永遠說明「現在點一下會發生什麼」。
    var hint: String {
        if let notice { return notice }
        switch tool {
        case .select:
            if case .node = selection { return String(localized: "拖曳選取的節點可以移動") }
            return kind == .truss ? String(localized: "點一下節點或桿件來編輯") : String(localized: "點一下節點或梁段來編輯")
        case .node:
            return kind == .truss
                ? String(localized: "點一下畫布加入節點") : String(localized: "點一下加入節點，節點之間會自動連成梁")
        case .member:
            return memberStart == nil
                ? String(localized: "點第一個節點，或從節點拖曳到另一個節點") : String(localized: "點第二個節點；再點一次起點可取消")
        case .support:
            guard let supportChoice else { return String(localized: "點一個節點，移除它的支承") }
            return String(localized: "點一個節點，加上\(supportChoice.name(in: kind))")
        case .load:
            let load = kind == .beam && loadKind == .moment ? LoadValue.momentSummary(currentMoment) : currentForce.summary
            return String(localized: "點一個節點，加上 \(load)")
        }
    }

    private func modeChanged() {
        memberStart = nil
        notice = nil
        drag = nil
        cursorX = nil
        showsModelCheck = false
        // 結果要多留反力的空間。切換前後畫布可能一樣大，不能只靠 canvasResized。
        if hasPlacedViewport, isFitted { zoomToFit() }
    }

    private func toolChanged() {
        memberStart = nil
        notice = nil
        if tool != .select && tool != .load { selection = nil }
    }

    private func selectionChanged() {
        notice = nil
        if selection != nil { showsModelCheck = false }
    }

    private func analyze() {
        let validation = ModelValidator.validate(model)
        var failure: AnalysisError?
        do {
            result = try Analysis.solve(model)
        } catch {
            result = nil
            failure = error
        }
        issues = IssueList.make(model: model, issues: validation, error: failure)
    }

    // MARK: - 提交與還原

    @discardableResult
    private func commit(_ name: String, selecting newSelection: Selection?? = .none, _ change: (inout StructureModel) -> Void) -> Bool {
        var updated = model
        change(&updated)
        guard updated != model else { return false }
        register(Snapshot(model: model, selection: selection), name: name)
        apply(Snapshot(model: updated, selection: newSelection ?? selection))
        return true
    }

    private func register(_ snapshot: Snapshot, name: String) {
        undoManager.beginUndoGrouping()
        undoManager.registerUndo(withTarget: self) { state in
            MainActor.assumeIsolated { state.restore(snapshot, name: name) }
        }
        undoManager.setActionName(name)
        undoManager.endUndoGrouping()
        refreshUndoState()
    }

    private func restore(_ snapshot: Snapshot, name: String) {
        register(Snapshot(model: model, selection: selection), name: name)
        let before = model
        apply(snapshot)
        memberStart = nil
        // 讓使用者看得到還原了什麼。
        if let changed = model.nodes.first(where: { before.node(id: $0.id) != $0 }) {
            viewport.reveal(x: changed.x, y: changed.y)
        }
    }

    private func apply(_ snapshot: Snapshot) {
        model = snapshot.model
        switch snapshot.selection {
        case .node(let id) where model.node(id: id) == nil: selection = nil
        case .member(let id) where model.member(id: id) == nil: selection = nil
        default: selection = snapshot.selection
        }
        if let start = memberStart, model.node(id: start) == nil { memberStart = nil }
        analyze()
        onChange(model)
    }

    private func refreshUndoState() {
        canUndo = undoManager.canUndo
        canRedo = undoManager.canRedo
    }

    func undo() {
        guard canEdit, undoManager.canUndo else { return }
        let name = undoManager.undoActionName
        undoManager.undo()
        refreshUndoState()
        announce(String(localized: "已還原\(name)"))
    }

    func redo() {
        guard canEdit, undoManager.canRedo else { return }
        let name = undoManager.redoActionName
        undoManager.redo()
        refreshUndoState()
        announce(String(localized: "已重做\(name)"))
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }

    private func reject(_ text: String) {
        notice = text
        announce(text)
    }

    // MARK: - 編輯命令

    /// 在指定座標加入節點。位置已有節點時回傳錯誤訊息。
    @discardableResult
    func addNode(x: Double, y: Double) -> String? {
        guard model.nodes.count < IssueList.maximumNodeCount else { return IssueList.nodeLimitMessage }
        var updated = model
        let insertion = kind == .beam ? updated.addBeamNode(x: x) : updated.addNode(x: x, y: y)
        switch insertion {
        case .existing(let id):
            return String(localized: "這個位置已經有節點 \(model.displayNumber(ofNode: id) ?? id)")
        case .rejected:
            return String(localized: "數值超出範圍")
        case .added(let id):
            commit(String(localized: "加入節點")) { $0 = updated }
            announce(String(localized: "已加入節點 \(model.displayNumber(ofNode: id) ?? id)"))
            return nil
        }
    }

    private func connect(from start: Int, to end: Int) {
        var updated = model
        switch updated.addMember(from: start, to: end) {
        case .success(let id):
            commit(String(localized: "加入桿件")) { $0 = updated }
            announce(String(localized: "已加入桿件 \(model.displayNumber(ofMember: id) ?? id)"))
        case .failure(.duplicateMember(let existing)):
            reject(String(localized: "這兩個節點之間已經有桿件 \(model.displayNumber(ofMember: existing) ?? existing)"))
        case .failure: break
        }
    }

    /// 加入節點並從 `start` 連一支桿件，合成一步。
    private func connect(from start: Int, toNewNodeAtX x: Double, y: Double) {
        guard model.nodes.count < IssueList.maximumNodeCount else { return reject(IssueList.nodeLimitMessage) }
        commit(String(localized: "加入桿件")) { model in
            if let id = model.addNode(x: x, y: y).id { _ = model.addMember(from: start, to: id) }
        }
        announce(String(localized: "已加入桿件 \(model.members.count)"))
    }

    @discardableResult
    private func move(_ id: Int, toX x: Double, y: Double, in model: inout StructureModel) -> Bool {
        kind == .beam ? model.moveBeamNode(id, toX: x) : model.moveNode(id, toX: x, y: y)
    }

    /// 移動節點。做不到時回傳原因。
    @discardableResult
    func moveNode(_ id: Int, toX x: Double, y: Double) -> String? {
        if let reason = moveRejection(id, toX: x, y: y) { return reason }
        commit(String(localized: "移動節點")) { _ = move(id, toX: x, y: y, in: &$0) }
        return nil
    }

    func moveRejection(_ id: Int, toX x: Double, y: Double) -> String? {
        var trial = model
        if move(id, toX: x, y: y, in: &trial) { return nil }
        if kind == .beam { return String(localized: "節點不能越過相鄰的節點") }
        let blocker = model.nodes.first { $0.id != id && hypot($0.x - x, $0.y - y) < ModelDefaults.coincidenceTolerance }
        return blocker.map { String(localized: "節點 \(model.displayNumber(ofNode: $0.id) ?? $0.id) 已經在這個位置") }
            ?? String(localized: "數值超出範圍")
    }

    func setSupport(_ type: SupportType?, at id: Int) {
        commit(String(localized: "設定支承")) { _ = $0.setSupport(type, at: id) }
    }

    /// 由檢閱器設定載重；非零的值會成為載重工具接下來使用的值。
    func setLoad(fx: Double, fy: Double, m: Double, at id: Int) {
        if fx != 0 || fy != 0 { currentForce = LoadValue(fx: fx, fy: fy) }
        if m != 0 { currentMoment = m }
        commit(String(localized: "變更載重")) { _ = $0.setLoad(fx: fx, fy: fy, m: m, at: id) }
    }

    func updateMember(_ id: Int, elasticModulus: Double? = nil, area: Double? = nil, inertia: Double? = nil) {
        commit(String(localized: "變更桿件性質")) {
            _ = $0.updateMember(id, elasticModulus: elasticModulus, area: area, inertia: inertia)
        }
    }

    func applyPropertiesToAll(from id: Int) {
        guard let source = model.member(id: id) else { return }
        commit(String(localized: "變更桿件性質")) { model in
            for member in model.members {
                _ = model.updateMember(
                    member.id, elasticModulus: source.elasticModulus, area: source.area, inertia: source.inertia)
            }
        }
    }

    /// 梁段隨節點存在，不能單獨刪除。
    func isDeletable(_ target: Selection) -> Bool {
        guard canEdit else { return false }
        if case .member = target { return kind == .truss }
        return true
    }

    func delete(_ target: Selection) {
        guard isDeletable(target) else { return }
        switch target {
        case .node(let id):
            let number = model.displayNumber(ofNode: id) ?? id
            commit(String(localized: "刪除節點"), selecting: .some(nil)) {
                _ = kind == .beam ? $0.removeBeamNode(id) : $0.removeNode(id)
            }
            announce(String(localized: "已刪除節點 \(number)"))
        case .member(let id):
            let number = model.displayNumber(ofMember: id) ?? id
            commit(String(localized: "刪除桿件"), selecting: .some(nil)) { _ = $0.removeMember(id) }
            announce(String(localized: "已刪除桿件 \(number)"))
        }
    }

    func clearAll() {
        commit(String(localized: "清除全部"), selecting: .some(nil)) { $0 = StructureModel(kind: kind) }
        tool = kind == .truss ? .member : .node
    }

    // MARK: - 畫布互動

    func tap(at point: CGPoint) {
        notice = nil
        let hit = viewport.hitTest(point, in: model)
        guard canEdit else {
            selection = hit
            return
        }
        // 建立類工具只在意節點，點在桿件附近不該擋住新增。
        let node: Int? = if case .node(let id) = hit { id } else { nil }
        let world = viewport.snappedWorld(point)
        switch tool {
        case .select: selection = hit
        case .node:
            if let node {
                reject(String(localized: "這個位置已經有節點 \(model.displayNumber(ofNode: node) ?? node)"))
            } else if let message = addNode(x: world.x, y: world.y) {
                reject(message)
            }
        case .member:
            if let node { tapMemberNode(node) } else { tapMemberSpace(x: world.x, y: world.y) }
        case .support, .load:
            if let node {
                applyTool(toNode: node)
            } else {
                selection = nil
                reject(String(localized: "請點一個節點"))
            }
        }
    }

    /// VoiceOver 啟用某個物件，等同以目前工具點它。
    func activate(_ target: Selection) {
        guard canEdit, case .node(let id) = target else {
            selection = target
            return
        }
        switch tool {
        case .select, .node: selection = target
        case .member: tapMemberNode(id)
        case .support, .load: applyTool(toNode: id)
        }
    }

    private func applyTool(toNode id: Int) {
        let number = model.displayNumber(ofNode: id) ?? id
        if tool == .support {
            setSupport(supportChoice, at: id)
            announce(
                supportChoice.map { String(localized: "節點 \(number) 已設為\($0.name(in: kind))") }
                    ?? String(localized: "已移除節點 \(number) 的支承"))
            return
        }
        let load = model.load(at: id) ?? NodalLoad(node: id)
        let addsMoment = kind == .beam && loadKind == .moment
        if addsMoment, load.m == 0 {
            setLoad(fx: load.fx, fy: load.fy, m: currentMoment, at: id)
            announce(String(localized: "節點 \(number) 已加上載重"))
        } else if !addsMoment, load.fx == 0, load.fy == 0 {
            setLoad(fx: currentForce.fx, fy: currentForce.fy, m: load.m, at: id)
            announce(String(localized: "節點 \(number) 已加上載重"))
        }
        selection = .node(id)
    }

    private func tapMemberNode(_ id: Int) {
        guard let start = memberStart else {
            memberStart = id
            return
        }
        memberStart = nil
        if start != id { connect(from: start, to: id) }
    }

    private func tapMemberSpace(x: Double, y: Double) {
        if let existing = model.nodes.first(where: { hypot($0.x - x, $0.y - y) < ModelDefaults.coincidenceTolerance }) {
            tapMemberNode(existing.id)
        } else if let start = memberStart {
            memberStart = nil
            connect(from: start, toNewNodeAtX: x, y: y)
        } else if addNode(x: x, y: y) == nil {
            memberStart = model.nodes.last?.id
        }
    }

    func beginDrag(at point: CGPoint) {
        notice = nil
        drag = .pan
        guard canEdit, let id = viewport.hitNode(point, in: model), let node = model.node(id: id) else { return }
        if tool == .select, selection == .node(id) {
            drag = .moveNode(id: id, x: node.x, y: node.y)
        } else if tool == .member {
            memberStart = nil
            drag = .drawMember(from: id, x: node.x, y: node.y, target: nil)
        }
    }

    func updateDrag(to point: CGPoint, delta: CGSize) {
        let world = viewport.snappedWorld(point)
        switch drag {
        case .pan: pan(by: delta)
        case .moveNode(let id, _, _):
            let y = kind == .beam ? 0 : world.y
            // 做不到的位置就停在上一個有效位置。
            if moveRejection(id, toX: world.x, y: y) == nil { drag = .moveNode(id: id, x: world.x, y: y) }
        case .drawMember(let start, _, _, _):
            if let target = viewport.hitNode(point, in: model), let node = model.node(id: target) {
                drag = .drawMember(from: start, x: node.x, y: node.y, target: target)
            } else {
                drag = .drawMember(from: start, x: world.x, y: world.y, target: nil)
            }
        case nil: break
        }
    }

    func endDrag(cancelled: Bool) {
        let finished = drag
        drag = nil
        guard !cancelled else { return }
        switch finished {
        case .moveNode(let id, let x, let y): moveNode(id, toX: x, y: y)
        case .drawMember(let start, let x, let y, let target):
            if let target {
                if target != start { connect(from: start, to: target) }
            } else {
                connect(from: start, toNewNodeAtX: x, y: y)
            }
        case .pan, nil: break
        }
    }

    /// 方向鍵：把選取的節點移動一個格距。
    func nudge(dx: Double, dy: Double) {
        guard canEdit, let node = selectedNode else { return }
        let step = viewport.gridStep
        if let message = moveNode(node.id, toX: node.x + dx * step, y: kind == .beam ? 0 : node.y + dy * step) { reject(message) }
    }

    func cancel() {
        if memberStart != nil { memberStart = nil } else { selection = nil }
    }

    // MARK: - 視角

    func canvasResized(to size: CGSize) {
        guard size.width > 1, size.height > 1, size != viewport.size else { return }
        guard hasPlacedViewport else {
            hasPlacedViewport = true
            lastLayoutMode = mode
            viewport.size = size
            if model.nodes.isEmpty { viewport.reset(for: kind) } else { zoomToFit() }
            return
        }
        let isMajorChange =
            mode != lastLayoutMode || size.width != viewport.size.width || abs(size.height - viewport.size.height) > 80
        lastLayoutMode = mode
        viewport.resize(to: size, keepsCenter: isMajorChange)
        if isFitted, isMajorChange {
            zoomToFit()
        } else if isResults, isFitted || isMajorChange, let bounds = model.bounds,
            !viewport.shows(bounds, margin: fitPadding.applying(.init(scaleX: 0.8, y: 0.8)))
        {
            zoomToFit()
        }
        if canEdit || isMajorChange { revealSelection() }
    }

    func zoomToFit() {
        guard let bounds = model.bounds else {
            viewport.reset(for: kind)
            return
        }
        viewport.fit(bounds, padding: fitPadding)
        isFitted = true
    }

    func pan(by translation: CGSize) {
        viewport.pan(by: translation)
        isFitted = false
    }

    func zoom(by factor: Double, around anchor: CGPoint) {
        viewport.zoom(by: factor, around: anchor)
        isFitted = false
    }

    /// 上下要放得下載重與反力箭頭；左右平時只要放得下符號，有水平力時才多留空間。
    private var fitPadding: CGSize {
        let hasHorizontalForce =
            model.loads.contains { $0.fx != 0 } || (isResults && result?.reactions.contains { abs($0.rx) > 1e-9 } == true)
        // 反力的數值畫在支承下方 82 pt。畫布太矮、怎麼留都放不下時，優先讓模型夠大。
        let height = isResults && viewport.size.height >= 240 ? 90 : min(88, viewport.size.height * 0.28)
        return CGSize(width: hasHorizontalForce ? 84 : 48, height: height)
    }

    func revealSelection() {
        if let node = selectedNode {
            viewport.reveal(x: node.x, y: node.y)
        } else if let member = selectedMember, let a = model.node(id: member.start), let b = model.node(id: member.end) {
            viewport.reveal(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        }
    }

    /// 點模型檢查的一列：回到編輯，帶到出問題的物件或對應的工具。
    func resolve(_ issue: DisplayIssue) {
        mode = .edit
        switch issue.action {
        case .select(let target):
            tool = .select
            selection = target
            revealSelection()
        case .useTool(let newTool):
            selection = nil
            showsModelCheck = false
            tool = newTool
        case .none: break
        }
    }

    func showModelCheck() {
        mode = .edit
        selection = nil
        showsModelCheck = true
    }
}

enum DeformationScale {
    static let choices: [Double] = [1, 10, 100, 1000]

    /// 1-2-5 數列中，讓最大位移不超過模型對角線 8% 的最大倍率。
    static func automatic(for model: StructureModel, result: AnalysisResult) -> Double {
        guard let bounds = model.bounds, result.maxAbsDisplacement > 0 else { return 1 }
        let target = 0.08 * hypot(bounds.width, bounds.height) / result.maxAbsDisplacement
        guard target.isFinite, target > 1 else { return 1 }
        let power = pow(10, floor(log10(target)))
        let mantissa = [5.0, 2.0, 1.0].first { $0 * power <= target * (1 + 1e-9) } ?? 1
        return min(mantissa * power, 1e6)
    }

    /// 位移超過模型對角線的 5%：線性分析假設變形很小，這時結果只能參考，多半是單位或斷面輸入錯誤。
    static func exceedsSmallDisplacement(for model: StructureModel, result: AnalysisResult) -> Bool {
        guard let bounds = model.bounds else { return false }
        return result.maxAbsDisplacement > 0.05 * hypot(bounds.width, bounds.height)
    }
}
