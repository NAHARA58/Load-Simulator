import XCTest
final class PickTests: XCTestCase {
    func shot(_ n: String) {
        try? XCUIScreen.main.screenshot().image.jpegData(compressionQuality: 0.7)?
            .write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHOTS"]! + "/" + n + ".jpg"))
    }
    func testPick() {
        let app = XCUIApplication()
        app.launchArguments = ["-lang", "ja", "-cargoDemo", "YES"]
        app.launch()
        let row = app.buttons["写真から読み取って追加"]
        XCTAssertTrue(row.waitForExistence(timeout: 30)); shot("t1_list")
        row.tap()
        sleep(12); shot("t2_picker")
        print(app.debugDescription)
        // 追加したばかりの写真（左上）を選ぶ
        let cells = app.images.matching(NSPredicate(format: "identifier == 'PXGGridLayout-Info'"))
        print("IMAGES", app.images.count, cells.count)
        let ready = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: cells.element(boundBy: 0))
        _ = XCTWaiter().wait(for: [ready], timeout: 90)
        sleep(3); shot("t2_picker")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: cells.element(boundBy: 0).frame.midX, dy: cells.element(boundBy: 0).frame.midY)).tap()
        sleep(2); shot("t3_picked")
        let add = app.navigationBars.buttons.matching(NSPredicate(format: "label IN {'Add','追加','Done','完了'}")).firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5)); add.tap()
        sleep(3); shot("t4_reading"); sleep(200); shot("t4_after")
        XCTAssertTrue(app.navigationBars["読み取り結果の確認"].waitForExistence(timeout: 120)); sleep(2); shot("t4_review")
        app.buttons.matching(NSPredicate(format: "label CONTAINS '種類の荷物を作成'")).firstMatch.tap()
        sleep(2); shot("t5_dialog")
        app.buttons["今の荷物と入れ替える"].firstMatch.tap()
        XCTAssertTrue(app.buttons["積める輸送機器を提案"].waitForExistence(timeout: 20)); sleep(2); shot("t6_done")
    }
}
