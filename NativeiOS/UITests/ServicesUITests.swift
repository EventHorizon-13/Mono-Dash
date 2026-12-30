// SPDX-License-Identifier: GPL-3.0-only
import XCTest

/// Exercises the normal user-facing connection form and signed network stack,
/// including a reversible server mutation. The server only runs on loopback.
final class ServicesUITests:XCTestCase {
    @MainActor func testWebsiteDomainLifecycleThroughNativeUI() throws {
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","-mono.refresh.seconds","300"]
        app.launch()
        let nonce=String(UUID().uuidString.lowercased().prefix(8))
        let profile="Services CI "+nonce
        let temporaryDomain="ui-"+nonce+".fixture.invalid"

        // The free application intentionally limits profiles. Normally this
        // suite is first. If the other suite has already created its fixture
        // connection, temporarily edit its name through the same real form
        // and restore that title on teardown instead of bypassing the limit.
        XCTAssertTrue(app.buttons["servers.add"].waitForExistence(timeout:12))
        let previous=app.profileRow(named:"Mono CI")
        let reused=previous.exists
        addTeardownBlock { [self] in
            app.terminate();app.launch()
            let row=app.profileRow(named:profile)
            guard row.waitForExistence(timeout:8) else{return}
            if reused {
                openProfileMenu(app,row:row,action:"编辑")
                replaceProfileName(app,with:"Mono CI")
                app.buttons["edit.save"].tap()
                XCTAssertTrue(app.profileRow(named:"Mono CI").waitForExistence(timeout:12))
            } else {
                openProfileMenu(app,row:row,action:"删除")
                tapConfirmation(app,"删除")
                XCTAssertTrue(app.buttons["servers.add"].waitForExistence(timeout:8))
                XCTAssertFalse(row.exists,"This test must leave the free profile slot available")
            }
        }

        if reused {
            openProfileMenu(app,row:previous,action:"编辑")
            replaceProfileName(app,with:profile)
        } else {
            app.buttons["servers.add"].tap()
            let name=app.textFields["edit.name"]
            XCTAssertTrue(name.waitForExistence(timeout:5));name.tap();name.typeText(profile)
            let host=app.textFields["edit.url"];host.tap();host.typeText("http://127.0.0.1:18437")
            let key=app.secureTextFields["edit.key"];key.tap();key.typeText("public-ui-fixture")
        }
        app.buttons["edit.save"].tap()
        let row=app.profileRow(named:profile)
        XCTAssertTrue(row.waitForExistence(timeout:18),"Connection validation must use the real signed API")
        row.tap()

        openDomains(app)
        capture(app,"native-website-domains-before")
        let add=element(app,"website.domain.add")
        XCTAssertTrue(add.waitForExistence(timeout:8));add.tap()
        let editor=app.textViews["svc.field.domain"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout:6));editor.tap();editor.typeText(temporaryDomain)
        let submit=app.buttons["svc.editor.submit"].firstMatch
        reveal(app,submit)
        submit.tap()
        let confirm=app.buttons["确认提交"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout:5));confirm.tap()
        XCTAssertTrue(add.waitForExistence(timeout:12),"Fixture must accept the exact signed creation body. \(app.debugDescription)")

        // Reopen the app and traverse the real website navigation again:
        // a client-side optimistic row would not pass this verification.
        reopen(app,profile:profile)
        openDomains(app)
        let entry=app.staticTexts[temporaryDomain].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout:10),"Newly created domain must be returned by GET")
        capture(app,"native-website-domain-added")
        entry.tap()
        let remove=app.buttons["删除域名"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout:5));remove.tap()
        tapConfirmation(app,"删除域名")
        let result=app.alerts["操作结果"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout:10),"Fixture must accept the returned domain ID")
        XCTAssertTrue(result.staticTexts["操作已提交"].exists,"The deletion must succeed on the server")
        result.buttons["好"].tap()

        reopen(app,profile:profile)
        openDomains(app)
        XCTAssertFalse(app.staticTexts[temporaryDomain].exists,"Removal must persist on the fixture")
        capture(app,"native-website-domain-restored")
    }
    @MainActor private func tapConfirmation(_ app:XCUIApplication,_ title:String){
        let sheet=app.sheets.buttons.matching(identifier:title).firstMatch
        if sheet.waitForExistence(timeout:3),sheet.isHittable{sheet.tap();return}
        let alert=app.alerts.buttons.matching(identifier:title).firstMatch
        if alert.waitForExistence(timeout:2),alert.isHittable{alert.tap();return}
        // iPad popovers may not be represented by a .sheet. Prefer the
        // visible modal button over the obscured initiating list row.
        let candidates=app.buttons.matching(identifier:title).allElementsBoundByIndex
        if let visible=candidates.reversed().first(where:{$0.exists && $0.isHittable}){visible.tap();return}
        XCTFail("No visible confirmation button: \(title)")
    }
    @MainActor private func element(_ app:XCUIApplication,_ id:String)->XCUIElement{
        app.descendants(matching:.any)[id].firstMatch
    }
    @MainActor private func reveal(_ app:XCUIApplication,_ element:XCUIElement){
        for _ in 0..<5 {if element.exists && element.isHittable{return};app.swipeUp()}
        XCTAssertTrue(element.exists && element.isHittable,"Element is not visible: \(element)")
    }
    @MainActor private func capture(_ app:XCUIApplication,_ name:String){
        let shot=XCTAttachment(screenshot:app.screenshot());shot.name=name;shot.lifetime = .keepAlways;add(shot)
    }
    @MainActor private func openProfileMenu(_ app:XCUIApplication,row:XCUIElement,action:String){
        row.swipeLeft()
        let button=app.buttons[action].firstMatch
        if !button.waitForExistence(timeout:2){
            row.press(forDuration:1)
        }
        XCTAssertTrue(button.waitForExistence(timeout:5));button.tap()
    }
    @MainActor private func replaceProfileName(_ app:XCUIApplication,with title:String){
        let name=app.textFields["edit.name"]
        XCTAssertTrue(name.waitForExistence(timeout:6))
        let old=name.value as? String ?? "";name.tap()
        name.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:old.count)+title)
        XCTAssertEqual(name.value as? String,title)
    }
    @MainActor private func reopen(_ app:XCUIApplication,profile:String){
        app.terminate();app.launch()
        let row=app.profileRow(named:profile)
        XCTAssertTrue(row.waitForExistence(timeout:10));row.tap()
    }
    @MainActor private func openDomains(_ app:XCUIApplication){
        XCTAssertTrue(app.buttons["workspace.exit"].waitForExistence(timeout:8))
        let websites=app.tabBars.buttons["网站"]
        XCTAssertTrue(websites.waitForExistence(timeout:6));websites.tap()
        let site=app.staticTexts["fixture.invalid"].firstMatch
        XCTAssertTrue(site.waitForExistence(timeout:12),"Website list must show actual fixture content")
        site.tap()
        let remark=app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@","Fixture website detail from API")).firstMatch
        XCTAssertTrue(remark.waitForExistence(timeout:10),"Website details must be fetched from the real API")
        let domains=element(app,"website.domains");reveal(app,domains);domains.tap()
        XCTAssertTrue(app.staticTexts["fixture.invalid"].firstMatch.waitForExistence(timeout:10),"Domain list must load actual response")
        XCTAssertTrue(element(app,"website.domain.add").waitForExistence(timeout:8))
    }
}
