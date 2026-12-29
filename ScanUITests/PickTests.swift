import XCTest
final class PickTests: XCTestCase {
    func shot(_ n: String) {
        try? XCUIScreen.main.screenshot().image.jpegData(compressionQuality: 0.7)?
            .write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHOTS"]! + "/" + n + ".jpg"))
    }
    func button(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }
    func testBlank() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lang", "ja", "-blankDemo", "YES"]
        app.launch()
        let make = button(app, "4種類の荷物を作成")
        XCTAssertTrue(make.waitForExistence(timeout: 60)); shot("b1_review")
        make.tap(); sleep(2)
        app.buttons["今の荷物と入れ替える"].firstMatch.tap()
        XCTAssertTrue(button(app, "積める輸送機器を提案").waitForExistence(timeout: 30)); sleep(2); shot("b2_list")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'サイズが未入力の荷物が2種類'")).firstMatch.exists)
        button(app, "ロッカー,").tap(); sleep(3); shot("b3_editor")
        let height = app.textFields["高さ"].firstMatch
        height.tap(); sleep(1); height.typeText("1800")
        button(app, "完了").tap(); sleep(2)
        if app.navigationBars.buttons["完了"].exists { app.navigationBars.buttons["完了"].tap() }
        sleep(3); shot("b4_filled")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'サイズが未入力の荷物が1種類'")).firstMatch.exists)
        button(app, "積める輸送機器を提案").tap(); sleep(30); shot("b5_proposal")
        app.cells.element(boundBy: 1).tap(); sleep(25); shot("b6_load")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '24 / 24'")).firstMatch.exists || app.debugDescription.contains("24 / 24"))
    }
}
