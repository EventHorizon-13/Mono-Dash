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
    func testBracketFoldsRespectQuotedBracesNestedBlocksAndUTF16CRLF() {
        let text="{\r\n  \"a\": [\r\n    {\"s\":\"{\\\"🙂\"}\r\n  ],\r\n  \"other\":true\r\n}\r\n"
        let index=CodeFoldIndex(text,mode:.json)
        XCTAssertEqual(index.chunks,[1:.init(header:1,lastHidden:6),2:.init(header:2,lastHidden:4)])
        let inner=index.preview(source:text,collapsed:[2])
        XCTAssertEqual(inner?.sourceLines,[1,2,5,6,7])
        XCTAssertEqual(inner?.text,"{\r\n  \"a\": [  …（2 行）\r\n  \"other\":true\r\n}\r\n")
        XCTAssertEqual(inner?.sourceLine(forDisplayLine:3),5)
        XCTAssertEqual(inner?.displayLine(forSourceLine:4),2)
        XCTAssertEqual(inner?.displayLine(forSourceLine:7),5)
        XCTAssertEqual(index.preview(source:text,collapsed:[1,2])?.sourceLines,[1,7])
        XCTAssertEqual(index.preview(source:text,collapsed:[1,2])?.text,"{  …（5 行）\r\n")
        XCTAssertNil(index.preview(source:text,collapsed:[9]))
        XCTAssertNil(index.preview(source:text,collapsed:[]))
        // An incomplete unmatched root block is not offered for folding.
        XCTAssertTrue(CodeFoldIndex("{\n  \"a\": 7\n",mode:.json).chunks.isEmpty)
    }
    func testNginxStructuralFoldsIgnoreCommentsQuotesAndVariables() {
        let text="server {\n  # } ignored\n  location / {\n    set $target ${host};\n    return 200 \"{ ] }\";\n  }\n}"
        let index=CodeFoldIndex(text,mode:.nginx)
        XCTAssertEqual(index.chunks,[1:.init(header:1,lastHidden:7),3:.init(header:3,lastHidden:6)])
        XCTAssertEqual(index.preview(source:text,collapsed:[3])?.sourceLines,[1,2,3,7])
        XCTAssertEqual(index.preview(source:text,collapsed:[1])?.text,"server {  …（6 行）")
    }
    func testYAMLRelativeIndentationLiteralBlockAndSiblingFolds() {
        let text="services:\n  app:\n    command: |\n      # literal\n      echo ok\n        more literal\n    ports:\n      - 80\n  worker:\n    image: test\ndone: true"
        let index=CodeFoldIndex(text,mode:.yaml)
        XCTAssertEqual(index.chunks,[1:.init(header:1,lastHidden:10),2:.init(header:2,lastHidden:8),3:.init(header:3,lastHidden:6),7:.init(header:7,lastHidden:8),9:.init(header:9,lastHidden:10)])
        XCTAssertEqual(index.preview(source:text,collapsed:[3,9])?.sourceLines,[1,2,3,7,8,9,11])
        XCTAssertEqual(index.preview(source:text,collapsed:[1,7])?.sourceLines,[1,11])
        XCTAssertEqual(index.preview(source:text,collapsed:[7])?.sourceLines,[1,2,3,4,5,6,7,9,10,11])
        let scalar="script: |-\n  # literal, not YAML comment\nfinished: true"
        XCTAssertEqual(CodeFoldIndex(scalar,mode:.yaml).chunks,[1:.init(header:1,lastHidden:2)])
    }
    func testFoldLimitsAndProjectionOfUnicodeLineSeparators() {
        XCTAssertTrue(CodeFoldIndex("{\n}\n",mode:.plain).chunks.isEmpty)
        XCTAssertTrue(CodeFoldIndex(String(repeating:"x",count:CodeSyntax.maximumUTF16+1),mode:.json).chunks.isEmpty)
        let text="[\u{2028}🙂\u{2028}]\nnext"
        let index=CodeFoldIndex(text,mode:.json)
        XCTAssertEqual(index.preview(source:text,collapsed:[1])?.text,"[  …（2 行）\nnext")
        XCTAssertEqual(index.preview(source:text,collapsed:[1])?.sourceLines,[1,4])
        XCTAssertNil(index.preview(source:"different length",collapsed:[1]))
        XCTAssertNil(index.preview(source:text.replacingOccurrences(of:"next",with:"zzzz"),collapsed:[1]))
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
    @MainActor func testFoldingDoesNotChangeUnsavedBindingSelectionOrUndo() async throws {
        let original="{\n  \"group\": [\n    1\n  ]\n}\n"
        let edited=original.replacingOccurrences(of:"    1",with:"    2")
        var saveBuffer=original
        let model=FileTextEditor(text:Binding(get:{saveBuffer},set:{saveBuffer=$0}),fileName:"fixture.json",readOnly:false,findRequest:0)
        let host=NativeCodeEditor(frame:CGRect(x:0,y:0,width:320,height:400))
        let coordinator=model.makeCoordinator()
        coordinator.configure(host)
        host.editor.text=edited;host.editor.delegate=coordinator
        coordinator.textViewDidChange(host.editor)
        host.editor.selectedRange=NSRange(location:4,length:7)
        let undoBefore=host.editor.undoManager?.canUndo ?? false
        coordinator.refresh(host,immediate:true)
        try await Task.sleep(for:.milliseconds(100))
        host.layoutIfNeeded()
        let selection=host.editor.selectedRange,offset=host.editor.contentOffset
        XCTAssertEqual(saveBuffer,edited);XCTAssertNotEqual(saveBuffer,original)
        XCTAssertEqual(host.folds?.chunks[2],CodeFoldChunk(header:2,lastHidden:4))
        host.toggleFold(at:2)
        XCTAssertTrue(host.isFolded)
        XCTAssertFalse(host.displayEditor.isEditable)
        XCTAssertFalse(host.displayEditor.isSelectable)
        XCTAssertTrue(host.editor.isHidden)
        XCTAssertFalse(host.previewText?.contains("    2") ?? true)
        XCTAssertEqual(saveBuffer,edited)
        XCTAssertEqual(host.editor.text,edited)
        host.toggleFold(at:1)
        XCTAssertTrue(host.collapsedLines.contains(2))
        host.toggleFold(at:1)
        XCTAssertEqual(host.collapsedLines,[2])
        host.expandAll()
        XCTAssertFalse(host.isFolded)
        XCTAssertTrue(host.editor.isEditable)
        XCTAssertEqual(host.editor.text,edited);XCTAssertEqual(saveBuffer,edited)
        XCTAssertEqual(host.editor.selectedRange,selection);XCTAssertEqual(host.editor.contentOffset,offset)
        XCTAssertEqual(host.editor.undoManager?.canUndo ?? false,undoBefore)
        coordinator.cancel()
    }
}
#endif
