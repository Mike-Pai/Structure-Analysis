/// 新增節點的結果。
public enum NodeInsertion: Sendable, Hashable {
    /// 已新增節點；附帶新節點的 id。
    case added(Int)
    /// 該位置已經有節點，沒有新增；附帶既有節點的 id。
    case existing(Int)
    /// 沒有新增：座標不是有限數，或對不是梁的模型呼叫了梁專用的方法。
    case rejected

    /// 新增的或既有的節點 id；被拒絕時為 `nil`。
    public var id: Int? {
        switch self {
        case .added(let id), .existing(let id): id
        case .rejected: nil
        }
    }

    /// 是否真的新增了節點。
    public var isNew: Bool {
        if case .added = self { true } else { false }
    }
}

/// 編輯操作被拒絕的原因。
public enum EditError: Error, Sendable, Hashable {
    /// 桿件的兩端是同一個節點。
    case sameNode
    /// 指定的節點不存在。
    case missingNode
    /// 這兩個節點之間已經有桿件；附帶既有桿件的 id。
    case duplicateMember(existing: Int)
}

// MARK: - 一般編輯操作

extension StructureModel {
    /// 新增節點（座標單位 m）。
    ///
    /// 與既有節點的距離小於 1e-9 m 時視為同一點，不新增並回傳 `.existing`。
    /// 座標不是有限數時回傳 `.rejected`。梁請改用 `addBeamNode(x:)`。
    @discardableResult
    public mutating func addNode(x: Double, y: Double) -> NodeInsertion {
        guard x.isFinite, y.isFinite else { return .rejected }
        if let existing = nodes.first(where: { isCoincident($0, x, y) }) {
            return .existing(existing.id)
        }
        let id = nextNodeID
        nodes.append(Node(id: id, x: x, y: y))
        return .added(id)
    }

    /// 在兩個節點之間新增桿件，使用預設的 E、A、I；成功時回傳新桿件的 id。
    @discardableResult
    public mutating func addMember(from start: Int, to end: Int) -> Result<Int, EditError> {
        guard start != end else { return .failure(.sameNode) }
        guard node(id: start) != nil, node(id: end) != nil else { return .failure(.missingNode) }
        if let existing = member(between: start, and: end) {
            return .failure(.duplicateMember(existing: existing.id))
        }
        let id = nextMemberID
        members.append(Member(id: id, start: start, end: end))
        return .success(id)
    }

    /// 刪除節點，連帶刪除相連的桿件與該節點的支承、載重。節點不存在時回傳 `false`。
    @discardableResult
    public mutating func removeNode(_ id: Int) -> Bool {
        guard nodes.contains(where: { $0.id == id }) else { return false }
        nodes.removeAll { $0.id == id }
        members.removeAll { $0.connects(id) }
        supports.removeAll { $0.node == id }
        loads.removeAll { $0.node == id }
        return true
    }

    /// 刪除桿件；節點、支承與載重不受影響。桿件不存在時回傳 `false`。
    @discardableResult
    public mutating func removeMember(_ id: Int) -> Bool {
        guard members.contains(where: { $0.id == id }) else { return false }
        members.removeAll { $0.id == id }
        return true
    }

    /// 把節點移到新位置（座標單位 m）。
    ///
    /// 節點不存在、座標不是有限數，或新位置與其他節點的距離小於 1e-9 m 時拒絕並回傳 `false`。
    @discardableResult
    public mutating func moveNode(_ id: Int, toX x: Double, y: Double) -> Bool {
        guard x.isFinite, y.isFinite, let index = nodes.firstIndex(where: { $0.id == id }) else {
            return false
        }
        if nodes.contains(where: { $0.id != id && isCoincident($0, x, y) }) {
            return false
        }
        nodes[index].x = x
        nodes[index].y = y
        return true
    }

    /// 設定節點上的支承；傳入 `nil` 表示移除。節點不存在時不做任何事並回傳 `false`。
    @discardableResult
    public mutating func setSupport(_ type: SupportType?, at nodeID: Int) -> Bool {
        guard node(id: nodeID) != nil else { return false }
        // 先清掉這個節點原有的支承（正常情況最多一筆），再放回原本的位置
        let position = supports.firstIndex { $0.node == nodeID }
        supports.removeAll { $0.node == nodeID }
        if let type {
            supports.insert(Support(node: nodeID, type: type), at: position ?? supports.count)
        }
        return true
    }

    /// 設定節點上的載重（力為 kN、彎矩為 kN·m）；三個分量全為 0 時移除該筆載重。
    ///
    /// 節點不存在，或任何一個分量不是有限數（NaN、無限大）時不做任何事並回傳 `false`；
    /// 這樣經由編輯操作得到的模型一定能編碼成 JSON。
    @discardableResult
    public mutating func setLoad(fx: Double = 0, fy: Double = 0, m: Double = 0, at nodeID: Int) -> Bool {
        guard fx.isFinite, fy.isFinite, m.isFinite, node(id: nodeID) != nil else { return false }
        // 先清掉這個節點原有的載重（正常情況最多一筆），再放回原本的位置
        let position = loads.firstIndex { $0.node == nodeID }
        loads.removeAll { $0.node == nodeID }
        let load = NodalLoad(node: nodeID, fx: fx, fy: fy, m: m)
        if !load.isZero {
            loads.insert(load, at: position ?? loads.count)
        }
        return true
    }

