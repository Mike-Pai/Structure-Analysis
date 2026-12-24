import Foundation
import Testing

@testable import StructureKit

// MARK: - 基準檔的內容

/// `fixtures/cases.json` 中一個案例的期望結果（核心規格第 8 節）。
///
/// `displacements`、`reactions`、`members` 的每一筆都保留成「欄位名稱 → 數值」，
/// 這樣基準列出的每個數值欄位都會被比對；出現測試不認得的欄位時會失敗，而不是被忽略。
struct FixtureExpectation: Decodable, Sendable {
    /// `ok`、`invalid` 或 `unstable`。
    var status: String
    /// 期望的節點位移；每筆有 `node` 與要比對的欄位。
    var displacements: [[String: Double]]
    /// 期望的反力；每筆有 `node` 與要比對的欄位。
    var reactions: [[String: Double]]
    /// 期望的桿件結果；每筆有 `member` 與要比對的欄位。
    var members: [[String: Double]]
    /// 必須出現的警告代碼。
    var warnings: [String]
    /// 必須出現的錯誤代碼（可以多不可以少）。
    var errors: [String]

    private enum CodingKeys: String, CodingKey {
        case status, displacements, reactions, members, warnings, errors
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        status = try container.decode(String.self, forKey: .status)
        displacements = try container.decodeIfPresent([[String: Double]].self, forKey: .displacements) ?? []
        reactions = try container.decodeIfPresent([[String: Double]].self, forKey: .reactions) ?? []
        members = try container.decodeIfPresent([[String: Double]].self, forKey: .members) ?? []
        warnings = try container.decodeIfPresent([String].self, forKey: .warnings) ?? []
        errors = try container.decodeIfPresent([String].self, forKey: .errors) ?? []
    }
}

/// `fixtures/cases.json` 的一個案例。
struct FixtureCase: Decodable, Sendable, CustomTestStringConvertible {
    /// 案例的內容。
    enum Content: Sendable {
        /// 模型與期望結果都讀進來了。
        case loaded(model: StructureModel, expectation: FixtureExpectation)
        /// 讀不進來；附帶原因。
        case unreadable(String)
    }

    /// 案例 id（全檔唯一）。
    let id: String
    /// 案例說明。
    let title: String
    /// 模型與期望結果。
    var content: Content

    /// 參數化測試中以案例 id 顯示，失敗時看得出是哪一個案例。
    var testDescription: String { id }

    private enum CodingKeys: String, CodingKey {
        case id, title, model, expect
    }

    init(id: String, title: String, content: Content) {
        self.id = id
        self.title = title
        self.content = content
    }

    /// 單一案例的模型或期望結果讀不進來時，只讓那一個案例失敗，不影響其他案例。
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        do {
            content = .loaded(
                model: try container.decode(StructureModel.self, forKey: .model),
                expectation: try container.decode(FixtureExpectation.self, forKey: .expect)
            )
        } catch {
            content = .unreadable("\(error)")
        }
    }
}

// MARK: - 讀取基準檔

/// 從 repo 根目錄讀進來的 `fixtures/cases.json`。
struct FixtureCatalog: Sendable {
    /// 基準檔相對於 repo 根目錄的路徑。
    static let relativePath = "fixtures/cases.json"

    /// 找到的基準檔路徑；找不到時為 `nil`。
    let path: String?
    /// 讀取失敗的原因；成功時為 `nil`。
    let failure: String?
    /// 檔案的 `version`。
    let version: Int?
    /// 所有案例；讀取失敗時為空。
    let cases: [FixtureCase]

    /// 整個測試程序只讀一次。
    static let shared = load()

    /// 參數化測試的引數。
    ///
    /// 讀取失敗（或檔案裡沒有任何案例）時放進一個一定會失敗的案例，
    /// 這樣參數化測試不會因為沒有引數而默默通過。
    var arguments: [FixtureCase] {
        if let failure {
            return [FixtureCase(id: "無法載入 \(Self.relativePath)", title: "", content: .unreadable(failure))]
        }
        return cases
    }

