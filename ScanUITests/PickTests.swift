import XCTest
final class PickTests: XCTestCase {
    func shot(_ n: String) {
        try? XCUIScreen.main.screenshot().image.jpegData(compressionQuality: 0.7)?
            .write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHOTS"]! + "/" + n + ".jpg"))
    }
    func button(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }
    func launch(_ lang: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-lang", lang, "-paperDemo", "YES"]
        app.launch()
        return app
    }
    func testPaper() {
        continueAfterFailure = false
        let app = launch("ja")
        XCTAssertTrue(app.buttons["決定"].waitForExistence(timeout: 90)); sleep(3); shot("d1_adjust")
        let corner = app.descendants(matching: .any)["左上の角"].firstMatch
        XCTAssertTrue(corner.exists)
        let from = corner.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let before = corner.frame
        for t in 3...8 { DispatchQueue.global().asyncAfter(deadline: .now() + Double(t)) { self.shot("d2_loupe\(t)") } }
        from.press(forDuration: 0.2, thenDragTo: from.withOffset(CGVector(dx: 40, dy: 50)), withVelocity: .slow, thenHoldForDuration: 8)
        sleep(1); shot("d3_moved")
        print("MOVE", before, corner.frame)
        let now = corner.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        now.press(forDuration: 0.2, thenDragTo: now.withOffset(CGVector(dx: -80, dy: -80))); sleep(1)
        print("BACK", corner.frame)
        app.buttons["回転"].firstMatch.tap(); sleep(2); shot("d4_rotated")
        for _ in 0..<3 { app.buttons["回転"].firstMatch.tap(); sleep(1) }
        shot("d5_upright")
        app.buttons["もう1枚撮る"].firstMatch.tap(); sleep(2); shot("d6_camera")
        app.buttons["戻る"].firstMatch.tap(); sleep(2)
        app.buttons["撮り直す"].firstMatch.tap(); sleep(2); app.buttons["戻る"].firstMatch.tap(); sleep(2)
        app.buttons["決定"].firstMatch.tap(); sleep(1); shot("d7_reading")
        XCTAssertTrue(button(app, "種類の荷物を作成").waitForExistence(timeout: 400)); sleep(2); shot("e1_result")
        print("MAKE", button(app, "種類の荷物を作成").label)
        app.swipeUp(velocity: .slow); sleep(2)
        let field = app.textFields.matching(NSPredicate(format: "label CONTAINS '個数'")).firstMatch
        (field.exists ? field : app.textFields.element(boundBy: 3)).tap(); sleep(3); shot("e2_typing")
        print("HIDDEN", !button(app, "種類の荷物を作成").exists, app.buttons.matching(NSPredicate(format: "label == '完了'")).count)
        app.buttons["完了"].firstMatch.tap(); sleep(2); shot("e3_done")
        XCTAssertTrue(button(app, "種類の荷物を作成").exists)
        XCTAssertEqual(app.keyboards.count, 0)
    }
    func testEnglishLandscape() {
        let app = launch("en")
        XCTAssertTrue(app.buttons["Use"].waitForExistence(timeout: 90)); sleep(2); shot("f1_en")
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(3); shot("f2_land")
        app.buttons["Add a page"].firstMatch.tap(); sleep(2); shot("f3_land_camera")
        XCUIDevice.shared.orientation = .portrait
    }
}
