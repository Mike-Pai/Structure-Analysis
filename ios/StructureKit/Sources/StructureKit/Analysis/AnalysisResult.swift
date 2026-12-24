/// 一個節點的位移。該種結構不使用的自由度為 0。
public struct NodeDisplacement: Sendable, Hashable, Codable, Identifiable {
    /// 節點 id。
    public let node: Int
    /// x 方向位移（m，向右為正）。
    public let ux: Double
    /// y 方向位移（m，向上為正）。
    public let uy: Double
    /// 轉角（rad，逆時針為正）。
    public let rz: Double

    /// 建立一筆節點位移；位移單位為 m，轉角為 rad。
    public init(node: Int, ux: Double, uy: Double, rz: Double) {
        self.node = node
        self.ux = ux
        self.uy = uy
        self.rz = rz
    }

    /// 以節點 id 作為識別。
    public var id: Int { node }
}

/// 一個支承的反力：支承作用在結構上的力，沿座標軸正向為正。未受拘束的分量為 0。
public struct Reaction: Sendable, Hashable, Codable, Identifiable {
    /// 節點 id。
    public let node: Int
    /// x 方向反力（kN，向右為正）。
    public let rx: Double
    /// y 方向反力（kN，向上為正）。
    public let ry: Double
    /// 反力矩（kN·m，逆時針為正）。
    public let mz: Double

    /// 建立一筆反力；力的單位為 kN，力矩為 kN·m。
    public init(node: Int, rx: Double, ry: Double, mz: Double) {
        self.node = node
        self.rx = rx
        self.ry = ry
        self.mz = mz
    }

    /// 以節點 id 作為識別。
    public var id: Int { node }
}

/// 一支桿件的分析結果。
///
/// 桁架只有 `axial`、`stress` 有值；梁只有剪力與彎矩有值，其餘為 0。
/// 梁的「起點」指 x 較小的那一端，與模型中 `start`／`end` 的先後無關。
public struct MemberResult: Sendable, Hashable, Codable, Identifiable {
    /// 桿件 id。
    public let member: Int
    /// 桿件長度（m）。
    public let length: Double
    /// 軸力（kN，拉力為正、壓力為負）。
    public let axial: Double
    /// 軸向應力（MPa，拉為正）。
    public let stress: Double
    /// x 較小那端的剪力（kN；斷面左側向上、右側向下為正）。
    public let shearStart: Double
    /// x 較小那端的彎矩（kN·m；下緣受拉為正）。
    public let momentStart: Double
    /// x 較大那端的剪力（kN）。
    public let shearEnd: Double
    /// x 較大那端的彎矩（kN·m）。
    public let momentEnd: Double

    /// 建立一筆桿件結果；長度為 m、力為 kN、彎矩為 kN·m、應力為 MPa。
    public init(
        member: Int,
        length: Double,
        axial: Double,
        stress: Double,
        shearStart: Double,
        momentStart: Double,
        shearEnd: Double,
        momentEnd: Double
    ) {
        self.member = member
        self.length = length
        self.axial = axial
        self.stress = stress
        self.shearStart = shearStart
        self.momentStart = momentStart
        self.shearEnd = shearEnd
        self.momentEnd = momentEnd
    }

    /// 以桿件 id 作為識別。
    public var id: Int { member }
}

/// 梁的連續曲線上的一個取樣點。
public struct BeamSample: Sendable, Hashable, Codable {
    /// 位置（m）。
    public let x: Double
    /// 垂直位移（m，向上為正）。
    public let deflection: Double
    /// 轉角（rad，逆時針為正）。
    public let rotation: Double
    /// 彎矩（kN·m，下緣受拉為正）。
    public let moment: Double
    /// 剪力（kN，斷面左側向上、右側向下為正）。
    public let shear: Double
    /// 這個取樣點所屬桿件的 id。
    public let member: Int