    /// SwiftPM 不能把套件目錄以外的檔案宣告成資源，所以從這個測試原始檔的位置一路往上層目錄找，
    /// 第一個含有 `fixtures/cases.json` 的目錄就是 repo 根目錄。
    static func locate(from sourceFile: String) -> (found: URL?, searched: [String]) {
        var directory = URL(fileURLWithPath: sourceFile).standardizedFileURL.deletingLastPathComponent()
        var searched: [String] = []
        while true {
            let candidate = directory.appendingPathComponent(relativePath)
            searched.append(candidate.path)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return (candidate, searched)
            }
            let parent = directory.deletingLastPathComponent()
            if parent.path == directory.path {
                return (nil, searched)
            }
            directory = parent
        }
    }

    /// 讀取基準檔；任何一步失敗都把原因記在 `failure`，不丟出錯誤。
    static func load(from sourceFile: String = #filePath) -> FixtureCatalog {
        let (found, searched) = locate(from: sourceFile)
        guard let found else {
            let list = searched.map { "  - \($0)" }.joined(separator: "\n")
            return FixtureCatalog(
                path: nil,
                failure: """
                    找不到共用測試基準 \(relativePath)。從測試原始檔 \(sourceFile) 往上層目錄找過：
                    \(list)
                    請確認這個套件位於完整的 repo 內，而且 repo 根目錄有 \(relativePath)\
                    （由 tools/reference/generate_fixtures.py 產生）。
                    """,
                version: nil,
                cases: []
            )
        }

        struct File: Decodable {
            let version: Int
            let cases: [FixtureCase]
        }
        do {
            let file = try JSONDecoder().decode(File.self, from: try Data(contentsOf: found))
            guard !file.cases.isEmpty else {
                return FixtureCatalog(
                    path: found.path,
                    failure: "共用測試基準 \(found.path) 裡沒有任何案例。",
                    version: file.version,
                    cases: []
                )
            }
            return FixtureCatalog(path: found.path, failure: nil, version: file.version, cases: file.cases)
        } catch {
            return FixtureCatalog(
                path: found.path,
                failure: "共用測試基準 \(found.path) 讀不進來：\(error)",
                version: nil,
                cases: []
            )
        }
    }
}

// MARK: - 比對規則

/// 規格第 8 節的比對規則。回傳所有不符之處的說明；空陣列表示案例通過。
enum FixtureChecker {
    /// 數值比對：`|實際 − 期望| ≤ 1e-9 + 1e-6 × |期望|`。
    static func isWithinTolerance(_ actual: Double, _ expected: Double) -> Bool {
        abs(actual - expected) <= 1e-9 + 1e-6 * abs(expected)
    }

    /// 檢查一個案例。
    static func mismatches(for fixtureCase: FixtureCase) -> [String] {
        switch fixtureCase.content {
        case .unreadable(let reason):
            return ["這個案例讀不進來：\(reason)"]
        case .loaded(let model, let expectation):
            return mismatches(model: model, expectation: expectation)
        }
    }

    /// 以期望結果檢查一個模型。
    static func mismatches(model: StructureModel, expectation: FixtureExpectation) -> [String] {
        let outcome: Result<AnalysisResult, AnalysisError>
        do throws(AnalysisError) {
            outcome = .success(try Analysis.solve(model))
        } catch {
            outcome = .failure(error)
        }

        switch (expectation.status, outcome) {
        case ("ok", .success(let result)):
            return valueMismatches(result: result, expectation: expectation)
                + equilibriumMismatches(model: model, result: result)

        case ("invalid", .failure(.invalidModel(let issues))):
            var problems: [String] = []
            let reported = Set(issues.errors.map(\.code.rawValue))
            for code in expectation.errors where !reported.contains(code) {
                problems.append("少了錯誤代碼 \(code)；實際回報的錯誤：\(reported.sorted())")
            }
            // 直接呼叫驗證也必須得到同樣的問題
            if ModelValidator.validate(model) != issues {
                problems.append("solve 附帶的問題與 ModelValidator.validate 的結果不同")
            }
            return problems

        case ("unstable", .failure(.unstable)):
            return []

        case ("ok", .failure(let error)), ("invalid", .failure(let error)), ("unstable", .failure(let error)):
            return ["期望 \(expectation.status)，實際是 \(describe(error))"]

        case ("invalid", .success), ("unstable", .success):
            return ["期望 \(expectation.status)，實際卻求解成功"]

        default:
            return ["基準的 status「\(expectation.status)」不是 ok、invalid 或 unstable"]
        }
    }

