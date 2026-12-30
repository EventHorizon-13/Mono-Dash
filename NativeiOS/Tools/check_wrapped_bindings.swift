// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SwiftParser
import SwiftSyntax

// Catch an error that swiftc -frontend -parse alone cannot detect without SwiftUI:
// property wrappers are not permitted on a declaration with multiple bindings.
let wrapperNames: Set<String> = ["State","StateObject","ObservedObject","Environment","EnvironmentObject","Binding","Bindable","Published","AppStorage","SceneStorage","FocusState","ScaledMetric","Namespace","Query","GestureState","FetchRequest"]

final class Walker: SyntaxVisitor {
    let source: [UInt8]
    var replacements: [(Range<Int>, [UInt8])] = []
    init(_ source: [UInt8]) { self.source = source; super.init(viewMode: .sourceAccurate) }
    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        let bs = Array(node.bindings)
        guard bs.count > 1, node.attributes.contains(where: {
            let name = $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription ?? ""
            return wrapperNames.contains(name.split(separator: ".").last.map(String.init) ?? name)
        }) else { return .visitChildren }
        let start = node.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = node.endPositionBeforeTrailingTrivia.utf8Offset
        let first = bs[0].positionAfterSkippingLeadingTrivia.utf8Offset
        let prefix = String(decoding: source[start..<first], as: UTF8.self)
        let lineStart = source[..<start].lastIndex(of: 10).map { $0+1 } ?? 0
        let indent = String(decoding: source[lineStart..<start].prefix(while: { $0 == 32 || $0 == 9 }), as: UTF8.self)
        let parts = bs.indices.map { n -> String in
            var binding = bs[n].with(\.trailingComma, nil).trimmedDescription
            if bs[n].typeAnnotation == nil && bs[n].initializer == nil {
                guard let type = bs[n...].compactMap({ $0.typeAnnotation?.type.trimmedDescription }).first
                else { fatalError("Cannot infer a shared type for " + binding) }
                binding += ": " + type
            }
            return prefix + binding
        }
        replacements.append((start..<end, Array(parts.joined(separator: "\n" + indent).utf8)))
        return .skipChildren
    }
}

let fix = CommandLine.arguments.dropFirst().first == "--fix"
var count = 0
for name in CommandLine.arguments.dropFirst(2) {
    let url = URL(fileURLWithPath: name)
    var bytes = [UInt8](try Data(contentsOf: url))
    let ast = Parser.parse(source: String(decoding: bytes, as: UTF8.self))
    let walker = Walker(bytes); walker.walk(ast)
    guard !walker.replacements.isEmpty else { continue }
    print("\(name): \(walker.replacements.count) grouped property wrappers")
    count += walker.replacements.count
    if fix {
        for (r, b) in walker.replacements.reversed() { bytes.replaceSubrange(r, with: b) }
        try Data(bytes).write(to: url)
    }
}
print("\(count) grouped property wrappers" + (fix ? " expanded." : " found."))
if !fix && count > 0 { exit(1) }
