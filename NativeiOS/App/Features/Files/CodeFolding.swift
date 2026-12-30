// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Logical source lines, one-based. Folding never rewrites an editable text storage.
struct CodeFoldChunk:Equatable {
    let header:Int
    let lastHidden:Int
    var hiddenCount:Int {lastHidden-header}
}
struct CodeFoldPreview {
    let text:String
    /// Maps each visible logical preview line to the corresponding original source line.
    let sourceLines:[Int]
    func sourceLine(forDisplayLine line:Int)->Int? {
        sourceLines.indices.contains(line-1) ? sourceLines[line-1]:nil
    }
    func displayLine(forSourceLine line:Int)->Int? {
        guard !sourceLines.isEmpty else{return nil}
        var low=0,high=sourceLines.count
        while low<high {let m=(low+high)/2;if sourceLines[m]<=line{low=m+1}else{high=m}}
        return max(1,low)
    }
}
struct CodeFoldIndex {
    let chunks:[Int:CodeFoldChunk]
    private let lines:CodeLineIndex
    private let indexedSource:String
    init(_ source:String,mode:CodeHighlightMode) {
        guard [.json,.nginx,.yaml].contains(mode),source.utf16.count<=CodeSyntax.maximumUTF16 else {
            lines=CodeLineIndex("",maxLines:1);indexedSource="";chunks=[:];return
        }
        let index=CodeLineIndex(source)
        lines=index;indexedSource=source
        let units=Array(source.utf16)
        guard index.complete else{chunks=[:];return}
        var found=[Int:CodeFoldChunk]()
        func add(_ header:Int,_ end:Int){
            guard end>header, end<=index.count else{return}
            if let previous=found[header],previous.lastHidden>=end{return}
            found[header]=CodeFoldChunk(header:header,lastHidden:end)
        }
        if mode == .yaml {
            for chunk in Self.indentChunks(units,lines:index) {add(chunk.header,chunk.lastHidden)}
        }else{
            for chunk in Self.bracketChunks(units,mode:mode) {add(chunk.header,chunk.lastHidden)}
        }
        chunks=found
    }
    /// Render a separate read-only projection, leaving the original immutable and available for save, undo and search.
    /// Nested selections remain in the requested set, so reopening a parent retains collapsed children.
    func preview(source:String,collapsed:Set<Int>)->CodeFoldPreview? {
        guard lines.complete,source.utf16.count==lines.length,source.utf16.elementsEqual(indexedSource.utf16),
              collapsed.contains(where:{chunks[$0] != nil}) else{return nil}
        let input=source as NSString
        var visible=[Int](),output="",row=1
        while row<=lines.count {
            let start=lines.starts[row-1],end=row<lines.count ? lines.starts[row]:lines.length
            visible.append(row)
            if collapsed.contains(row),let chunk=chunks[row] {
                var bodyEnd=end
                while bodyEnd>start && Self.newline(input.character(at:bodyEnd-1)){bodyEnd-=1}
                output+=input.substring(with:NSRange(location:start,length:bodyEnd-start))
                output+="  …（\(chunk.hiddenCount) 行）"
                let last=chunk.lastHidden
                // Preserve a trailing newline if there is another logical line after the folded block.
                if last<lines.count {
                    let after=lines.starts[last],lastStart=lines.starts[last-1]
                    var newlineStart=after
                    while newlineStart>lastStart && Self.newline(input.character(at:newlineStart-1)){newlineStart-=1}
                    output+=input.substring(with:NSRange(location:newlineStart,length:after-newlineStart))
                }
                row=last+1
            } else {
                output+=input.substring(with:NSRange(location:start,length:end-start))
                row+=1
            }
        }
        return .init(text:output,sourceLines:visible)
    }
    private static func newline(_ u:UInt16)->Bool {u==10 || u==13 || u==0x2028 || u==0x2029}
    private static func bracketChunks(_ u:[UInt16],mode:CodeHighlightMode)->[CodeFoldChunk]{
        var stack=[(opening:UInt16,line:Int)](),result=[CodeFoldChunk]()
        var i=0,row=1,quote:UInt16?,escaped=false,comment=false
        while i<u.count{
            let c=u[i];i+=1
            if newline(c) {
                if c==13 && i<u.count && u[i]==10{i+=1}
                row+=1;comment=false;escaped=false;continue
            }
            if comment{continue}
            if escaped {escaped=false;continue}
            if c==92 && (quote != nil || mode == .nginx){escaped=true;continue}
            if let active=quote {if c==active {quote=nil};continue}
            if c==34 || mode == .nginx && c==39 {quote=c;continue}
            if mode == .nginx {
                if c==35 {comment=true;continue}
                // nginx interpolation is not a structural block.
                if c==36 && i<u.count && u[i]==123 {
                    i+=1
                    while i<u.count && u[i] != 125 && !newline(u[i]) {i+=1}
                    if i<u.count && u[i]==125{i+=1}
                    continue
                }
            }
            if c==123 || mode == .json && c==91 {stack.append((c,row));continue}
            if c==125 || mode == .json && c==93 {
                let expected:UInt16=c==125 ? 123:91
                guard let open=stack.last,open.opening==expected else{stack.removeAll();continue}
                stack.removeLast()
                if row>open.line{result.append(.init(header:open.line,lastHidden:row))}
            }
        }
        return result
    }
    private static func indentChunks(_ u:[UInt16],lines:CodeLineIndex)->[CodeFoldChunk] {
        var stack=[(indent:Int,row:Int)](),result=[CodeFoldChunk](),previous:(indent:Int,row:Int,scalar:Bool)?
        var scalarIndent:Int?
        let scalarPattern=try? NSRegularExpression(pattern:#"(?:^|[: \t-])[|>][1-9+-]{0,2}[ \t]*(?:#.*)?$"#)
        func finish(_ end:Int){if let p=stack.popLast(),end>p.row{result.append(.init(header:p.row,lastHidden:end))}}
        var lastMeaningful=0
        for row in 1...lines.count {
            let start=lines.starts[row-1],end=row<lines.count ? lines.starts[row]:lines.length
            var first=start,indent=0
            while first<end && (u[first]==32 || u[first]==9){indent += u[first]==9 ? 8:1;first+=1}
            if first==end || newline(u[first]){continue}
            if let scalar=scalarIndent,indent>scalar {
                lastMeaningful=row;continue // including literal lines beginning with '#'
            }
            if let p=previous,p.scalar,indent>p.indent {
                stack.append((p.indent,p.row));scalarIndent=p.indent;previous=nil
                lastMeaningful=row;continue
            }
            if u[first]==35 {continue}
            scalarIndent=nil
            while let p=stack.last,indent<=p.indent{finish(lastMeaningful)}
            if let p=previous,indent>p.indent {stack.append((p.indent,p.row))}
            var bodyEnd=end;while bodyEnd>first && newline(u[bodyEnd-1]){bodyEnd-=1}
            let body=String(decoding:u[first..<bodyEnd],as:UTF16.self)
            let scalar=scalarPattern?.firstMatch(in:body,range:NSRange(location:0,length:body.utf16.count)) != nil
            previous=(indent,row,scalar)
            lastMeaningful=row
        }
        while !stack.isEmpty{finish(lastMeaningful)}
        return result
    }
}
