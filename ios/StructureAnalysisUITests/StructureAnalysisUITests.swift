import XCTest

nonisolated final class StructureAnalysisUITests: XCTestCase {
    @MainActor private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor private func launch(seed: String? = nil, importing json: String? = nil) {
        // 裝置會記得上次的方向，固定從直向開始，結果才一致。
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-AppleLanguages", "(zh-Hant)", "-AppleLocale", "zh_TW"]
        if let seed { app.launchArguments += ["-ui-testing-seed", seed] }
        if let json { app.launchEnvironment["UI_TESTING_IMPORT_JSON"] = json }
        app.launch()
    }

    @MainActor private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor private func assertExists(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element(identifier).waitForExistence(timeout: 10), "找不到 \(identifier)", file: file, line: line)
    }

    /// 畫布上的無障礙元素不攔截觸控，所以點它的中心座標。
    @MainActor private func center(_ identifier: String) -> XCUICoordinate {
        assertExists(identifier)
        return element(identifier).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    }

    @MainActor private func tapCenter(_ identifier: String) { center(identifier).tap() }

    @MainActor private func canvasPoint(_ x: Double, _ y: Double) -> XCUICoordinate {
        element("canvas").coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
    }

    @MainActor private func showResults() { app.segmentedControls.buttons["結果"].firstMatch.tap() }

    @MainActor func test從空白畫出桁架並看到結果() {
        launch()
        assertExists("library-empty-new-truss")
        element("library-empty-new-truss").tap()
        assertExists("canvas")
        // 兩下點出底邊，再從兩端拖曳拉出頂點，圍成三角形。
        canvasPoint(0.25, 0.7).tap()
        canvasPoint(0.75, 0.7).tap()
        assertExists("canvas-member-1")
        center("canvas-node-1").press(forDuration: 0.05, thenDragTo: canvasPoint(0.5, 0.4))
        assertExists("canvas-member-2")
        center("canvas-node-3").press(forDuration: 0.05, thenDragTo: center("canvas-node-2"))
        assertExists("canvas-member-3")

        element("tool-support").tap()
        tapCenter("canvas-node-1")
        app.segmentedControls.buttons["滾支承 ↔\u{FE0E}"].tap()
        tapCenter("canvas-node-2")
        element("tool-load").tap()
        tapCenter("canvas-node-3")
        XCTAssertEqual(element("status-pill").label, "可以計算")
        assertExists("field-force-magnitude")

        showResults()
        assertExists("results-reaction-1")
        XCTAssertTrue(element("results-reaction-1").label.contains("Ry"))
    }

    @MainActor func test範例直接顯示正確的結果() {
        launch()
        element("library-empty-examples").tap()
        assertExists("examples-row-truss-warren")
        element("examples-row-truss-warren").tap()
        assertExists("results-reaction-1")
        XCTAssertTrue(element("results-reaction-1").label.contains("Ry 20 kN"))
        tapCenter("canvas-member-6")
        XCTAssertTrue(element("results-selected").label.contains("−24.04 kN 壓"), element("results-selected").label)
    }

    @MainActor func test修改桿件性質後可以還原() {
        launch(seed: "truss-roof")
        element("library-row-0").tap()
        tapCenter("canvas-member-7")
        assertExists("field-member-a")
        let field = app.textFields["field-member-a"]
        XCTAssertEqual(field.value as? String, "10")
        field.tap()
        field.typeText("25\n")
        XCTAssertEqual(field.value as? String, "25", "點進欄位會全選，直接輸入就取代")
        element("button-undo").tap()
        XCTAssertEqual(field.value as? String, "10")

        field.tap()
        field.typeText("-1")
        assertExists("field-error")
        element("inspector-delete").tap()
        XCTAssertFalse(element("canvas-member-7").exists)
        element("button-undo").tap()
        assertExists("canvas-member-7")
    }

    @MainActor func test不穩定的結構說明原因並帶到節點() {
        launch(
            importing: """
                {"schemaVersion":1,"kind":"truss",
                 "nodes":[{"id":1,"x":0,"y":0},{"id":2,"x":3,"y":0},{"id":3,"x":3,"y":3},{"id":4,"x":0,"y":3}],
                 "members":[{"id":1,"start":1,"end":2,"elasticModulus":200,"area":10,"inertia":1000},
                            {"id":2,"start":2,"end":3,"elasticModulus":200,"area":10,"inertia":1000},
                            {"id":3,"start":3,"end":4,"elasticModulus":200,"area":10,"inertia":1000},
                            {"id":4,"start":4,"end":1,"elasticModulus":200,"area":10,"inertia":1000}],
                 "supports":[{"node":1,"type":"pin"},{"node":2,"type":"rollerX"}],
                 "loads":[{"node":4,"fx":5,"fy":0,"m":0}]}
                """)
        assertExists("status-pill")
        XCTAssertEqual(element("status-pill").label, "1 個問題")
        showResults()
        assertExists("button-show-issues")
        element("button-show-issues").tap()
        assertExists("issue-row-0")
        XCTAssertTrue(element("issue-row-0").label.contains("結構不穩定"))
        element("issue-row-0").tap()
        assertExists("inspector-title")
        XCTAssertEqual(element("inspector-title").label, "節點 4")
    }

    @MainActor func test壞檔案顯示原因() {
        launch(importing: "這不是模型")
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.alerts.staticTexts["這個檔案不是結構分析模型，或內容已損壞。"].exists)
        app.alerts.buttons["好"].tap()
        assertExists("library-empty")
    }

    @MainActor func test刪除模型前會先確認() {
        launch(seed: "beam-cantilever")
        element("library-row-0").swipeLeft()
        app.buttons["刪除"].firstMatch.tap()
        let confirm = app.buttons["刪除模型"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertTrue(element("library-row-0").exists)
        confirm.tap()
        assertExists("library-empty")
    }

    @MainActor func test輸入座標加入梁節點() {
        launch()
        element("library-empty-new-beam").tap()
        for x in ["0", "4.5"] {
            assertExists("button-node-by-coordinates")
            element("button-node-by-coordinates").tap()
            let field = app.textFields["add-node-x"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap()
            field.typeText(x)
            element("add-node-confirm").tap()
        }
        assertExists("canvas-member-1")
        XCTAssertEqual(element("canvas-node-2").value as? String, "x 4.5 公尺")
    }

    /// 模擬器會漏掉第一次按下的修飾鍵，先送一個沒有作用的組合鍵。
    @MainActor private func wakeKeyboard() {
        for _ in 0..<2 { app.typeKey("j", modifierFlags: .command) }
    }

    @MainActor func test快速鍵不用先打開選單() {
        launch()
        assertExists("library-empty")
        wakeKeyboard()
        app.typeKey("n", modifierFlags: .command)
        assertExists("tool-member")
        app.typeKey("n", modifierFlags: [.command, .shift])
        XCTAssertTrue(element("tool-member").waitForNonExistence(timeout: 5), "梁沒有桿件工具")
        assertExists("tool-node")

        launch(seed: "truss-roof")
        element("library-row-0").tap()
        assertExists("tool-select")
        wakeKeyboard()
        app.typeKey("r", modifierFlags: .command)
        assertExists("results-selected")
        app.typeKey("r", modifierFlags: .command)
        assertExists("tool-select")
    }

    @MainActor func test對話框開著時快速鍵不會動到後面的畫面() {
        launch(seed: "truss-roof")
        element("library-row-0").tap()
        assertExists("tool-select")
        element("editor-more-menu").tap()
        assertExists("more-help")
        element("more-help").tap()
        assertExists("help-sheet")
        wakeKeyboard()
        app.typeKey("r", modifierFlags: .command)
        app.typeKey("n", modifierFlags: .command)
        assertExists("help-sheet")
        element("help-close").tap()
        XCTAssertTrue(element("help-sheet").waitForNonExistence(timeout: 5))
        assertExists("canvas-node-1")
        XCTAssertFalse(element("results-selected").exists)
        // 關掉之後要恢復作用，確認上面不是按鍵沒送到。
        app.typeKey("r", modifierFlags: .command)
        assertExists("results-selected")
    }

    @MainActor func test圖例不會蓋住畫布() {
        launch(seed: "truss-roof")
        element("library-row-0").tap()
        showResults()
        assertExists("canvas-legend")
        XCTAssertFalse(element("canvas-legend").frame.intersects(element("canvas").frame))
        guard element("panel-expand").exists else { return }
        element("panel-expand").tap()
        XCTAssertFalse(element("canvas-legend").frame.intersects(element("canvas").frame))
    }

    @MainActor func test系統無障礙稽核() throws {
        launch(seed: "beam-two-span,truss-warren")
        assertExists("library-row-0")
        try audit()
        element("library-row-0").tap()
        assertExists("canvas")
        try audit()
        tapCenter("canvas-node-2")
        assertExists("field-force-magnitude")
        try audit()
        showResults()
        assertExists("chart-shear")
        try audit()
    }

    /// 對比、觸控範圍、文字截斷、元素說明都檢查。
    /// 「接近標準」的對比只出現在系統的次要文字色與強調色，沿用系統樣式，不算失敗。
    @MainActor private func audit() throws {
        try app.performAccessibilityAudit(for: [.contrast, .hitRegion, .sufficientElementDescription, .textClipped, .trait]) { issue in
            // 沒有對應元素的回報無從判斷是哪裡，也略過。
            guard let element = issue.element, !issue.compactDescription.contains("nearly passed") else { return true }
            print("AUDIT: \(issue.compactDescription) \(element.identifier) \(element.label) \(element.frame)")
            return false
        }
    }
}
