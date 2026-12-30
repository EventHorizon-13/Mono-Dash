// SPDX-License-Identifier: GPL-3.0-only
import XCTest
import UIKit
import CoreGraphics

final class PreferencesAppearanceTests: XCTestCase {
    /// Test the actual rendered OS-native controls. The pixel comparison catches
    /// a saved Picker value that does not affect the app's appearance.
    func testRealSettingsAppearanceChangesAndPersists() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        // No theme launch argument, fake store, or developer appearance override.
        app.launch()
        try openSettings(app)

        try choose(.system, in: app)
        let initialSystem = try stableAppearance(app, named: "native-settings-system-before")
        try choose(.light, in: app)
        let light = try stableAppearance(app, named: "native-settings-light") { $0 > 150 }
        try choose(.dark, in: app)
        let dark = try stableAppearance(app, named: "native-settings-dark") { $0 < 105 }
        XCTAssertGreaterThan(light - dark, 75,
                             "Picker changes must affect real UI pixels, not only UserDefaults.")

        app.terminate()
        app.launch()
        try openSettings(app)
        // Reopen without setting dark again. A raw picker value is not evidence
        // that preferredColorScheme was actually applied on launch.
        try verifySelection(.dark,in:app)
        let relaunched = try stableAppearance(app, named: "native-settings-dark-after-relaunch") {
            abs($0 - dark) < 30
        }
        XCTAssertLessThan(relaunched, 105)

        try choose(.light, in: app)
        _ = try stableAppearance(app, named: "native-settings-light-restored") { $0 > 150 }
        try choose(.system, in: app)
        _ = try stableAppearance(app, named: "native-settings-system-restored") {
            abs($0 - initialSystem) < 30
        }

        // Restore the ordinary default for later profile/transport UI tests.
        // A fresh app state is never fabricated and no profile is added or removed.
        app.terminate()
        app.launch()
        try openSettings(app)
        try verifySelection(.system,in:app)
        _ = try stableAppearance(app, named: "native-settings-system-after-relaunch") {
            abs($0 - initialSystem) < 30
        }
    }

    private enum Mode: String {
        case system, light, dark
        var label: String {
            switch self { case .system:return "跟随系统";case .light:return "浅色";case .dark:return "深色" }
        }
        var english: String {
            switch self { case .system:return "Follow System";case .light:return "Light";case .dark:return "Dark" }
        }
    }

    private func openSettings(_ app: XCUIApplication) throws {
        let zh = app.tabBars.buttons["设置"]
        let en = app.tabBars.buttons["Settings"]
        let tab = zh.waitForExistence(timeout: 7) ? zh : en
        guard tab.exists, tab.isHittable else {
            XCTFail("Native Settings tab unavailable: \(app.debugDescription)")
            throw UIError.missingControl
        }
        tab.tap()
        _ = try appearanceRow(app)
    }

    private func appearanceRow(_ app: XCUIApplication) throws -> XCUIElement {
        let modes = [
            app.buttons["prefs.appearance.mode"],
            app.descendants(matching: .any)["prefs.appearance.mode"].firstMatch,
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", "显示模式", "Appearance")).firstMatch,
            app.staticTexts["显示模式"],
            app.staticTexts["Appearance"]
        ]
        for attempt in 0..<4 {
            if let row = modes.first(where: { $0.exists && $0.isHittable }) { return row }
            if attempt < 3 { app.swipeUp() }
        }
        XCTFail("Native appearance Picker unavailable: \(app.debugDescription)")
        throw UIError.missingControl
    }

    private func choose(_ mode: Mode, in app: XCUIApplication) throws {
        let picker = try appearanceRow(app)
        picker.tap()
        let id = "prefs.appearance." + mode.rawValue
        // SwiftUI presents a native menu on iPhone and may use a selection
        // screen on another device. It can expose options by label or ID.
        let candidates = [
            app.descendants(matching:.menuItem)[id].firstMatch,
            app.descendants(matching:.menuItem)[mode.label].firstMatch,
            app.descendants(matching:.menuItem)[mode.english].firstMatch,
            app.buttons[id],
            app.buttons[mode.label],
            app.buttons[mode.english],
            app.descendants(matching:.any)[id].firstMatch,
            app.staticTexts[mode.label],
            app.staticTexts[mode.english]
        ]
        for _ in 0..<12 {
            if let option = candidates.first(where: { $0.exists && $0.isHittable }) {
                option.tap()
                _ = try appearanceRow(app)
                try verifySelection(mode, in: app)
                return
            }
            Thread.sleep(forTimeInterval: 0.15)
        }
        XCTFail("Native selection option \(mode.label) unavailable: \(app.debugDescription)")
        throw UIError.missingControl
    }

    private func verifySelection(_ mode:Mode,in app:XCUIApplication) throws {
        let until = Date().addingTimeInterval(4)
        repeat {
            let row = try appearanceRow(app)
            let state = row.label + " " + (row.value as? String ?? "")
            if state.contains(mode.label) || state.contains(mode.english) { return }
            Thread.sleep(forTimeInterval:0.15)
        } while Date()<until
        XCTFail("VoiceOver's native Picker state did not report \(mode.label): \(app.debugDescription)")
        throw UIError.missingControl
    }

    private func luma(_ screenshot: XCUIScreenshot) throws -> Double {
        guard let image = screenshot.image.cgImage,
              let context = CGContext(data: nil, width: 48, height: 96,
                  bitsPerComponent: 8, bytesPerRow: 48*4,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data?.assumingMemoryBound(to: UInt8.self) else {
            throw UIError.pixelReadFailed
        }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x:0,y:0,width:48,height:96))
        var sum=0.0; var count=0
        // Exclude the status bar, tab bar, and side edges. This follows the
        // scrolling native settings list rather than a point on a glyph.
        for y in 16..<80 {
            for x in 3..<45 {
                let i = (y*48+x)*4
                sum += 0.2126*Double(data[i]) + 0.7152*Double(data[i+1]) + 0.0722*Double(data[i+2])
                count += 1
            }
        }
        return sum/Double(count)
    }

    private func stableAppearance(_ app: XCUIApplication, named name:String,
                                  expected: (Double)->Bool = { _ in true }) throws -> Double {
        var previous: Double?; var consecutive=0
        let deadline = Date().addingTimeInterval(9)
        repeat {
            let shot = app.screenshot()
            let value = try luma(shot)
            if let previous, abs(previous-value)<8, expected(value) { consecutive += 1 }
            else { consecutive=0 }
            if consecutive >= 2 {
                let a = XCTAttachment(screenshot:shot)
                a.name = name
                a.lifetime = .keepAlways
                add(a)
                return value
            }
            previous=value
            Thread.sleep(forTimeInterval:0.25)
        } while Date() < deadline
        let failure = XCTAttachment(screenshot:app.screenshot())
        failure.name = name + "-failure"
        failure.lifetime = .keepAlways
        add(failure)
        XCTFail("Rendered appearance \(name) did not reach its expected stable brightness (last: \(previous ?? -1)).")
        throw UIError.unstableAppearance
    }
    private enum UIError: Error { case missingControl, pixelReadFailed, unstableAppearance }
}
