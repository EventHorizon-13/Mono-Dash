// SPDX-License-Identifier: GPL-3.0-only
import XCTest
@MainActor final class WorkspaceTests:XCTestCase {
    func testConnectThroughRealNativeFormNavigateAndReopen() throws {
        let app=XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","-mono.refresh.seconds","300"]
        app.launch()
        let add=app.buttons["servers.add"];XCTAssertTrue(add.waitForExistence(timeout:12))
        screenshot(app,"native-server-library-before-connect")
        add.tap()
        let name=app.textFields["edit.name"];XCTAssertTrue(name.waitForExistence(timeout:4))
        screenshot(app,"native-connection-form")
        name.tap();name.typeText("Mono CI")
        let host=app.textFields["edit.url"];host.tap();host.typeText("http://127.0.0.1:18437")
        let key=app.secureTextFields["edit.key"];key.tap();key.typeText("public-ui-fixture")
        app.buttons["edit.save"].tap()
        let row=app.profileRow(named:"Mono CI");XCTAssertTrue(row.waitForExistence(timeout:18),"Server validation: \(app.debugDescription)")
        screenshot(app,"native-server-library-connected")
        // A second profile must use the same normal connection and save path.
        app.buttons["servers.add"].tap()
        let secondName = app.textFields["edit.name"]
        XCTAssertTrue(secondName.waitForExistence(timeout: 5))
        secondName.tap(); secondName.typeText("Mono Secondary")
        let secondHost = app.textFields["edit.url"]
        secondHost.tap(); secondHost.typeText("http://127.0.0.1:18437")
        let secondKey = app.secureTextFields["edit.key"]
        secondKey.tap(); secondKey.typeText("public-ui-fixture")
        app.buttons["edit.save"].tap()
        XCTAssertTrue(app.profileRow(named: "Mono Secondary").waitForExistence(timeout: 18))
        XCTAssertTrue(row.exists)
        screenshot(app, "native-multiple-profiles")
        row.tap()
        XCTAssertTrue(app.buttons["workspace.exit"].waitForExistence(timeout:7))
        XCTAssertTrue(app.staticTexts["Mono CI Host"].firstMatch.waitForExistence(timeout:12),"Dashboard must show the signed server response")
        let readings = app.descendants(matching: .any)
        let cpu = readings["metric.cpu"].firstMatch
        let memory = readings["metric.memory"].firstMatch
        let disk = readings["metric.disk"].firstMatch
        XCTAssertTrue(cpu.waitForExistence(timeout: 8))
        XCTAssertTrue(memory.exists && disk.exists)
        XCTAssertTrue((cpu.value as? String)?.contains("12.5") == true)
        XCTAssertTrue((memory.value as? String)?.contains("25") == true)
        // This fixture has no diskData. Do not present missing storage as 0% usage.
        XCTAssertEqual(disk.value as? String, "—")
        screenshot(app,"native-dashboard")
        memory.tap()
        XCTAssertTrue(memory.isSelected, "Tapping the number should change the plotted series")
        XCTAssertFalse(cpu.isSelected)
        screenshot(app,"native-dashboard-memory")
        cpu.tap()
        XCTAssertTrue(cpu.isSelected)
        let pause = app.buttons["dashboard.pause"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 5))
        pause.tap()
        XCTAssertTrue(app.staticTexts["已暂停"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(cpu.exists)
        screenshot(app, "native-dashboard-paused")
        pause.tap()
        let hostDetails = app.descendants(matching: .any)["dashboard.host"].firstMatch
        for _ in 0..<4 {
            if hostDetails.exists && hostDetails.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(hostDetails.isHittable)
        hostDetails.tap()
        let virtualization = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "虚拟化")).firstMatch
        for _ in 0..<3 {
            if virtualization.exists && virtualization.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(virtualization.exists)
        XCTAssertFalse(app.debugDescription.contains("DO_NOT_DISPLAY"))
        XCTAssertFalse(app.debugDescription.contains("INTERNAL_HOST_ONLY"))
        screenshot(app, "native-virtualization")
        let more=app.tabBars.buttons["更多"];XCTAssertTrue(more.exists);more.tap()
        XCTAssertTrue(app.buttons["route.apps"].waitForExistence(timeout:6) || app.descendants(matching:.any)["route.apps"].firstMatch.exists)
        screenshot(app,"native-more-light")
        let diskRoute=app.descendants(matching:.any)["route.disks"].firstMatch
        for _ in 0..<5 { if diskRoute.exists && diskRoute.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(diskRoute.isHittable);diskRoute.tap()
        XCTAssertTrue(app.staticTexts["fixture-disk"].firstMatch.waitForExistence(timeout:10),"No storage response")
        app.tabBars.buttons["文件"].tap()
        let file=app.buttons["files.row./fixture.txt"].firstMatch
        XCTAssertTrue(file.waitForExistence(timeout:12),"No fixture response in file browser: \(app.debugDescription)")
        XCTAssertTrue(file.label.contains("fixture.txt"),"The actual fixture name must appear in the actionable row")
        XCTAssertTrue(file.isHittable,"The file must be navigable in the native list")
        screenshot(app,"native-files")
        file.tap()
        let editor=app.textViews["文件内容"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout:10),"Native text editor did not load")
        XCTAssertEqual(editor.value as? String,"Fixture file.","Must read file content, not just metadata")
        app.buttons["关闭"].firstMatch.tap()
        app.tabBars.buttons["更多"].tap()
        if app.navigationBars["磁盘"].exists { app.navigationBars.buttons.element(boundBy:0).tap() }
        let terminal=app.descendants(matching:.any)["route.terminal"].firstMatch
        for _ in 0..<5 { if terminal.exists && terminal.isHittable{break};app.swipeDown() }
        XCTAssertTrue(terminal.isHittable);terminal.tap()
        let banner=app.navigationBars["Mono PTY Fixture"]
        XCTAssertTrue(banner.waitForExistence(timeout:15),"The signed URLSession WebSocket must deliver the fixture's OSC title to native SwiftTerm. \(app.debugDescription)")
        screenshot(app,"native-terminal")
        app.buttons["终端选项"].tap();app.buttons["断开连接"].firstMatch.tap();app.buttons["断开"].firstMatch.tap()
        XCTAssertTrue(app.buttons["连接终端"].waitForExistence(timeout:6),"A closed socket must return the native terminal to idle")
        app.terminate();app.launch();XCTAssertTrue(app.profileRow(named:"Mono CI").waitForExistence(timeout:8),"Connection did not survive relaunch")
        XCTAssertTrue(app.profileRow(named: "Mono Secondary").waitForExistence(timeout: 8))
    }
    private func screenshot(_ app:XCUIApplication,_ name:String) {
        let a=XCTAttachment(screenshot:app.screenshot());a.name=name;a.lifetime = .keepAlways;add(a)
    }
}


@MainActor extension XCUIApplication {
    /// SwiftUI buttons combine their icon and title for VoiceOver: identify the
    /// actionable row rather than relying on a descendant static-text node.
    func profileRow(named title:String) -> XCUIElement {
        buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@ AND label == %@", "server.", title)).firstMatch
    }
}