    /// `ok` 案例：基準列出的每一個數值欄位、每一個警告代碼都要相符。
    private static func valueMismatches(result: AnalysisResult, expectation: FixtureExpectation) -> [String] {
        var problems: [String] = []

        problems += sectionMismatches("displacements", idKey: "node", entries: expectation.displacements) { id in
            result.displacements.filter { $0.node == id }.map { ["ux": $0.ux, "uy": $0.uy, "rz": $0.rz] }
        }
        problems += sectionMismatches("reactions", idKey: "node", entries: expectation.reactions) { id in
            result.reactions.filter { $0.node == id }.map { ["rx": $0.rx, "ry": $0.ry, "mz": $0.mz] }
        }
        problems += sectionMismatches("members", idKey: "member", entries: expectation.members) { id in
            result.members.filter { $0.member == id }.map {
                [
                    "length": $0.length, "axial": $0.axial, "stress": $0.stress,
                    "shearStart": $0.shearStart, "momentStart": $0.momentStart,
                    "shearEnd": $0.shearEnd, "momentEnd": $0.momentEnd,
                ]
            }
        }

        let reported = Set(result.warnings.map(\.code.rawValue))
        for code in expectation.warnings where !reported.contains(code) {
            problems.append("少了警告代碼 \(code)；實際回報的警告：\(reported.sorted())")
        }

        // 規格第 6 節：所有輸出都是有限數，而且不可出現 -0.0
        for value in result.allValues {
            if !value.isFinite {
                problems.append("結果中有非有限數 \(value)")
            } else if isNegativeZero(value) {
                problems.append("結果中有 -0.0")
            }
        }
        return problems
    }

    /// 比對一個區段。`actual` 依 id 回傳實際結果中所有相符的項目（正常情況恰好一筆）。
    private static func sectionMismatches(
        _ section: String,
        idKey: String,
        entries: [[String: Double]],
        actual: (Int) -> [[String: Double]]
    ) -> [String] {
        var problems: [String] = []
        for entry in entries {
            guard let rawID = entry[idKey], let id = Int(exactly: rawID) else {
                problems.append("\(section)：基準有一筆沒有整數的 \(idKey)")
                continue
            }
            let matches = actual(id)
            guard let found = matches.first, matches.count == 1 else {
                problems.append("\(section)：\(idKey) \(id) 在實際結果中有 \(matches.count) 筆，應該恰好 1 筆")
                continue
            }
            for (field, expected) in entry.sorted(by: { $0.key < $1.key }) where field != idKey {
                guard let value = found[field] else {
                    problems.append("\(section)：基準列出了測試不認得的欄位 \(field)（\(idKey) \(id)）")
                    continue
                }
                if !isWithinTolerance(value, expected) {
                    problems.append(
                        "\(section)：\(idKey) \(id) 的 \(field) 實際 \(value)，期望 \(expected)，"
                            + "相差 \(abs(value - expected))，容許 \(1e-9 + 1e-6 * abs(expected))"
                    )
                }
            }
        }
        return problems
    }

    /// 外力加反力的總和，由測試自己計算（不使用套件的 `equilibriumResidual`）。
    ///
    /// 外力只算真正進入計算的部分：有連到桿件的節點上、該種結構使用的分量
    /// （桁架 `fx`、`fy`；梁 `fy`、`m`）。`largestLoad` 是這些分量中絕對值最大者。
    static func equilibrium(
        model: StructureModel,
        result: AnalysisResult
    ) -> (fx: Double, fy: Double, m: Double, largestLoad: Double) {
        var connected = Set<Int>()
        for member in model.members {
            connected.insert(member.start)
            connected.insert(member.end)
        }
        var position: [Int: (x: Double, y: Double)] = [:]
        for node in model.nodes {
            position[node.id] = (node.x, node.y)
        }

        var sumFx = 0.0
        var sumFy = 0.0
        var sumM = 0.0
        var largestLoad = 0.0
        for load in model.loads where connected.contains(load.node) {
            guard let point = position[load.node] else { continue }
            switch model.kind {
            case .truss:
                sumFx += load.fx
                sumFy += load.fy
                sumM += point.x * load.fy - point.y * load.fx
                largestLoad = max(largestLoad, abs(load.fx), abs(load.fy))
            case .beam:
                sumFy += load.fy
                sumM += point.x * load.fy + load.m
                largestLoad = max(largestLoad, abs(load.fy), abs(load.m))
            }
        }
        for reaction in result.reactions {
            guard let point = position[reaction.node] else { continue }
            sumFx += reaction.rx
            sumFy += reaction.ry
            sumM += point.x * reaction.ry - point.y * reaction.rx + reaction.mz
        }
        return (sumFx, sumFy, sumM, largestLoad)
    }

