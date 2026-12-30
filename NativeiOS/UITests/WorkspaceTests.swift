// SPDX-License-Identifier: GPL-3.0-only
import XCTest
final class WorkspaceTests:XCTestCase {
    func testConnectThroughRealNativeFormNavigateAndReopen() throws {
        let app=XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","-mono.refresh.seconds","300"]
        app.launch()
        let add=app.buttons["servers.add"];XCTAssertTrue(add.waitForExistence(timeout:12));add.tap()
        let name=app.textFields["edit.name"];XCTAssertTrue(name.waitForExistence(timeout:4))
        name.tap();name.typeText("Mono CI")
        let host=app.textFields["edit.url"];host.tap();host.typeText("http://127.0.0.1:18437")
        let key=app.secureTextFields["edit.key"];key.tap();key.typeText("public-ui-fixture")
        app.buttons["edit.save"].tap()
        let row=app.staticTexts["Mono CI"];XCTAssertTrue(row.waitForExistence(timeout:18),"Server validation: \(app.debugDescription)")
        row.tap()
        XCTAssertTrue(app.buttons["workspace.exit"].waitForExistence(timeout:7))
        let more=app.tabBars.buttons["更多"];XCTAssertTrue(more.exists);more.tap()
        XCTAssertTrue(app.buttons["route.apps"].waitForExistence(timeout:6) || app.descendants(matching:.any)["route.apps"].firstMatch.exists)
        screenshot(app,"native-more-light")
        app.tabBars.buttons["文件"].tap()
        let file=app.staticTexts["fixture.txt"].firstMatch;XCTAssertTrue(file.waitForExistence(timeout:12),"No fixture response in file browser: \(app.debugDescription)")
        screenshot(app,"native-files")
        app.terminate();app.launch();XCTAssertTrue(app.staticTexts["Mono CI"].waitForExistence(timeout:8),"Connection did not survive relaunch")
    }
    private func screenshot(_ app:XCUIApplication,_ name:String) {
        let a=XCTAttachment(screenshot:app.screenshot());a.name=name;a.lifetime = .keepAlways;add(a)
    }
}