    /// 修改桿件的 E（GPa）、A（cm²）、I（cm⁴）；傳入 `nil` 的項目維持不變。
    ///
    /// 桿件不存在，或有任何一個傳入的數值不是有限數（NaN、無限大）時，整筆都不修改並回傳 `false`。
    /// 數值的正負是否合理（例如 A ≤ 0）不在這裡檢查，由 ``ModelValidator`` 回報。
    @discardableResult
    public mutating func updateMember(
        _ id: Int,
        elasticModulus: Double? = nil,
        area: Double? = nil,
        inertia: Double? = nil
    ) -> Bool {
        guard [elasticModulus, area, inertia].allSatisfy({ $0?.isFinite ?? true }),
            let index = members.firstIndex(where: { $0.id == id })
        else { return false }
        if let elasticModulus { members[index].elasticModulus = elasticModulus }
        if let area { members[index].area = area }
        if let inertia { members[index].inertia = inertia }
        return true
    }
}

// MARK: - 梁專用編輯操作

extension StructureModel {
    /// 在梁上的位置 x（m）新增節點，維持「節點依 x 由小到大排序、相鄰節點以一跨相連」。
    ///
    /// - 沒有節點時新增第一個節點。
    /// - x 與既有節點相距小於 1e-9 m 時不新增，回傳 `.existing`。
    /// - x 落在既有的一跨之內時，把該跨一分為二，兩段都沿用原跨的 E、A、I。
    /// - x 在梁的任一端之外時，新增節點並接上一支新桿件，沿用最近那一跨的 E、A、I；
    ///   還沒有任何桿件時使用預設值。
    ///
    /// 新節點的 y 一律為 0。模型不是梁或 x 不是有限數時回傳 `.rejected`。
    @discardableResult
    public mutating func addBeamNode(x: Double) -> NodeInsertion {
        guard kind == .beam, x.isFinite else { return .rejected }
        let tolerance = ModelDefaults.coincidenceTolerance
        if let existing = nodes.first(where: { abs($0.x - x) < tolerance }) {
            return .existing(existing.id)
        }

        let newID = nextNodeID
        let newNode = Node(id: newID, x: x, y: 0)

        if let spanIndex = members.firstIndex(where: { spanContains($0, x: x) }),
            let ends = orderedEnds(of: members[spanIndex])
        {
            // 把這一跨一分為二：原桿件變成左段，新桿件是右段
            let original = members[spanIndex]
            members[spanIndex].start = ends.left.id
            members[spanIndex].end = newID
            let rightPart = Member(
                id: nextMemberID,
                start: newID,
                end: ends.right.id,
                elasticModulus: original.elasticModulus,
                area: original.area,
                inertia: original.inertia
            )
            members.insert(rightPart, at: spanIndex + 1)
        } else if let leftmost = extremeNode(rightmost: false), x < leftmost.x {
            members.append(beamMember(from: newID, to: leftmost.id, inheritingNear: x))
        } else if let rightmost = extremeNode(rightmost: true), x > rightmost.x {
            members.append(beamMember(from: rightmost.id, to: newID, inheritingNear: x))
        }
        // 其餘情況：x 落在兩個沒有以桿件相連的節點之間，只新增節點

        nodes.append(newNode)
        sortBeamArrays()
        return .added(newID)
    }

    /// 刪除梁上的節點，連帶刪除它的支承與載重。
    ///
    /// - 中間節點：把左右兩跨併成一跨，沿用左跨的 id 與 E、A、I。
    /// - 端點：刪掉端跨。
    ///
    /// 模型不是梁或節點不存在時回傳 `false`。
    @discardableResult
    public mutating func removeBeamNode(_ id: Int) -> Bool {
        guard kind == .beam, let target = node(id: id) else { return false }

        let connected = members(connectedTo: id)
        var leftSpans: [(member: Member, far: Int)] = []
        var rightSpans: [(member: Member, far: Int)] = []
        for member in connected {
            guard let farID = member.otherEnd(from: id), let far = node(id: farID) else { continue }
            if far.x < target.x {
                leftSpans.append((member, farID))
            } else if far.x > target.x {
                rightSpans.append((member, farID))
            }
        }

        if connected.count == 2, let left = leftSpans.first, let right = rightSpans.first,
            member(between: left.far, and: right.far) == nil,
            let leftIndex = members.firstIndex(where: { $0.id == left.member.id })
        {
            // 併成一跨：左跨延伸到右跨的遠端
            members[leftIndex].start = left.far
            members[leftIndex].end = right.far
            members.removeAll { $0.id == right.member.id }
        }
        // removeNode 會刪掉仍接在這個節點上的桿件（端點的端跨），以及支承與載重
        removeNode(id)
        sortBeamArrays()
        return true
    }

