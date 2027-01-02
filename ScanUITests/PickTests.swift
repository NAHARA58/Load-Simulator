import XCTest
final class PickTests: XCTestCase {
    func shot(_ n: String) {
        try? XCUIScreen.main.screenshot().image.jpegData(compressionQuality: 0.7)?
            .write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHOTS"]! + "/" + n + ".jpg"))
    }
    func button(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }
    func pick(_ app: XCUIApplication, _ count: Int, _ add: [String]) {
        let cells = app.images.matching(NSPredicate(format: "identifier == 'PXGGridLayout-Info'"))
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 90)); sleep(3)
        print("IMAGES", cells.count)
        // 追加したばかりの写真は左上。位置が上・左のものから選ぶ
        let all = (0..<cells.count).map { cells.element(boundBy: $0) }.sorted { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
        for c in all.prefix(count) { c.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap(); sleep(1) }
        shot("g0_picker\(count)")
        for t in add where app.buttons[t].firstMatch.exists { app.buttons[t].firstMatch.tap(); break }
    }
    func testPhotos() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lang", "ja", "-paperDemo", "YES"]
        app.launch()
        pick(app, 2, ["追加", "Add", "完了", "Done"])
        XCTAssertTrue(app.buttons["決定"].waitForExistence(timeout: 90)); sleep(2); shot("g1_adjust")
        app.buttons["写真全体"].firstMatch.tap(); sleep(1); shot("g2_whole")
        let corner = app.descendants(matching: .any)["右下の角"].firstMatch
        let from = corner.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), before = corner.frame
        from.press(forDuration: 0.2, thenDragTo: from.withOffset(CGVector(dx: -10, dy: -60))); sleep(1); shot("g3_range")
        print("MOVE", before, corner.frame)
        app.buttons["次の写真"].firstMatch.tap(); sleep(1); shot("g4_second")
        app.buttons["選び直す"].firstMatch.tap(); sleep(3)
        pick(app, 1, ["追加", "Add", "完了", "Done"])
        XCTAssertTrue(app.buttons["決定"].waitForExistence(timeout: 90)); sleep(2); shot("g5_again")
        app.buttons["決定"].firstMatch.tap(); sleep(1); shot("g6_reading")
        XCTAssertTrue(button(app, "種類の荷物を作成").waitForExistence(timeout: 500)); sleep(2); shot("g7_result")
        print("MAKE", button(app, "種類の荷物を作成").label)
    }
    func testEnglish() {
        let app = XCUIApplication()
        app.launchArguments = ["-lang", "en", "-paperDemo", "YES"]
        app.launch()
        pick(app, 1, ["Add", "追加", "Done", "完了"])
        XCTAssertTrue(app.buttons["Use"].waitForExistence(timeout: 90)); sleep(2); shot("h1_en")
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(3); shot("h2_land")
        XCUIDevice.shared.orientation = .portrait
    }
}
