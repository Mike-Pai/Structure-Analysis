import StructureKit
import SwiftUI

/// 給使用者看的一則模型檢查項目。
struct DisplayIssue: Identifiable, Hashable {
    enum Category: Int, Hashable {
        /// 模型還不能計算，而且是真的有錯。
        case problem
        /// 建模還沒完成的下一步，不算錯。
        case todo
        /// 不影響計算的提醒。
        case warning

        var symbol: String {
            switch self {
            case .problem: "exclamationmark.circle.fill"
            case .todo: "circle.dashed"
            case .warning: "exclamationmark.triangle.fill"
            }
        }

        var color: Color {
            switch self {
            case .problem: .red
            case .todo: .secondary
            case .warning: .yellow
            }
        }
    }

    enum Action: Hashable {
        case select(Selection)
        case useTool(EditorTool)
        case none
    }

    let id: String
    let category: Category
    let title: String
    let detail: String
    var nextStep: String?
    var action: Action = .none
}

enum IssueList {
    /// 把核心回報的代碼過濾、分類，換成使用者看得懂的說明。
    static func make(model: StructureModel, issues: [ValidationIssue], error: AnalysisError?) -> [DisplayIssue] {
        // 空模型由畫布的空狀態說明，不列為問題。
        guard !model.nodes.isEmpty else { return [] }

        let codes = Set(issues.map(\.code))
        var hidden: Set<ValidationIssue.Code> = [.noNodes]
        if codes.contains(.noMembers) {
            hidden.formUnion([.noSupports, .insufficientRestraints, .unconnectedNode, .noLoads])
        }
        if codes.contains(.noSupports) { hidden.insert(.insufficientRestraints) }

        var result = issues.enumerated()
            .filter { !hidden.contains($0.element.code) }
            .map { display($0.element, index: $0.offset, model: model) }
        switch error {
        case .unstable(let node, let dof): result.append(unstable(node: node, dof: dof, model: model))
        case .numerical:
            result.append(
                DisplayIssue(
                    id: "numerical", category: .problem, title: String(localized: "算不出結果"),
                    detail: String(localized: "數值超出可計算的範圍。檢查座標、E、A、I 和載重有沒有差了很多個數量級。")))
        case .invalidModel, nil: break
        }
        return result.sorted { $0.category.rawValue < $1.category.rawValue }
    }

    private static func display(_ issue: ValidationIssue, index: Int, model: StructureModel) -> DisplayIssue {
        let isTruss = model.kind == .truss
        let id = "\(issue.code.rawValue)-\(index)"
        let nodeNumbers = issue.nodes.map { model.displayNumber(ofNode: $0) ?? $0 }
        let memberNumbers = issue.members.map { model.displayNumber(ofMember: $0) ?? $0 }
        let selectNode = issue.nodes.last.map { DisplayIssue.Action.select(.node($0)) } ?? .none
        let selectMember = issue.members.last.map { DisplayIssue.Action.select(.member($0)) } ?? .none
        let node = nodeNumbers.last ?? 0
        let member = memberNumbers.last ?? 0

        switch issue.code {
        case .noMembers:
            return DisplayIssue(
                id: id, category: .todo,
                title: isTruss ? String(localized: "還沒有桿件") : String(localized: "梁還需要一個節點"),
                detail: isTruss
                    ? String(localized: "用「桿件」工具連接兩個節點。") : String(localized: "用「節點」工具再加入一個節點。"),
                nextStep: isTruss ? String(localized: "下一步：連接桿件") : String(localized: "下一步：再加一個節點"),
                action: .useTool(isTruss ? .member : .node))
        case .noSupports:
            return DisplayIssue(
                id: id, category: .todo, title: String(localized: "還沒有支承"),
                detail: String(localized: "用「支承」工具點一個節點。"),
                nextStep: String(localized: "下一步：加上支承"), action: .useTool(.support))
        case .insufficientRestraints:
            return DisplayIssue(
                id: id, category: .todo, title: String(localized: "支承不足"),
                detail: isTruss
                    ? String(localized: "桁架至少要拘束 3 個方向，例如一個鉸支承加一個滾支承。")
                    : String(localized: "梁至少要拘束 2 個方向，例如兩個支承，或一個固定端。"),
                nextStep: String(localized: "下一步：再加支承"), action: .useTool(.support))
        case .coincidentNodes:
            return DisplayIssue(
                id: id, category: .problem,
                title: String(localized: "節點 \(nodeNumbers.first ?? 0) 和節點 \(node) 在同一個位置"),
                detail: String(localized: "移動或刪除其中一個。"), action: selectNode)
        case .zeroLengthMember:
            return DisplayIssue(
                id: id, category: .problem, title: String(localized: "桿件 \(member) 的長度是 0"),
                detail: String(localized: "刪除這支桿件。"), action: selectMember)
        case .duplicateMember:
            return DisplayIssue(
                id: id, category: .problem,
                title: String(localized: "桿件 \(memberNumbers.first ?? 0) 和桿件 \(member) 連接同一對節點"),
                detail: String(localized: "刪除其中一支。"), action: selectMember)
        case .nonPositiveProperty:
            return DisplayIssue(
                id: id, category: .problem,
                title: isTruss
                    ? String(localized: "桿件 \(member) 的 E、A 必須大於 0") : String(localized: "梁段 \(member) 的 E、I 必須大於 0"),
                detail: String(localized: "在檢閱器輸入正數。"), action: selectMember)
        case .unconnectedNode:
            return DisplayIssue(
                id: id, category: .warning, title: String(localized: "節點 \(node) 沒有連到桿件"),
                detail: String(localized: "計算時會忽略它，還有它上面的支承和載重。"), action: selectNode)
        case .noLoads:
            return DisplayIssue(
                id: id, category: .warning, title: String(localized: "還沒有載重"),
                detail: String(localized: "結果會全部是 0。用「載重」工具點一個節點。"), action: .useTool(.load))
        case .ineffectiveSupport:
            return DisplayIssue(
                id: id, category: .warning, title: String(localized: "節點 \(node) 的支承對梁沒有作用"),
                detail: String(localized: "改成鉸支承、滾支承或固定端。"), action: selectNode)
        case .noNodes, .duplicateNodeID, .duplicateMemberID, .missingNode, .nonFiniteValue, .duplicateSupport,
            .beamNodeOffAxis, .overlappingMembers:
            // 這些在匯入時就會擋下，介面本身做不出來。
            return DisplayIssue(
                id: id, category: .problem, title: String(localized: "模型資料有誤"),
                detail: importReason(for: issue.code) ?? issue.code.rawValue)
        }
    }