    /// `ok` 案例的整體平衡：ΣFx、ΣFy 與對原點的 ΣM 都不超過 `1e-6 × max(1, 最大外力絕對值)`。
    private static func equilibriumMismatches(model: StructureModel, result: AnalysisResult) -> [String] {
        let sums = equilibrium(model: model, result: result)
        let tolerance = 1e-6 * max(1, sums.largestLoad)
        var problems: [String] = []
        for (name, value) in [("ΣFx", sums.fx), ("ΣFy", sums.fy), ("ΣM", sums.m)] where !(abs(value) <= tolerance) {
            problems.append("整體平衡：\(name) = \(value)，超過容許值 \(tolerance)")
        }

        // 套件提供給 App 的平衡檢查必須與測試自己算的一致
        let residual = result.equilibriumResidual(for: model)
        let pairs = [(residual.fx, sums.fx), (residual.fy, sums.fy), (residual.m, sums.m)]
        for (kit, own) in pairs where !(abs(kit - own) <= tolerance) {
            problems.append("equilibriumResidual 回傳 \(kit)，測試自己算的是 \(own)")
        }
        return problems
    }

    /// 把求解失敗的原因寫成基準用的說法。
    private static func describe(_ error: AnalysisError) -> String {
        switch error {
        case .invalidModel(let issues):
            "invalid（錯誤代碼：\(Set(issues.errors.map(\.code.rawValue)).sorted())）"
        case .unstable(let node, let dof):
            "unstable（節點 \(node.map(String.init) ?? "不明")，自由度 \(dof?.rawValue ?? "不明")）"
        case .numerical:
            "numerical"
        }
    }
}

// MARK: - 測試

@Suite("共用測試基準 fixtures/cases.json")
struct FixtureCasesTests {
    @Test("基準檔找得到、讀得進來；案例 id 不重複，三種結果與兩種結構都有")
    func catalogLoads() {
        let catalog = FixtureCatalog.shared
        if let failure = catalog.failure {
            Issue.record(Comment(rawValue: failure))
            return
        }
        #expect(catalog.version == 1)

        let ids = catalog.cases.map(\.id)
        #expect(Set(ids).count == ids.count, "案例 id 重複")

        var statuses = Set<String>()
        var kinds = Set<StructureKind>()
        for fixtureCase in catalog.cases {
            if case .loaded(let model, let expectation) = fixtureCase.content {
                statuses.insert(expectation.status)
                kinds.insert(model.kind)
            }
        }
        #expect(statuses == ["ok", "invalid", "unstable"])
        #expect(kinds == [.truss, .beam])
    }

    @Test("每個案例的結果都與基準相符（規格第 8 節，含整體平衡）", arguments: FixtureCatalog.shared.arguments)
    func matchesFixture(fixtureCase: FixtureCase) {
        for problem in FixtureChecker.mismatches(for: fixtureCase) {
            Issue.record("[\(fixtureCase.id)] \(problem)")
        }
    }

    @Test("找不到基準檔時回報清楚的原因，參數化測試也不會變成沒有案例")
    func missingFileIsReported() throws {
        let catalog = FixtureCatalog.load(from: "/這個目錄不存在/StructureKit/Tests/StructureKitTests/FixtureCasesTests.swift")
        let failure = try #require(catalog.failure)
        #expect(failure.contains("找不到共用測試基準"))
        #expect(failure.contains("/這個目錄不存在/fixtures/cases.json"))
        #expect(catalog.cases.isEmpty)

        let arguments = catalog.arguments
        #expect(arguments.count == 1)
        for argument in arguments {
            #expect(!FixtureChecker.mismatches(for: argument).isEmpty)
        }
    }

    // MARK: 比對規則本身