    /// 建立一個取樣點；位置與位移為 m、轉角為 rad、彎矩為 kN·m、剪力為 kN。
    public init(x: Double, deflection: Double, rotation: Double, moment: Double, shear: Double, member: Int) {
        self.x = x
        self.deflection = deflection
        self.rotation = rotation
        self.moment = moment
        self.shear = shear
        self.member = member
    }
}

/// 外力加反力的總和；理論上三項都是 0，用來檢查整體平衡。
public struct EquilibriumResidual: Sendable, Hashable, Codable {
    /// ΣFx（kN）。
    public let fx: Double
    /// ΣFy（kN）。
    public let fy: Double
    /// 對原點的力矩和 ΣM（kN·m）。
    public let m: Double

    /// 建立一組殘差；力的單位為 kN，力矩為 kN·m。
    public init(fx: Double, fy: Double, m: Double) {
        self.fx = fx
        self.fy = fy
        self.m = m
    }

    /// 三項中絕對值最大者。
    public var maxAbs: Double {
        max(abs(fx), abs(fy), abs(m))
    }
}

/// 求解失敗的原因。
public enum AnalysisError: Error, Sendable, Hashable {
    /// 模型沒有通過驗證；附帶驗證回報的所有問題（含警告）。
    case invalidModel([ValidationIssue])
    /// 結構不穩定（剛度矩陣奇異）；盡可能指出是哪個節點的哪個自由度缺少拘束。
    case unstable(node: Int?, dof: DOF?)
    /// 計算過程出現非有限數。
    case numerical
}

/// 分析結果。所有數值都是有限數，絕對值小於 1e-12 者一律為 `0.0`。
public struct AnalysisResult: Sendable, Hashable, Codable {
    /// 結構種類。
    public let kind: StructureKind
    /// 每個有連到桿件的節點一筆位移，依模型 `nodes` 的順序。
    public let displacements: [NodeDisplacement]
    /// 每個有支承且有連到桿件的節點一筆反力，依模型 `nodes` 的順序。
    public let reactions: [Reaction]
    /// 每支桿件一筆結果，依模型 `members` 的順序。
    public let members: [MemberResult]
    /// 驗證時發現的警告。
    public let warnings: [ValidationIssue]
    /// 最大位移量（m），給變形圖決定放大倍率用。
    ///
    /// 桁架取各節點位移向量長度的最大值；梁取整條撓度曲線（含跨內）絕對值的最大值。
    public let maxAbsDisplacement: Double

    /// 梁的每一跨，依左端 x 由小到大；桁架為空。
    let beamSegments: [BeamSegment]

    /// 指定節點的位移；節點不存在或沒有連到桿件時回傳 `nil`。
    public func displacement(of nodeID: Int) -> NodeDisplacement? {
        displacements.first { $0.node == nodeID }
    }

    /// 指定節點的反力；該節點沒有支承或沒有連到桿件時回傳 `nil`。
    public func reaction(at nodeID: Int) -> Reaction? {
        reactions.first { $0.node == nodeID }
    }

    /// 指定桿件的結果；桿件不存在時回傳 `nil`。
    public func result(for memberID: Int) -> MemberResult? {
        members.first { $0.member == memberID }
    }

    /// 梁的位移、轉角、彎矩、剪力曲線的取樣點，依 x 由左到右。
    ///
    /// 每支桿件取 `samplesPerMember` 個等距的點，而且一定包含兩端（小於 2 時取 2，大於 10000 時取 10000），
    /// 所以相鄰兩支桿件的交界會有兩個 x 相同的點；集中力作用處這兩點的剪力不同。
    /// 桁架回傳空陣列。
    public func beamSamples(samplesPerMember: Int) -> [BeamSample] {
        let count = min(max(samplesPerMember, 2), 10_000)
        var samples: [BeamSample] = []
        samples.reserveCapacity(beamSegments.count * count)
        for segment in beamSegments {
            for index in 0..<count {
                if index == 0 {
                    samples.append(segment.startSample)
                } else if index == count - 1 {
                    samples.append(segment.endSample)
                } else {
                    samples.append(segment.sample(at: Double(index) / Double(count - 1)))
                }
            }
        }
        return samples
    }