    private static func unstable(node: Int?, dof: DOF?, model: StructureModel) -> DisplayIssue {
        let causes = String(localized: "加上支承或桿件。常見原因：桿件沒有圍成三角形，或支承反力全部平行或交於一點。")
        var detail = String(localized: "支承和桿件擋不住某個方向的移動。") + causes
        var action = DisplayIssue.Action.none
        if let node, let dof {
            let number = model.displayNumber(ofNode: node) ?? node
            detail =
                switch dof {
                case .ux: String(localized: "節點 \(number) 可以沿水平方向移動。") + causes
                case .uy: String(localized: "節點 \(number) 可以沿垂直方向移動。") + causes
                case .rz: String(localized: "節點 \(number) 可以自由轉動。") + causes
                }
            action = .select(.node(node))
        }
        return DisplayIssue(
            id: "unstable", category: .problem, title: String(localized: "結構不穩定"), detail: detail, action: action)
    }

    /// 每次編輯都會立即重算，所以限制模型大小，維持操作順暢；教科書規模的題目遠低於這個數字。
    static let maximumNodeCount = 200

    /// 匯入時要拒絕的原因；`nil` 表示可以匯入。
    static func importRejection(for model: StructureModel) -> String? {
        guard model.nodes.count <= maximumNodeCount else { return nodeLimitMessage }
        var fatal: Set<ValidationIssue.Code> = [
            .duplicateNodeID, .duplicateMemberID, .missingNode, .duplicateSupport, .nonFiniteValue,
        ]
        if model.kind == .beam {
            // 梁的介面沒有桿件工具，修不了這些幾何瑕疵。
            fatal.formUnion([.beamNodeOffAxis, .overlappingMembers, .zeroLengthMember, .duplicateMember, .coincidentNodes])
        }
        return ModelValidator.validate(model).first { fatal.contains($0.code) }.flatMap { importReason(for: $0.code) }
    }

    static var nodeLimitMessage: String { String(localized: "一個模型最多 \(maximumNodeCount) 個節點。") }

    private static func importReason(for code: ValidationIssue.Code) -> String? {
        switch code {
        case .duplicateNodeID: String(localized: "檔案中有重複的節點編號。")
        case .duplicateMemberID: String(localized: "檔案中有重複的桿件編號。")
        case .missingNode: String(localized: "檔案中的桿件、支承或載重用到了不存在的節點。")
        case .duplicateSupport: String(localized: "檔案中有節點被指定了多個支承。")
        case .nonFiniteValue: String(localized: "檔案中的座標或載重不是有效的數字。")
        case .beamNodeOffAxis: String(localized: "梁的節點必須都在 y = 0 的軸線上。")
        case .overlappingMembers: String(localized: "梁的桿件互相重疊。")
        case .zeroLengthMember, .duplicateMember, .coincidentNodes: String(localized: "梁有重疊的節點或桿件。")
        default: nil
        }
    }
}