    /// 海報桁架（節點法手算）：CA 壓力 7.5、CB 拉力 12.5；C 點位移 (1.125e-4, −4.75e-4)；
    /// A 的反力 (−7.5, 0)、B 的反力 (7.5, 10)。
    private func posterExpectation(_ edit: (inout FixtureExpectation) -> Void = { _ in }) throws -> FixtureExpectation {
        let json = """
            {
              "status": "ok",
              "displacements": [ { "node": 3, "ux": 0.0001125, "uy": -0.000475, "rz": 0 } ],
              "reactions": [ { "node": 1, "rx": -7.5, "ry": 0, "mz": 0 }, { "node": 2, "rx": 7.5, "ry": 10, "mz": 0 } ],
              "members": [ { "member": 1, "length": 3, "axial": -7.5, "stress": -7.5 }, { "member": 2, "axial": 12.5 } ]
            }
            """
        var expectation = try JSONDecoder().decode(FixtureExpectation.self, from: Data(json.utf8))
        edit(&expectation)
        return expectation
    }

    @Test("比對規則：正確的期望值通過")
    func checkerAcceptsCorrectValues() throws {
        let model = ExampleLibrary.posterTruss.model
        #expect(FixtureChecker.mismatches(model: model, expectation: try posterExpectation()) == [])
        // 在容差之內的差距也通過
        let nudged = try posterExpectation { $0.members[1]["axial"] = 12.5 * (1 + 5e-7) }
        #expect(FixtureChecker.mismatches(model: model, expectation: nudged) == [])
    }

    @Test("比對規則：數值超出容差、缺少的節點、不認得的欄位、少了警告都會被抓到")
    func checkerDetectsValueMismatches() throws {
        let model = ExampleLibrary.posterTruss.model
        let wrongValue = try posterExpectation { $0.members[1]["axial"] = 12.5 * (1 + 3e-6) }
        let wrongSign = try posterExpectation { $0.reactions[0]["rx"] = 7.5 }
        let nearZero = try posterExpectation { $0.reactions[0]["ry"] = 2e-9 }
        let missingNode = try posterExpectation { $0.displacements.append(["node": 99, "ux": 0]) }
        let unknownField = try posterExpectation { $0.members[0]["torsion"] = 0 }
        let missingWarning = try posterExpectation { $0.warnings = ["noLoads"] }
        for expectation in [wrongValue, wrongSign, nearZero, missingNode, unknownField, missingWarning] {
            #expect(FixtureChecker.mismatches(model: model, expectation: expectation).count == 1)
        }
    }

    @Test("比對規則：status 不符、少了錯誤代碼、不認得的 status 都會被抓到")
    func checkerDetectsStatusMismatches() throws {
        let stable = ExampleLibrary.posterTruss.model
        let mechanism = Models.rectangleWithoutDiagonal
        var invalid = stable
        invalid.members[0].area = 0

        func expectation(_ status: String, errors: [String] = []) throws -> FixtureExpectation {
            var result = try posterExpectation()
            result.status = status
            result.errors = errors
            return result
        }

        // 相符的情況
        #expect(FixtureChecker.mismatches(model: mechanism, expectation: try expectation("unstable")) == [])
        #expect(
            FixtureChecker.mismatches(model: invalid, expectation: try expectation("invalid", errors: ["nonPositiveProperty"])) == []
        )

        // 不符的情況
        let mismatched: [(StructureModel, FixtureExpectation)] = [
            (stable, try expectation("unstable")),
            (stable, try expectation("invalid", errors: ["noSupports"])),
            (mechanism, try expectation("ok")),
            (mechanism, try expectation("invalid")),
            (invalid, try expectation("ok")),
            (invalid, try expectation("unstable")),
            (invalid, try expectation("invalid", errors: ["nonPositiveProperty", "noSupports"])),
            (stable, try expectation("OK")),
        ]
        for (model, expected) in mismatched {
            #expect(FixtureChecker.mismatches(model: model, expectation: expected).count == 1)
        }
    }

    @Test("比對規則：整體平衡不成立會被抓到")
    func checkerDetectsImbalance() throws {
        // 結果來自原本的模型，拿去和多了一筆載重的模型核對，外力與反力就不平衡
        let model = ExampleLibrary.posterTruss.model
        let result = try Analysis.solve(model)
        var heavier = model
        heavier.setLoad(fx: 2, fy: -25, at: 3)

        let balanced = FixtureChecker.equilibrium(model: model, result: result)
        #expect(max(abs(balanced.fx), abs(balanced.fy), abs(balanced.m)) <= 1e-6 * 10)
        #expect(balanced.largestLoad == 10)

        let unbalanced = FixtureChecker.equilibrium(model: heavier, result: result)
        #expect(isClose(unbalanced.fx, 2))
        #expect(isClose(unbalanced.fy, -15))
        #expect(unbalanced.largestLoad == 25)
    }
}