    /// 把梁上的節點移到位置 x（m），y 設為 0。
    ///
    /// 不可越過或碰到相鄰節點（必須與左右相鄰節點各相距至少 1e-9 m）。
    /// 模型不是梁、節點不存在、x 不是有限數或違反上述限制時拒絕並回傳 `false`。
    @discardableResult
    public mutating func moveBeamNode(_ id: Int, toX x: Double) -> Bool {
        guard kind == .beam, x.isFinite, let index = nodes.firstIndex(where: { $0.id == id }) else {
            return false
        }
        let tolerance = ModelDefaults.coincidenceTolerance
        let current = nodes[index].x
        var lowerBound = -Double.infinity
        var upperBound = Double.infinity
        for (otherIndex, other) in nodes.enumerated() where otherIndex != index {
            if other.x <= current {
                lowerBound = max(lowerBound, other.x)
            } else {
                upperBound = min(upperBound, other.x)
            }
        }
        guard x - lowerBound >= tolerance, upperBound - x >= tolerance else { return false }
        nodes[index].x = x
        nodes[index].y = 0
        sortBeamArrays()
        return true
    }
}

// MARK: - 內部工具

extension StructureModel {
    /// 下一個節點 id：現有最大 id + 1，從 1 開始。
    var nextNodeID: Int {
        Self.nextID(after: nodes.map(\.id))
    }

    /// 下一個桿件 id：現有最大 id + 1，從 1 開始。
    var nextMemberID: Int {
        Self.nextID(after: members.map(\.id))
    }

    /// 取「現有最大 id + 1」；最大 id 已是 `Int.max` 時改取最小的未使用正整數。
    static func nextID(after ids: [Int]) -> Int {
        let highest = ids.reduce(0) { max($0, $1) }
        let (next, overflow) = highest.addingReportingOverflow(1)
        if !overflow { return next }
        let used = Set(ids)
        var candidate = 1
        while used.contains(candidate) {
            candidate += 1
        }
        return candidate
    }

    private func isCoincident(_ node: Node, _ x: Double, _ y: Double) -> Bool {
        Geometry.distance(node.x, node.y, x, y) < ModelDefaults.coincidenceTolerance
    }

    /// 桿件兩端的節點，依 x 由小到大；任一端不存在時回傳 `nil`。
    private func orderedEnds(of member: Member) -> (left: Node, right: Node)? {
        guard let start = node(id: member.start), let end = node(id: member.end) else { return nil }
        return start.x <= end.x ? (start, end) : (end, start)
    }

    /// x 是否嚴格落在桿件兩端之間。
    private func spanContains(_ member: Member, x: Double) -> Bool {
        guard let ends = orderedEnds(of: member) else { return false }
        return ends.left.x < x && x < ends.right.x
    }

    /// x 最小或最大的節點。
    private func extremeNode(rightmost: Bool) -> Node? {
        let finite = nodes.filter { $0.x.isFinite }
        return rightmost ? finite.max { $0.x < $1.x } : finite.min { $0.x < $1.x }
    }

    /// 建立一支梁的新桿件，E、A、I 沿用離 x 最近的那一跨；沒有任何桿件時用預設值。
    private func beamMember(from start: Int, to end: Int, inheritingNear x: Double) -> Member {
        var nearest: (member: Member, distance: Double)?
        for member in members {
            guard let ends = orderedEnds(of: member) else { continue }
            let distance = max(ends.left.x - x, x - ends.right.x, 0)
            guard distance.isFinite else { continue }
            if let best = nearest, best.distance <= distance { continue }
            nearest = (member, distance)
        }
        guard let source = nearest?.member else {
            return Member(id: nextMemberID, start: start, end: end)
        }
        return Member(
            id: nextMemberID,
            start: start,
            end: end,
            elasticModulus: source.elasticModulus,
            area: source.area,
            inertia: source.inertia
        )
    }

    /// 讓梁的節點依 x 由小到大排列、桿件依左端 x 由小到大排列（穩定排序）。
    private mutating func sortBeamArrays() {
        func key(_ value: Double) -> Double {
            value.isNaN ? .infinity : value
        }

        nodes = nodes.enumerated()
            .sorted { (key($0.element.x), $0.offset) < (key($1.element.x), $1.offset) }
            .map(\.element)

        var positionByID: [Int: Double] = [:]
        for node in nodes where positionByID[node.id] == nil {
            positionByID[node.id] = node.x
        }
        func leftEnd(_ member: Member) -> Double {
            guard let start = positionByID[member.start], let end = positionByID[member.end] else {
                return .infinity
            }
            return min(key(start), key(end))
        }
        members = members.enumerated()
            .sorted { (leftEnd($0.element), $0.offset) < (leftEnd($1.element), $1.offset) }
            .map(\.element)
    }
}