    /// 外力加反力的總和：ΣFx、ΣFy（kN）與對原點的 ΣM（kN·m）。
    ///
    /// `model` 必須是產生這份結果的模型。只計入有連到桿件的節點上、該種結構實際使用的載重分量
    /// （桁架忽略 `m`，梁忽略 `fx`），與求解時相同。
    public func equilibriumResidual(for model: StructureModel) -> EquilibriumResidual {
        var positionByID: [Int: Node] = [:]
        for node in model.nodes where positionByID[node.id] == nil {
            positionByID[node.id] = node
        }
        let analysed = Set(displacements.map(\.node))

        var sumFx = 0.0
        var sumFy = 0.0
        var sumM = 0.0
        for load in model.loads {
            guard analysed.contains(load.node), let node = positionByID[load.node] else { continue }
            let fx = kind == .truss ? load.fx : 0
            let fy = load.fy
            let m = kind == .beam ? load.m : 0
            sumFx += fx
            sumFy += fy
            sumM += node.x * fy - node.y * fx + m
        }
        for reaction in reactions {
            guard let node = positionByID[reaction.node] else { continue }
            sumFx += reaction.rx
            sumFy += reaction.ry
            sumM += node.x * reaction.ry - node.y * reaction.rx + reaction.mz
        }
        return EquilibriumResidual(
            fx: Numeric.positiveZero(sumFx),
            fy: Numeric.positiveZero(sumFy),
            m: Numeric.positiveZero(sumM)
        )
    }
}

/// 梁的一跨：左右兩端的位置、節點位移與端部內力，用來取樣連續曲線。
struct BeamSegment: Sendable, Hashable, Codable {
    /// 桿件 id。
    let member: Int
    /// 左端（x 較小）的 x 座標（m）。
    let startX: Double
    /// 右端的 x 座標（m）。
    let endX: Double
    /// 長度（m）。
    let length: Double
    /// 左端的垂直位移（m）。
    let startDeflection: Double
    /// 左端的轉角（rad）。
    let startRotation: Double
    /// 右端的垂直位移（m）。
    let endDeflection: Double
    /// 右端的轉角（rad）。
    let endRotation: Double
    /// 左端的剪力（kN）。
    let startShear: Double
    /// 左端的彎矩（kN·m）。
    let startMoment: Double
    /// 右端的剪力（kN）。
    let endShear: Double
    /// 右端的彎矩（kN·m）。
    let endMoment: Double

    /// 左端的取樣點（直接使用節點值）。
    var startSample: BeamSample {
        BeamSample(
            x: startX,
            deflection: startDeflection,
            rotation: startRotation,
            moment: startMoment,
            shear: startShear,
            member: member
        )
    }

    /// 右端的取樣點（直接使用節點值）。
    var endSample: BeamSample {
        BeamSample(
            x: endX,
            deflection: endDeflection,
            rotation: endRotation,
            moment: endMoment,
            shear: endShear,
            member: member
        )
    }

    /// 以三次 Hermite 形狀函數計算 `ξ = x / L`（0…1）處的垂直位移（m）。
    func deflection(at xi: Double) -> Double {
        let xi2 = xi * xi
        let xi3 = xi2 * xi
        let n1 = 1 - 3 * xi2 + 2 * xi3
        let n2 = length * (xi - 2 * xi2 + xi3)
        let n3 = 3 * xi2 - 2 * xi3
        let n4 = length * (xi3 - xi2)
        return n1 * startDeflection + n2 * startRotation + n3 * endDeflection + n4 * endRotation
    }

    /// 形狀函數對 x 的導數：`ξ` 處的轉角（rad）。
    func rotation(at xi: Double) -> Double {
        let xi2 = xi * xi
        let d1 = (6 * xi2 - 6 * xi) / length
        let d2 = 1 - 4 * xi + 3 * xi2
        let d3 = (6 * xi - 6 * xi2) / length
        let d4 = 3 * xi2 - 2 * xi
        return d1 * startDeflection + d2 * startRotation + d3 * endDeflection + d4 * endRotation
    }

