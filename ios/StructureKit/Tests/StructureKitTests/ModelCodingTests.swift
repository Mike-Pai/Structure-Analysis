import Foundation
import Testing

@testable import StructureKit

@Suite("模型的 JSON 編解碼")
struct ModelCodingTests {
    @Test("規格第 4 節的 JSON 可以解碼")
    func decodesSpecShape() throws {
        let model = try decodeModel(
            """
            {
              "kind": "truss",
              "nodes":    [ { "id": 1, "x": 0, "y": 0 }, { "id": 2, "x": 3, "y": 4 } ],
              "members":  [ { "id": 1, "start": 1, "end": 2, "E": 210, "A": 12.5, "I": 800 } ],
              "supports": [ { "node": 1, "type": "pin" } ],
              "loads":    [ { "node": 2, "fx": 1.5, "fy": -10, "m": 2 } ]
            }
            """)
        #expect(model.kind == .truss)
        #expect(model.nodes == [Node(id: 1, x: 0, y: 0), Node(id: 2, x: 3, y: 4)])
        #expect(model.members == [Member(id: 1, start: 1, end: 2, elasticModulus: 210, area: 12.5, inertia: 800)])
        #expect(model.supports == [Support(node: 1, type: .pin)])
        #expect(model.loads == [NodalLoad(node: 2, fx: 1.5, fy: -10, m: 2)])
    }

    @Test("每個內建範例編碼後再解碼都與原本相同", arguments: ExampleLibrary.all)
    func roundTrip(example: Example) throws {
        let data = try JSONEncoder().encode(example.model)
        let decoded = try JSONDecoder().decode(StructureModel.self, from: data)
        #expect(decoded == example.model)
    }

