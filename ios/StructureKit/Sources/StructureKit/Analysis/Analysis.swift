/// 直接剛度法求解。
public enum Analysis {
    /// 求解模型，回傳節點位移（m、rad）、反力（kN、kN·m）與桿件內力（kN、kN·m、MPa）。
    ///
    /// 流程依核心規格第 6 節：先驗證，只對有連到桿件的節點編自由度，組裝剛度矩陣，
    /// 以部分選主元的高斯消去解自由自由度，再算反力與桿件結果。
    ///
    /// - Throws: ``AnalysisError/invalidModel(_:)``（驗證有錯誤）、
    ///   ``AnalysisError/unstable(node:dof:)``（結構不穩定）、
    ///   ``AnalysisError/numerical``（出現非有限數）。
    public static func solve(_ model: StructureModel) throws(AnalysisError) -> AnalysisResult {
        let issues = ModelValidator.validate(model)
        if issues.hasErrors {
            throw .invalidModel(issues)
        }

        let kind = model.kind
        let nodeDOFs = kind.activeDOFs
        let dofsPerNode = nodeDOFs.count

        // 只對有連到桿件的節點編自由度，依 nodes 的順序
        var connected = Set<Int>()
        for member in model.members {
            connected.insert(member.start)
            connected.insert(member.end)
        }
        let activeNodes = model.nodes.filter { connected.contains($0.id) }
        var indexByID: [Int: Int] = [:]
        indexByID.reserveCapacity(activeNodes.count)
        for (index, node) in activeNodes.enumerated() {
            indexByID[node.id] = index
        }

        let size = activeNodes.count * dofsPerNode
        var stiffness = [Double](repeating: 0, count: size * size)
        var force = [Double](repeating: 0, count: size)

        // 組裝剛度矩陣
        var elements: [Element] = []
        elements.reserveCapacity(model.members.count)
        for member in model.members {
            guard let startIndex = indexByID[member.start], let endIndex = indexByID[member.end] else {
                throw .invalidModel(issues)
            }
            let element = Element(
                member: member,
                start: activeNodes[startIndex],
                startIndex: startIndex,
                end: activeNodes[endIndex],
                endIndex: endIndex,
                kind: kind
            )
            for row in 0..<4 {
                for column in 0..<4 {
                    stiffness[element.dofs[row] * size + element.dofs[column]] += element.stiffness[row * 4 + column]
                }
            }
            elements.append(element)
        }

        // 組裝載重向量；同一個節點的多筆載重相加，該種結構不使用的分量忽略
        for load in model.loads {
            guard let index = indexByID[load.node] else { continue }
            switch kind {
            case .truss:
                force[index * dofsPerNode] += load.fx
                force[index * dofsPerNode + 1] += load.fy
            case .beam:
                force[index * dofsPerNode] += load.fy
                force[index * dofsPerNode + 1] += load.m
            }
        }

        guard stiffness.allSatisfy(\.isFinite), force.allSatisfy(\.isFinite) else {
            throw .numerical
        }

        // 拘束條件
        var isRestrained = [Bool](repeating: false, count: size)
        var supportByNode: [Int: Support] = [:]
        for support in model.supports {
            guard let index = indexByID[support.node] else { continue }
            supportByNode[support.node] = support
            for (offset, dof) in nodeDOFs.enumerated() where support.type.restrains(dof, in: kind) {
                isRestrained[index * dofsPerNode + offset] = true
            }
        }
        let free = (0..<size).filter { !isRestrained[$0] }

        // 解 K_ff · D_f = F_f（K_ff 為 0×0 時位移全為 0）
        var reduced = [Double](repeating: 0, count: free.count * free.count)
        var reducedForce = [Double](repeating: 0, count: free.count)
        for (row, globalRow) in free.enumerated() {
            reducedForce[row] = force[globalRow]
            for (column, globalColumn) in free.enumerated() {
                reduced[row * free.count + column] = stiffness[globalRow * size + globalColumn]
            }
        }

        let solution: [Double]
        do throws(LinearSolver.Failure) {
            solution = try LinearSolver.solve(matrix: reduced, rhs: reducedForce, dimension: free.count)
        } catch {
            switch error {
            case .singular(let column):
                guard free.indices.contains(column) else { throw .unstable(node: nil, dof: nil) }
                let dof = free[column]
                throw .unstable(node: activeNodes[dof / dofsPerNode].id, dof: nodeDOFs[dof % dofsPerNode])
            case .dimensionMismatch:
                throw .numerical
            }
        }

        var displacement = [Double](repeating: 0, count: size)
        for (index, dof) in free.enumerated() {
            displacement[dof] = solution[index]
        }

        // 所有輸出都要經過這裡：檢查是否為有限數，並把極小值整理成 0.0
        var allFinite = true
        func output(_ value: Double) -> Double {
            if !value.isFinite {
                allFinite = false
            }
            return Numeric.tidy(value)
        }

        var displacements: [NodeDisplacement] = []
        displacements.reserveCapacity(activeNodes.count)
        for (index, node) in activeNodes.enumerated() {
            let first = output(displacement[index * dofsPerNode])
            let second = output(displacement[index * dofsPerNode + 1])
            switch kind {
            case .truss:
                displacements.append(NodeDisplacement(node: node.id, ux: first, uy: second, rz: 0))
            case .beam:
                displacements.append(NodeDisplacement(node: node.id, ux: 0, uy: first, rz: second))
            }
        }

        // 反力 R = K·D − F（只取受拘束的自由度）
        var reactions: [Reaction] = []
        for (index, node) in activeNodes.enumerated() where supportByNode[node.id] != nil {
            var components = [0.0, 0.0]
            for offset in 0..<dofsPerNode {
                let dof = index * dofsPerNode + offset
                guard isRestrained[dof] else { continue }
                var sum = 0.0
                for column in 0..<size {
                    sum += stiffness[dof * size + column] * displacement[column]
                }
                components[offset] = output(sum - force[dof])
            }
            switch kind {
            case .truss:
                reactions.append(Reaction(node: node.id, rx: components[0], ry: components[1], mz: 0))
            case .beam:
                reactions.append(Reaction(node: node.id, rx: 0, ry: components[0], mz: components[1]))
            }
        }

        // 桿件結果
        var memberResults: [MemberResult] = []
        memberResults.reserveCapacity(elements.count)
        var segments: [BeamSegment] = []
        for element in elements {
            let local = element.dofs.map { displacement[$0] }
            let length = output(element.length)
            switch element.detail {
            case .truss(let cosine, let sine, let stiffnessPerLength, let area):
                let elongation = -cosine * local[0] - sine * local[1] + cosine * local[2] + sine * local[3]
                let axial = stiffnessPerLength * elongation
                memberResults.append(
                    MemberResult(
                        member: element.memberID,
                        length: length,
                        axial: output(axial),
                        stress: output(axial * 10 / area),
                        shearStart: 0,
                        momentStart: 0,
                        shearEnd: 0,
                        momentEnd: 0
                    )
                )
            case .beam(let leftX, let rightX):
                // 節點對元素的端力 [Fyi, Mi, Fyj, Mj] = k·d
                var endForces = [0.0, 0.0, 0.0, 0.0]
                for row in 0..<4 {
                    for column in 0..<4 {
                        endForces[row] += element.stiffness[row * 4 + column] * local[column]
                    }
                }
                let result = MemberResult(
                    member: element.memberID,
                    length: length,
                    axial: 0,
                    stress: 0,
                    shearStart: output(endForces[0]),
                    momentStart: output(-endForces[1]),
                    shearEnd: output(-endForces[2]),
                    momentEnd: output(endForces[3])
                )
                memberResults.append(result)
                segments.append(
                    BeamSegment(
                        member: element.memberID,
                        startX: output(leftX),
                        endX: output(rightX),
                        length: length,
                        startDeflection: output(local[0]),
                        startRotation: output(local[1]),
                        endDeflection: output(local[2]),
                        endRotation: output(local[3]),
                        startShear: result.shearStart,
                        startMoment: result.momentStart,
                        endShear: result.shearEnd,
                        endMoment: result.momentEnd
                    )
                )
            }
        }

        // 梁的各跨依左端 x 由小到大排列（穩定排序）
        segments = segments.enumerated()
            .sorted { ($0.element.startX, $0.offset) < ($1.element.startX, $1.offset) }
            .map(\.element)

        let maxAbsDisplacement: Double
        switch kind {
        case .truss:
            maxAbsDisplacement = displacements.reduce(0) { max($0, Geometry.distance(0, 0, $1.ux, $1.uy)) }
        case .beam:
            maxAbsDisplacement = segments.reduce(0) { max($0, $1.maxAbsDeflection) }
        }

        let result = AnalysisResult(
            kind: kind,
            displacements: displacements,
            reactions: reactions,
            members: memberResults,
            warnings: issues.warnings,
            maxAbsDisplacement: output(maxAbsDisplacement),
            beamSegments: segments
        )
        guard allFinite else { throw .numerical }
        return result
    }
}