    /// 跨內 `ξ` 處的取樣點。
    func sample(at xi: Double) -> BeamSample {
        let local = xi * length
        return BeamSample(
            x: Numeric.tidy(startX + xi * (endX - startX)),
            deflection: Numeric.tidy(deflection(at: xi)),
            rotation: Numeric.tidy(rotation(at: xi)),
            moment: Numeric.tidy(startMoment + startShear * local),
            shear: startShear,
            member: member
        )
    }

    /// 這一跨撓度曲線絕對值的最大值（m）：比較兩端與三次曲線在跨內的極值。
    var maxAbsDeflection: Double {
        var result = max(abs(startDeflection), abs(endDeflection))
        // v(ξ) = a0 + a1·ξ + a2·ξ² + a3·ξ³；極值在 v'(ξ) = a1 + 2·a2·ξ + 3·a3·ξ² = 0
        let a1 = length * startRotation
        let a2 = -3 * startDeflection - 2 * length * startRotation + 3 * endDeflection - length * endRotation
        let a3 = 2 * startDeflection + length * startRotation - 2 * endDeflection + length * endRotation
        var roots: [Double] = []
        let qa = 3 * a3
        let qb = 2 * a2
        let qc = a1
        if qa == 0 {
            if qb != 0 { roots.append(-qc / qb) }
        } else {
            let discriminant = qb * qb - 4 * qa * qc
            if discriminant >= 0 {
                // 用不會相消的那個根，再由根的乘積求另一個
                let root = discriminant.squareRoot()
                let q = -0.5 * (qb + (qb < 0 ? -root : root))
                if q != 0 {
                    roots.append(q / qa)
                    roots.append(qc / q)
                } else {
                    roots.append(0)
                }
            }
        }
        for xi in roots where xi > 0 && xi < 1 {
            let value = abs(deflection(at: xi))
            if value.isFinite {
                result = max(result, value)
            }
        }
        return result
    }
}

extension BeamSegment {
    /// 從 JSON 解碼。
    ///
    /// 求解產生的梁段長度一定是正的有限數；外來資料若不是（例如長度為 0），
    /// 取樣時會除以 0 而算出 NaN，所以在這裡就拒絕。
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            member: try container.decode(Int.self, forKey: .member),
            startX: try container.decode(Double.self, forKey: .startX),
            endX: try container.decode(Double.self, forKey: .endX),
            length: try container.decode(Double.self, forKey: .length),
            startDeflection: try container.decode(Double.self, forKey: .startDeflection),
            startRotation: try container.decode(Double.self, forKey: .startRotation),
            endDeflection: try container.decode(Double.self, forKey: .endDeflection),
            endRotation: try container.decode(Double.self, forKey: .endRotation),
            startShear: try container.decode(Double.self, forKey: .startShear),
            startMoment: try container.decode(Double.self, forKey: .startMoment),
            endShear: try container.decode(Double.self, forKey: .endShear),
            endMoment: try container.decode(Double.self, forKey: .endMoment)
        )
        let values = [
            startX, endX, length, startDeflection, startRotation, endDeflection, endRotation,
            startShear, startMoment, endShear, endMoment,
        ]
        guard length > 0, values.allSatisfy(\.isFinite) else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "梁段的長度必須是正數，而且所有數值都必須是有限數。"
                )
            )
        }
    }
}

/// 數值整理的內部工具。
enum Numeric {
    /// 絕對值小於這個門檻的結果一律輸出為 `0.0`。
    static let zeroThreshold = 1e-12

    /// 把絕對值小於 1e-12 的數換成 `0.0`（也消除 `-0.0`）。
    static func tidy(_ value: Double) -> Double {
        abs(value) < zeroThreshold ? 0 : value
    }

    /// 把 `-0.0` 換成 `0.0`，其餘原樣回傳。
    static func positiveZero(_ value: Double) -> Double {
        value == 0 ? 0 : value
    }
}