    @Test("編碼時桿件性質的鍵是 E、A、I")
    func encodesShortPropertyKeys() throws {
        let member = Member(id: 7, start: 1, end: 2, elasticModulus: 70, area: 3, inertia: 4)
        let data = try JSONEncoder().encode(member)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["id", "start", "end", "E", "A", "I"])
        #expect(object["E"] as? Double == 70)
        #expect(object["A"] as? Double == 3)
        #expect(object["I"] as? Double == 4)
    }

    @Test("編碼後的模型有規格規定的五個鍵")
    func encodesModelKeys() throws {
        let data = try JSONEncoder().encode(ExampleLibrary.posterTruss.model)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["kind", "nodes", "members", "supports", "loads"])
        #expect(object["kind"] as? String == "truss")
        let supports = try #require(object["supports"] as? [[String: Any]])
        #expect(supports.first?["type"] as? String == "pin")
        let loads = try #require(object["loads"] as? [[String: Any]])
        #expect(Set(loads.first?.keys.map { $0 } ?? []) == ["node", "fx", "fy", "m"])
    }

    @Test("桿件缺少 E、A、I 時使用預設值")
    func memberDefaults() throws {
        let model = try decodeModel(
            """
            { "kind": "beam",
              "nodes": [ { "id": 1, "x": 0, "y": 0 }, { "id": 2, "x": 1, "y": 0 } ],
              "members": [ { "id": 1, "start": 1, "end": 2 }, { "id": 2, "start": 2, "end": 1, "A": 25 } ],
              "supports": [], "loads": [] }
            """)
        #expect(model.members[0].elasticModulus == 200)
        #expect(model.members[0].area == 10)
        #expect(model.members[0].inertia == 1000)
        #expect(model.members[1].elasticModulus == 200)
        #expect(model.members[1].area == 25)
        #expect(model.members[1].inertia == 1000)
    }

    @Test("載重缺少 fx、fy、m 時視為 0")
    func loadDefaults() throws {
        let model = try decodeModel(
            """
            { "kind": "truss", "nodes": [ { "id": 1, "x": 0, "y": 0 } ], "members": [], "supports": [],
              "loads": [ { "node": 1, "fy": -3 } ] }
            """)
        #expect(model.loads == [NodalLoad(node: 1, fx: 0, fy: -3, m: 0)])
    }

    @Test("缺少的陣列視為空陣列")
    func missingArrays() throws {
        let model = try decodeModel(#"{ "kind": "beam" }"#)
        #expect(model.kind == .beam)
        #expect(model.nodes.isEmpty)
        #expect(model.members.isEmpty)
        #expect(model.supports.isEmpty)
        #expect(model.loads.isEmpty)
    }

    @Test("同一個節點的多筆載重在讀入時相加")
    func duplicateLoadsAreSummed() throws {
        let model = try decodeModel(
            """
            { "kind": "truss",
              "nodes": [ { "id": 1, "x": 0, "y": 0 }, { "id": 2, "x": 1, "y": 0 } ],
              "members": [], "supports": [],
              "loads": [ { "node": 2, "fx": 1, "fy": -2 }, { "node": 1, "m": 4 }, { "node": 2, "fx": 0.5, "fy": -3, "m": 1 } ] }
            """)
        #expect(model.loads == [NodalLoad(node: 2, fx: 1.5, fy: -5, m: 1), NodalLoad(node: 1, m: 4)])
    }

    @Test("未知的 kind 會解碼失敗")
    func unknownKind() {
        #expect(throws: DecodingError.self) {
            try decodeModel(#"{ "kind": "frame", "nodes": [], "members": [], "supports": [], "loads": [] }"#)
        }
    }

    @Test("缺少 kind 會解碼失敗")
    func missingKind() {
        #expect(throws: DecodingError.self) {
            try decodeModel(#"{ "nodes": [], "members": [], "supports": [], "loads": [] }"#)
        }
    }

    @Test("未知的支承種類會解碼失敗")
    func unknownSupportType() {
        #expect(throws: DecodingError.self) {
            try decodeModel(#"{ "kind": "truss", "supports": [ { "node": 1, "type": "spring" } ] }"#)
        }
    }

    @Test("節點缺少座標、桿件缺少端點都會解碼失敗")
    func missingRequiredFields() {
        #expect(throws: DecodingError.self) {
            try decodeModel(#"{ "kind": "truss", "nodes": [ { "id": 1, "y": 0 } ] }"#)
        }
        #expect(throws: DecodingError.self) {
            try decodeModel(#"{ "kind": "truss", "members": [ { "id": 1, "start": 1 } ] }"#)
        }
        #expect(throws: DecodingError.self) {
            try decodeModel(#"{ "kind": "truss", "loads": [ { "fy": 1 } ] }"#)
        }
    }

    @Test("驗證問題只有 code 也能解碼，嚴重程度由代碼決定")
    func validationIssueDecoding() throws {
        let warning = try JSONDecoder().decode(ValidationIssue.self, from: Data(#"{ "code": "noLoads" }"#.utf8))
        #expect(warning == ValidationIssue(code: .noLoads))
        #expect(warning.severity == .warning)

        let error = try JSONDecoder().decode(
            ValidationIssue.self,
            from: Data(#"{ "code": "missingNode", "severity": "warning", "nodes": [9], "members": [2] }"#.utf8)
        )
        #expect(error.severity == .error)
        #expect(error.nodes == [9])
        #expect(error.members == [2])

        let roundTripped = try JSONDecoder().decode(ValidationIssue.self, from: JSONEncoder().encode(error))
        #expect(roundTripped == error)
    }

    @Test("分析結果編碼後有規格第 7 節的鍵，解碼後仍可取樣")
    func analysisResultRoundTrip() throws {
        let result = try Analysis.solve(ExampleLibrary.twoSpanBeam.model)
        let data = try JSONEncoder().encode(result)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys).isSuperset(of: ["displacements", "reactions", "members", "warnings"]))
        let members = try #require(object["members"] as? [[String: Any]])
        #expect(
            Set(members.first?.keys.map { $0 } ?? [])
                == ["member", "length", "axial", "stress", "shearStart", "momentStart", "shearEnd", "momentEnd"]
        )
        let displacements = try #require(object["displacements"] as? [[String: Any]])
        #expect(Set(displacements.first?.keys.map { $0 } ?? []) == ["node", "ux", "uy", "rz"])
        let reactions = try #require(object["reactions"] as? [[String: Any]])
        #expect(Set(reactions.first?.keys.map { $0 } ?? []) == ["node", "rx", "ry", "mz"])

        let decoded = try JSONDecoder().decode(AnalysisResult.self, from: data)
        #expect(decoded == result)
        #expect(decoded.beamSamples(samplesPerMember: 5) == result.beamSamples(samplesPerMember: 5))
    }

    @Test("解碼分析結果：梁段長度不是正數時拒絕，不會讓取樣算出 NaN")
    func corruptBeamSegmentIsRejected() throws {
        let result = try Analysis.solve(ExampleLibrary.cantileverBeam.model)
        let encoded = try JSONEncoder().encode(result)
        var object = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var segments = try #require(object["beamSegments"] as? [[String: Any]])
        #expect(segments.count == 1)

        for length in [0.0, -2.0] {
            segments[0]["length"] = length
            object["beamSegments"] = segments
            let data = try JSONSerialization.data(withJSONObject: object)
            #expect(throws: DecodingError.self) {
                try JSONDecoder().decode(AnalysisResult.self, from: data)
            }
        }

        // 長度是正數就照常解碼，取樣值都是有限數
        segments[0]["length"] = 0.5
        object["beamSegments"] = segments
        let shortened = try JSONDecoder().decode(
            AnalysisResult.self,
            from: try JSONSerialization.data(withJSONObject: object)
        )
        let samples = shortened.beamSamples(samplesPerMember: 9)
        #expect(samples.count == 9)
        #expect(samples.allSatisfy { $0.deflection.isFinite && $0.rotation.isFinite && $0.moment.isFinite })
    }
}

