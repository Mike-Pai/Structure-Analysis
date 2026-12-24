/// 模型驗證。
public enum ModelValidator {
    /// 依核心規格第 5 節檢查模型，回傳所有發現的問題。
    ///
    /// 每一個代碼只要條件成立就會回報，彼此獨立（例如沒有支承時會同時回報
    /// `noSupports` 與 `insufficientRestraints`）。回傳順序固定：先依規格表格中代碼的順序，
    /// 同一個代碼再依節點、桿件在陣列中的順序。
    public static func validate(_ model: StructureModel) -> [ValidationIssue] {
        var issues: [ValidationIssue] = []
        let tolerance = ModelDefaults.coincidenceTolerance
        let kind = model.kind

        // id 重複時以第一個出現的為準
        var nodeByID: [Int: Node] = [:]
        for node in model.nodes where nodeByID[node.id] == nil {
            nodeByID[node.id] = node
        }
        // 「有連到桿件」：節點 id 出現在任何一支桿件的端點
        var connected = Set<Int>()
        for member in model.members {
            connected.insert(member.start)
            connected.insert(member.end)
        }

        // MARK: 錯誤

        if model.nodes.isEmpty {
            issues.append(ValidationIssue(code: .noNodes))
        }
        if model.members.isEmpty {
            issues.append(ValidationIssue(code: .noMembers))
        }

        for id in repeatedValues(in: model.nodes.map(\.id)) {
            issues.append(ValidationIssue(code: .duplicateNodeID, nodes: [id]))
        }
        for id in repeatedValues(in: model.members.map(\.id)) {
            issues.append(ValidationIssue(code: .duplicateMemberID, members: [id]))
        }

        for member in model.members {
            let missing = uniqueValues(in: [member.start, member.end]).filter { nodeByID[$0] == nil }
            if !missing.isEmpty {
                issues.append(ValidationIssue(code: .missingNode, nodes: missing, members: [member.id]))
            }
        }
        let referencedByAttachments = model.supports.map(\.node) + model.loads.map(\.node)
        for nodeID in uniqueValues(in: referencedByAttachments) where nodeByID[nodeID] == nil {
            issues.append(ValidationIssue(code: .missingNode, nodes: [nodeID]))
        }

        for member in model.members {
            if member.start == member.end {
                issues.append(ValidationIssue(code: .zeroLengthMember, nodes: [member.start], members: [member.id]))
            } else if let start = nodeByID[member.start], let end = nodeByID[member.end],
                Geometry.distance(start, end) < tolerance
            {
                issues.append(
                    ValidationIssue(code: .zeroLengthMember, nodes: [start.id, end.id], members: [member.id])
                )
            }
        }

        var pairOrder: [NodePair] = []
        var membersByPair: [NodePair: [Int]] = [:]
        for member in model.members {
            let pair = NodePair(member.start, member.end)
            if membersByPair[pair] == nil {
                pairOrder.append(pair)
            }
            membersByPair[pair, default: []].append(member.id)
        }
        for pair in pairOrder {
            guard let ids = membersByPair[pair], ids.count > 1 else { continue }
            issues.append(
                ValidationIssue(
                    code: .duplicateMember,
                    nodes: uniqueValues(in: [pair.low, pair.high]),
                    members: ids
                )
            )
        }

        // 「兩個不同節點」以 id 區分：同一個 id 寫了兩次屬於 duplicateNodeID，不算重合
        var clustered = [Bool](repeating: false, count: model.nodes.count)
        for index in model.nodes.indices where !clustered[index] {
            var cluster = [model.nodes[index].id]
            for other in model.nodes.indices.dropFirst(index + 1) where !clustered[other] {
                if model.nodes[other].id != model.nodes[index].id,
                    Geometry.distance(model.nodes[index], model.nodes[other]) < tolerance
                {
                    clustered[other] = true
                    cluster.append(model.nodes[other].id)
                }
            }
            if cluster.count > 1 {
                issues.append(ValidationIssue(code: .coincidentNodes, nodes: uniqueValues(in: cluster)))
            }
        }

        for member in model.members {
            let modulus = member.elasticModulus
            let area = member.area
            let inertia = member.inertia
            let allFinite = modulus.isFinite && area.isFinite && inertia.isFinite
            let positive: Bool =
                switch kind {
                case .truss: modulus > 0 && area > 0
                case .beam: modulus > 0 && inertia > 0
                }
            if !allFinite || !positive {
                issues.append(ValidationIssue(code: .nonPositiveProperty, members: [member.id]))
            }
        }

        var nonFiniteNodes: [Int] = []
        for node in model.nodes where !node.x.isFinite || !node.y.isFinite {
            nonFiniteNodes.append(node.id)
        }
        for load in model.loads where !load.fx.isFinite || !load.fy.isFinite || !load.m.isFinite {
            nonFiniteNodes.append(load.node)
        }
        for nodeID in uniqueValues(in: nonFiniteNodes) {
            issues.append(ValidationIssue(code: .nonFiniteValue, nodes: [nodeID]))
        }

        for nodeID in repeatedValues(in: model.supports.map(\.node)) {
            issues.append(ValidationIssue(code: .duplicateSupport, nodes: [nodeID]))
        }

        // 只計算「存在且有連到桿件的節點」上、對這種結構有效的拘束
        var restrainedByNode: [Int: Set<DOF>] = [:]
        for support in model.supports where nodeByID[support.node] != nil && connected.contains(support.node) {
            let restrained = support.type.restrainedDOFs(in: kind)
            if !restrained.isEmpty {
                restrainedByNode[support.node, default: []].formUnion(restrained)
            }
        }
        if restrainedByNode.isEmpty {
            issues.append(ValidationIssue(code: .noSupports))
        }

        if kind == .beam {
            for node in model.nodes where abs(node.y) > tolerance {
                issues.append(ValidationIssue(code: .beamNodeOffAxis, nodes: [node.id]))
            }

            var spans: [(id: Int, low: Double, high: Double)] = []
            for member in model.members {
                guard let start = nodeByID[member.start], let end = nodeByID[member.end],
                    start.x.isFinite, end.x.isFinite
                else { continue }
                spans.append((member.id, min(start.x, end.x), max(start.x, end.x)))
            }
            for first in spans.indices {
                for second in spans.indices.dropFirst(first + 1) {
                    let overlap =
                        min(spans[first].high, spans[second].high)
                        - max(spans[first].low, spans[second].low)
                    if overlap > tolerance {
                        issues.append(
                            ValidationIssue(
                                code: .overlappingMembers,
                                members: uniqueValues(in: [spans[first].id, spans[second].id])
                            )
                        )
                    }
                }
            }
        }

        let restrainedCount = restrainedByNode.values.reduce(0) { $0 + $1.count }
        let requiredCount = kind == .truss ? 3 : 2
        if restrainedCount < requiredCount {
            issues.append(ValidationIssue(code: .insufficientRestraints))
        }

        // MARK: 警告

        var reportedUnconnected = Set<Int>()
        for node in model.nodes where !connected.contains(node.id) {
            if reportedUnconnected.insert(node.id).inserted {
                issues.append(ValidationIssue(code: .unconnectedNode, nodes: [node.id]))
            }
        }

        // 同一個節點的多筆載重先相加（與求解、讀入 JSON 時相同），再看該種結構使用的分量
        let hasEffectiveLoad = StructureModel.mergingLoads(model.loads).contains { load in
            guard nodeByID[load.node] != nil, connected.contains(load.node) else { return false }
            return switch kind {
            case .truss: load.fx != 0 || load.fy != 0
            case .beam: load.fy != 0 || load.m != 0
            }
        }
        if !hasEffectiveLoad {
            issues.append(ValidationIssue(code: .noLoads))
        }

        if kind == .beam {
            let ineffective = model.supports.filter { $0.type == .rollerY }.map(\.node)
            for nodeID in uniqueValues(in: ineffective) {
                issues.append(ValidationIssue(code: .ineffectiveSupport, nodes: [nodeID]))
            }
        }

        return issues
    }

    /// 一對節點 id（不分先後）。
    private struct NodePair: Hashable {
        let low: Int
        let high: Int

        init(_ a: Int, _ b: Int) {
            low = min(a, b)
            high = max(a, b)
        }
    }

    /// 去掉重複的值，保留第一次出現的順序。
    private static func uniqueValues(in values: [Int]) -> [Int] {
        var seen = Set<Int>()
        return values.filter { seen.insert($0).inserted }
    }

    /// 出現超過一次的值，依第一次出現的順序。
    private static func repeatedValues(in values: [Int]) -> [Int] {
        var counts: [Int: Int] = [:]
        for value in values {
            counts[value, default: 0] += 1
        }
        return uniqueValues(in: values).filter { (counts[$0] ?? 0) > 1 }
    }
}
