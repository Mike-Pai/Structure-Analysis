import StructureKit
import SwiftUI

enum EditorMode: String, Hashable {
    case edit, results
}

enum EditorTool: Hashable, CaseIterable {
    case select, node, member, support, load

    static func tools(for kind: StructureKind) -> [EditorTool] {
        kind == .truss ? allCases : allCases.filter { $0 != .member }
    }

    var title: LocalizedStringKey {
        switch self {
        case .select: "選取"
        case .node: "節點"
        case .member: "桿件"
        case .support: "支承"
        case .load: "載重"
        }
    }

    var identifier: String {
        switch self {
        case .select: "tool-select"
        case .node: "tool-node"
        case .member: "tool-member"
        case .support: "tool-support"
        case .load: "tool-load"
        }
    }
}

enum Selection: Hashable {
    case node(Int)
    case member(Int)
}

enum LoadKind: Hashable {
    case force, moment
}

/// 單指拖曳進行中的狀態；放開手指才會真的改模型。
enum CanvasDrag: Equatable {
    case pan
    case moveNode(id: Int, x: Double, y: Double)
    case drawMember(from: Int, x: Double, y: Double, target: Int?)
}

extension SupportType {
    func name(in kind: StructureKind) -> String {
        switch (self, kind) {
        case (.pin, _): String(localized: "鉸支承")
        case (.rollerX, .truss): String(localized: "滾支承（可水平滑動）")
        case (.rollerX, .beam): String(localized: "滾支承")
        case (.rollerY, .truss): String(localized: "滾支承（可垂直滑動）")
        case (.rollerY, .beam): String(localized: "滾支承（可垂直滑動，對梁沒有作用）")
        case (.fixed, .truss): String(localized: "固定端（在桁架中等同鉸支承）")
        case (.fixed, .beam): String(localized: "固定端")
        }
    }

    /// 介面提供的支承種類。匯入的檔案可能含有其他種類，照樣顯示但不主動提供。
    static func choices(for kind: StructureKind) -> [SupportType] {
        kind == .truss ? [.pin, .rollerX, .rollerY] : [.pin, .rollerX, .fixed]
    }
}