@Suite("模型查詢")
struct ModelQueryTests {
    private let model = StructureModel(
        kind: .truss,
        nodes: [
            Node(id: 10, x: -1, y: 2), Node(id: 4, x: 3, y: -2), Node(id: 7, x: 3, y: 1), Node(id: 20, x: 0, y: 0),
        ],
        members: [Member(id: 5, start: 10, end: 4), Member(id: 2, start: 7, end: 4)],
        supports: [Support(node: 10, type: .pin)],
        loads: [NodalLoad(node: 7, fx: 1, fy: 2, m: 3)]
    )

    @Test("依 id 查節點與桿件")
    func lookups() {
        #expect(model.node(id: 4) == Node(id: 4, x: 3, y: -2))
        #expect(model.node(id: 1) == nil)
        #expect(model.member(id: 2)?.start == 7)
        #expect(model.member(id: 1) == nil)
        #expect(model.member(between: 4, and: 10)?.id == 5)
        #expect(model.member(between: 10, and: 4)?.id == 5)
        #expect(model.member(between: 10, and: 7) == nil)
        #expect(model.members(connectedTo: 4).map(\.id) == [5, 2])
        #expect(model.members(connectedTo: 20).isEmpty)
    }

    @Test("查支承與載重")
    func attachments() {
        #expect(model.support(at: 10)?.type == .pin)
        #expect(model.support(at: 4) == nil)
        #expect(model.load(at: 7) == NodalLoad(node: 7, fx: 1, fy: 2, m: 3))
        #expect(model.load(at: 10) == nil)
    }

    @Test("同一個節點有多筆載重時，load(at:) 回傳總和")
    func loadSumsDuplicates() {
        var copy = model
        copy.loads.append(NodalLoad(node: 7, fx: 0.5, fy: -2, m: 1))
        #expect(copy.load(at: 7) == NodalLoad(node: 7, fx: 1.5, fy: 0, m: 4))
    }

    @Test("桿件長度")
    func lengths() throws {
        let diagonal = try #require(model.length(of: 5))
        #expect(isClose(diagonal, (16.0 + 16.0).squareRoot()))
        #expect(model.length(of: 2) == 3)
        #expect(model.length(of: 99) == nil)
        #expect(model.length(of: Member(id: 1, start: 10, end: 99)) == nil)
        let detached = try #require(model.length(of: Member(id: 1, start: 20, end: 7)))
        #expect(isClose(detached, (9.0 + 1.0).squareRoot()))
    }

