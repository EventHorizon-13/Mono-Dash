// SPDX-License-Identifier: GPL-3.0-only
import XCTest
import UIKit
@testable import MonoNative

final class MonoIconTests: XCTestCase {
    func testEveryIconIsBundledAsATemplate() throws {
        for icon in MonoIcon.allCases {
            let image = try XCTUnwrap(UIImage(named: icon.asset), icon.asset)
            XCTAssertEqual(image.renderingMode, .alwaysTemplate, icon.asset)
        }
    }

    func testTabGlyphDimensions() throws {
        for icon in [MonoIcon.wave, .globe, .folder, .box, .more] {
            let image = try XCTUnwrap(UIImage(named: icon.asset))
            XCTAssertEqual(image.size, CGSize(width: 24, height: 24), icon.asset)
        }
    }
}
