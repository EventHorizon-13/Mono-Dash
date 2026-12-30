// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import MonoNative

final class CodeEditorTests:XCTestCase {
    private func pieces(_ source:String,_ mode:CodeHighlightMode,_ style:CodeTokenStyle)->[String] {
        CodeSyntax.tokens(source,mode:mode).filter{$0.style==style}.map{(source as NSString).substring(with:$0.range)}
    }
    func testUTF16LogicalLinesCRLFAndEndOfFile() {
        let text="甲🙂\r\nsecond\n\nω\r最後\u{2028}", index=CodeLineIndex(text)
        XCTAssertTrue(index.complete);XCTAssertEqual(index.count,6)
        XCTAssertEqual(index.starts,[0,5,12,13,15,18])
        XCTAssertEqual(index.line(containing:2),1);XCTAssertNil(index.number(atStart:2));XCTAssertEqual(index.number(atStart:5),2)
        XCTAssertEqual(index.number(atStart:text.utf16.count),6)
        XCTAssertEqual(CodeLineIndex("").number(atStart:0),1);XCTAssertFalse(CodeLineIndex("a\nb\nc",maxLines:2).complete)
    }
    func testRealJSONTokensWithEscapesAndEmoji() {
        let json=#"{"用戶🙂":"a\"b","n":-2.50e+3,"flag":true,"data":null}"#
        XCTAssertEqual(pieces(json,.json,.key),[#""用戶🙂""#,#""n""#,#""flag""#,#""data""#])
        XCTAssertEqual(pieces(json,.json,.string),[#""a\"b""#])
        XCTAssertEqual(pieces(json,.json,.number),["-2.50e+3"])
        XCTAssertEqual(pieces(json,.json,.literal),["true","null"])
    }
    func testYAMLCommentsURLsUnicodeAndQuotedApostrophe() {
        let yaml="name: 'O''Reilly'\nurl: https://example.invalid/foo#anchor # comment\nactive: true"
        XCTAssertEqual(pieces(yaml,.yaml,.key),["name","url","active"])
        XCTAssertEqual(pieces(yaml,.yaml,.comment),["# comment"])
        XCTAssertEqual(pieces(yaml,.yaml,.string),["'O''Reilly'"])
        XCTAssertEqual(pieces(yaml,.yaml,.literal),["true"])
    }
    func testNginxDirectivesVariablesComments() {
        let config="server {\n  listen 443;\n  proxy_set_header Host $host; # synthetic\n  return 200 \"OK\";\n}"
        XCTAssertEqual(pieces(config,.nginx,.directive),["server","listen","proxy_set_header","return"])
        XCTAssertEqual(pieces(config,.nginx,.variable),["$host"])
        XCTAssertEqual(pieces(config,.nginx,.comment),["# synthetic"])
        XCTAssertEqual(pieces(config,.nginx,.string),["\"OK\""])
    }
    func testLanguageResolutionAndBoundedStyling() {
        XCTAssertEqual(CodeHighlightMode.automatic.resolved(for:"SETTINGS.JSON"),.json)
        XCTAssertEqual(CodeHighlightMode.automatic.resolved(for:"docker-compose.yml"),.yaml)
        XCTAssertEqual(CodeHighlightMode.automatic.resolved(for:"nginx.conf"),.nginx)
        XCTAssertEqual(CodeHighlightMode.automatic.resolved(for:"file.sh"),.plain)
        XCTAssertTrue(CodeSyntax.tokens(String(repeating:"x",count:CodeSyntax.maximumUTF16+1),mode:.json).isEmpty)
        XCTAssertLessThanOrEqual(CodeSyntax.tokens(String(repeating:"{}",count:35_000),mode:.json).count,CodeSyntax.maximumTokens)
    }
}

#if canImport(UIKit)
import UIKit
import SwiftUI

final class NativeCodeEditorIntegrationTests:XCTestCase {
    @MainActor func testHighlightDoesNotChangeRealTextKitSourceSelectionOrUndo() async throws {
        let source="{\"key\":true}\n"
        let model=FileTextEditor(text:.constant(source),fileName:"fixture.json",readOnly:false,findRequest:0)
        let host=NativeCodeEditor(frame:CGRect(x:0,y:0,width:320,height:400))
        let coordinator=model.makeCoordinator()
        coordinator.configure(host)
        host.editor.text=source
        host.editor.selectedRange=NSRange(location:1,length:5)
        let undoBefore=host.editor.undoManager?.canUndo ?? false
        coordinator.refresh(host,immediate:true)
        try await Task.sleep(for:.milliseconds(100))
        XCTAssertEqual(host.editor.text,source)
        XCTAssertEqual(host.editor.selectedRange,NSRange(location:1,length:5))
        XCTAssertEqual(host.lineIndex?.count,2)
        XCTAssertEqual(host.editor.textStorage.attribute(.foregroundColor,at:2,effectiveRange:nil) as? UIColor,UIColor.systemBlue)
        XCTAssertEqual(host.editor.undoManager?.canUndo ?? false,undoBefore)
        var plain=model;plain.language = .plain;coordinator.parent=plain
        coordinator.refresh(host,immediate:true)
        try await Task.sleep(for:.milliseconds(100))
        XCTAssertEqual(host.editor.textStorage.attribute(.foregroundColor,at:2,effectiveRange:nil) as? UIColor,UIColor.label)
        XCTAssertEqual(host.editor.text,source)
        XCTAssertEqual(host.editor.selectedRange,NSRange(location:1,length:5))
        XCTAssertEqual(host.editor.undoManager?.canUndo ?? false,undoBefore)
        coordinator.cancel()
    }
}
#endif