    @Test("包圍盒")
    func bounds() throws {
        let bounds = try #require(model.bounds)
        #expect(bounds == ModelBounds(minX: -1, minY: -2, maxX: 3, maxY: 2))
        #expect(bounds.width == 4)
        #expect(bounds.height == 4)
        #expect(bounds.midX == 1)
        #expect(bounds.midY == 0)
        #expect(StructureModel(kind: .truss).bounds == nil)

        let single = StructureModel(kind: .beam, nodes: [Node(id: 1, x: 2.5)])
        #expect(single.bounds == ModelBounds(minX: 2.5, minY: 0, maxX: 2.5, maxY: 0))
    }

    @Test("包圍盒不計入非有限數的座標")
    func boundsIgnoresNonFinite() {
        var copy = model
        copy.nodes.append(Node(id: 30, x: .infinity, y: .nan))
        #expect(copy.bounds == model.bounds)
    }

    @Test("顯示編號是陣列中的位置加一")
    func displayNumbers() {
        #expect(model.displayNumber(ofNode: 10) == 1)
        #expect(model.displayNumber(ofNode: 20) == 4)
        #expect(model.displayNumber(ofNode: 1) == nil)
        #expect(model.displayNumber(ofMember: 5) == 1)
        #expect(model.displayNumber(ofMember: 2) == 2)
        #expect(model.displayNumber(ofMember: 1) == nil)
    }

    @Test("節點是否連到桿件")
    func connectivity() {
        #expect(model.isConnected(10))
        #expect(model.isConnected(4))
        #expect(!model.isConnected(20))
        #expect(!model.isConnected(999))
    }

    @Test("桿件的剛度換算與端點工具")
    func memberHelpers() {
        let member = Member(id: 1, start: 3, end: 8)
        #expect(member.axialRigidity == 200_000)
        #expect(member.flexuralRigidity == 2000)
        #expect(member.connects(3) && member.connects(8) && !member.connects(1))
        #expect(member.connects(8, 3) && member.connects(3, 8) && !member.connects(3, 3))
        #expect(member.otherEnd(from: 3) == 8)
        #expect(member.otherEnd(from: 8) == 3)
        #expect(member.otherEnd(from: 1) == nil)
    }

    @Test("支承拘束的自由度：桁架")
    func trussRestraints() {
        let expected: [SupportType: Set<DOF>] = [
            .pin: [.ux, .uy], .rollerX: [.uy], .rollerY: [.ux], .fixed: [.ux, .uy],
        ]
        for type in SupportType.allCases {
            for dof in DOF.allCases {
                #expect(type.restrains(dof, in: .truss) == (expected[type]?.contains(dof) ?? false), "\(type) \(dof)")
            }
            #expect(Set(type.restrainedDOFs(in: .truss)) == expected[type])
            #expect(type.isEffective(in: .truss))
        }
    }

    @Test("支承拘束的自由度：梁")
    func beamRestraints() {
        let expected: [SupportType: Set<DOF>] = [
            .pin: [.uy], .rollerX: [.uy], .rollerY: [], .fixed: [.uy, .rz],
        ]
        for type in SupportType.allCases {
            for dof in DOF.allCases {
                #expect(type.restrains(dof, in: .beam) == (expected[type]?.contains(dof) ?? false), "\(type) \(dof)")
            }
            #expect(Set(type.restrainedDOFs(in: .beam)) == expected[type])
            #expect(type.isEffective(in: .beam) == (type != .rollerY))
        }
        #expect(SupportType.fixed.restrainedDOFs(in: .beam) == [.uy, .rz])
        #expect(StructureKind.truss.activeDOFs == [.ux, .uy])
        #expect(StructureKind.beam.activeDOFs == [.uy, .rz])
    }
}
