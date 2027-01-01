import XCTest

nonisolated final class StructureAnalysisUITests: XCTestCase {
    @MainActor private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor private func launch(seed: String? = nil, importing json: String? = nil, arguments: [String] = []) {
        // 裝置會記得上次的方向，固定從直向開始，結果才一致。
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-AppleLanguages", "(zh-Hant)", "-AppleLocale", "zh_TW"]
        if let seed { app.launchArguments += ["-ui-testing-seed", seed] }
        app.launchArguments += arguments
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

    /// 元素的標籤和值接在一起：表單裡「標題＋內容」的一列，內容有時在標籤、有時在值。
    @MainActor private func text(of identifier: String) -> String {
        let target = element(identifier)
        return [target.label, target.value as? String ?? ""].joined(separator: " ")
    }

    /// 自動蓋橋正在播放過程時，按「直接看結果」跳過。
    @MainActor private func skipProcess(file: StaticString = #filePath, line: UInt = #line) {
        assertExists("auto-design-skip", file: file, line: line)
        element("auto-design-skip").tap()
    }

    @MainActor func test自動蓋橋蓋出通過檢查的桁架() throws {
        launch()
        element("library-empty-auto-design").tap()
        assertExists("auto-design-run")
        // 工具列的按鈕外面多包一層，要指定是按鈕才讀得到能不能按。
        XCTAssertFalse(app.buttons["auto-design-add"].isEnabled, "還沒蓋之前不能加入")
        try audit(disabled: ["auto-design-add"], scrollArea: "auto-design-form")
        // 預設 A = 50 cm²、容許應力 140 MPa：桿件的容許軸力 700 kN，這種格點的載重是它的 66%。
        element("auto-design-form").swipeUp()
        assertExists("auto-design-deflection-limit")
        XCTAssertTrue(text(of: "auto-design-load").contains("462 kN"), text(of: "auto-design-load"))
        XCTAssertTrue(text(of: "auto-design-deflection-limit").contains("25 mm"), text(of: "auto-design-deflection-limit"))
        XCTAssertTrue(text(of: "auto-design-deflection-limit").contains("1/800"), text(of: "auto-design-deflection-limit"))

        // 一開始蓋，畫面就回到最上面，照 AI 放的順序一支一支畫出來：看得到放到第幾支，也可以跳過。
        element("auto-design-run").tap()
        assertExists("auto-design-step")
        XCTAssertTrue(text(of: "auto-design-step").contains("22 支"), text(of: "auto-design-step"))
        XCTAssertTrue(element("auto-design-skip").exists)
        XCTAssertFalse(app.buttons["auto-design-add"].isEnabled, "過程還沒播完不能加入")
        // 不跳過：22 支大約 5 秒播完，換成成品和結論。
        assertExists("auto-design-pass")
        XCTAssertFalse(element("auto-design-step").exists)
        XCTAssertTrue(text(of: "auto-design-stress-result").contains("容許值的 93%"), text(of: "auto-design-stress-result"))
        XCTAssertTrue(text(of: "auto-design-members-result").contains("22 支"), text(of: "auto-design-members-result"))
        try audit(scrollArea: "auto-design-form")

        // 加入之後直接看結果：三個節點各 462 kN，左右對稱，兩個支承各 693 kN。
        element("auto-design-add").tap()
        assertExists("results-reaction-1")
        XCTAssertTrue(element("results-reaction-1").label.contains("Ry 693 kN"), element("results-reaction-1").label)
        assertExists("canvas-member-22")
        XCTAssertFalse(element("canvas-member-23").exists)
    }

    /// 把表單裡的一列捲到按得到的位置。iPad 的視窗比較矮，下面的列一開始不在畫面上，也找不到。
    /// 本來就按得到的話不捲（iPhone）；每次往上拖半個表單的高度，停住再放開，不靠慣性，捲多少是固定的。
    @MainActor private func reveal(_ target: XCUIElement, in scrollArea: String, file: StaticString = #filePath, line: UInt = #line) {
        assertExists(scrollArea, file: file, line: line)
        let area = element(scrollArea)
        var drags = 0
        while !(target.exists && target.isHittable), drags < 6 {
            let from = area.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            let to = area.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
            drags += 1
        }
        XCTAssertTrue(target.waitForExistence(timeout: 10) && target.isHittable, "捲了還是按不到 \(target)", file: file, line: line)
    }

    @MainActor func test自動蓋橋會用還在輸入的數值() {
        launch()
        element("library-empty-auto-design").tap()
        let field = app.textFields["auto-design-area"]
        // iPad 上「斷面積 A」要往下捲才看得到。
        reveal(field, in: "auto-design-form")
        field.tap()
        field.typeText("100")
        // 沒有按「完成」就直接開始：欄位先提交，橋照畫面上的 100 cm² 蓋。過程不看完，直接跳到結果。
        element("auto-design-run").tap()
        skipProcess()
        assertExists("auto-design-pass")
        // 斷面加倍，載重跟著加倍，應力的比例不變。
        XCTAssertTrue(text(of: "auto-design-stress-result").contains("容許值的 93%"), text(of: "auto-design-stress-result"))
        // 蓋好之後畫面回到最上面，往下捲才看得到條件。
        element("auto-design-form").swipeUp()
        element("auto-design-form").swipeUp()
        assertExists("auto-design-load")
        XCTAssertTrue(text(of: "auto-design-load").contains("924 kN"), text(of: "auto-design-load"))
        XCTAssertEqual(field.value as? String, "100")

        // 改了條件，上一次的結果就不算數。
        let cell = app.textFields["auto-design-cell"]
        cell.tap()
        cell.typeText("4\n")
        XCTAssertFalse(app.buttons["auto-design-add"].isEnabled)
        XCTAssertFalse(element("auto-design-pass").exists)
    }

    @MainActor func test自動蓋橋沒通過檢查時明白告知() throws {
        // 換成照編號放桿件的替身：在 6 × 3 格會放到沒有桿件可以放，應力還是超過。
        launch(arguments: ["-ui-testing-index-order-policy"])
        element("library-empty-auto-design").tap()
        assertExists("auto-design-preset")
        element("auto-design-preset").tap()
        app.buttons["6 × 3 格"].firstMatch.tap()
        element("auto-design-run").tap()
        skipProcess()
        assertExists("auto-design-fail")
        XCTAssertFalse(element("auto-design-pass").exists)
        XCTAssertTrue(element("auto-design-fail").label.contains("沒有通過檢查"), element("auto-design-fail").label)
        XCTAssertTrue(element("auto-design-fail").label.contains("應力超過容許值"), element("auto-design-fail").label)
        XCTAssertTrue(text(of: "auto-design-stress-result").contains("容許值的 110%"), text(of: "auto-design-stress-result"))
        try audit(scrollArea: "auto-design-form")

        // 還是可以加入，名稱會標出沒通過。
        element("auto-design-add").tap()
        assertExists("canvas-member-63")
        let title = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "未通過檢查")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10))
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
    ///
    /// - Parameters:
    ///   - disabled: 這時候不能按的按鈕。停用的控制項本來就是淡色，不要求對比。
    ///   - scrollArea: 可以捲動的區域。被它的邊緣切到一半的文字只露出半行、邊緣還會淡出，不檢查對比。
    @MainActor private func audit(disabled: Set<String> = [], scrollArea: String? = nil) throws {
        let visible = scrollArea.map { element($0).frame }
        try app.performAccessibilityAudit(for: [.contrast, .hitRegion, .sufficientElementDescription, .textClipped, .trait]) { issue in
            // 沒有對應元素的回報無從判斷是哪裡，也略過。
            guard let element = issue.element, !issue.compactDescription.contains("nearly passed") else { return true }
            if issue.auditType == .contrast {
                if disabled.contains(element.identifier) { return true }
                if let visible, visible.intersects(element.frame), !visible.contains(element.frame) { return true }
            }
            print("AUDIT: \(issue.compactDescription) \(element.identifier) \(element.label) \(element.frame)")
            return false
        }
    }
}