/// 一支元素在全域座標下的剛度與幾何資料。
private struct Element {
    /// 依結構種類而異的資料。
    enum Detail {
        /// 桁架：方向餘弦、`EA/L`（kN/m）與斷面積（cm²）。
        case truss(cosine: Double, sine: Double, stiffnessPerLength: Double, area: Double)
        /// 梁：左端與右端的 x 座標（m）。
        case beam(leftX: Double, rightX: Double)
    }

    /// 桿件 id。
    let memberID: Int
    /// 長度（m）。
    let length: Double
    /// 四個自由度在全域向量中的編號。
    let dofs: [Int]
    /// 4×4 的元素剛度矩陣（全域座標，列優先）。
    let stiffness: [Double]
    /// 依結構種類而異的資料。
    let detail: Detail

    init(member: Member, start: Node, startIndex: Int, end: Node, endIndex: Int, kind: StructureKind) {
        memberID = member.id
        let length = Geometry.distance(start, end)
        self.length = length

        switch kind {
        case .truss:
            let c = (end.x - start.x) / length
            let s = (end.y - start.y) / length
            let k = member.axialRigidity / length
            dofs = [startIndex * 2, startIndex * 2 + 1, endIndex * 2, endIndex * 2 + 1]
            stiffness = [
                k * c * c, k * c * s, -k * c * c, -k * c * s,
                k * c * s, k * s * s, -k * c * s, -k * s * s,
                -k * c * c, -k * c * s, k * c * c, k * c * s,
                -k * c * s, -k * s * s, k * c * s, k * s * s,
            ]
            detail = .truss(cosine: c, sine: s, stiffnessPerLength: k, area: member.area)

        case .beam:
            // 一律以 x 較小的節點為左端
            let startIsLeft = start.x <= end.x
            let left = startIsLeft ? start : end
            let right = startIsLeft ? end : start
            let leftIndex = startIsLeft ? startIndex : endIndex
            let rightIndex = startIsLeft ? endIndex : startIndex
            let k = member.flexuralRigidity / (length * length * length)
            let l = length
            dofs = [leftIndex * 2, leftIndex * 2 + 1, rightIndex * 2, rightIndex * 2 + 1]
            stiffness = [
                12 * k, 6 * l * k, -12 * k, 6 * l * k,
                6 * l * k, 4 * l * l * k, -6 * l * k, 2 * l * l * k,
                -12 * k, -6 * l * k, 12 * k, -6 * l * k,
                6 * l * k, 2 * l * l * k, -6 * l * k, 4 * l * l * k,
            ]
            detail = .beam(leftX: left.x, rightX: right.x)
        }
    }
}
