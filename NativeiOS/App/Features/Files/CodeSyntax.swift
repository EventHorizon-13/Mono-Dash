// SPDX-License-Identifier: GPL-3.0-only
import Foundation

enum CodeHighlightMode:String,CaseIterable,Identifiable {
    case automatic,plain,json,yaml,nginx
    var id:String{rawValue}
    var label:String{switch self{case .automatic:return "自动";case .plain:return "纯文本";case .json:return "JSON";case .yaml:return "YAML";case .nginx:return "Nginx"}}
    func resolved(for filename:String)->CodeHighlightMode {
        guard self == .automatic else{return self}
        let lower=filename.lowercased(),ext=(lower as NSString).pathExtension
        if ext=="json" {return .json}
        if ["yaml","yml"].contains(ext) {return .yaml}
        if ext=="conf" || lower=="nginx" || lower=="nginx.conf" {return .nginx}
        return .plain
    }
}
enum CodeTokenStyle:Equatable {case string,key,comment,literal,number,directive,variable,operatorToken}
struct CodeToken:Equatable {
    let range:NSRange
    let style:CodeTokenStyle
}
/// Stores logical UTF-16 line starts only, not copies of source content. Wrapped visual lines never become new line numbers.
struct CodeLineIndex {
    let starts:[Int]
    let length:Int
    let complete:Bool
    init(_ text:String,maxLines:Int=250_000) {
        let units=Array(text.utf16);length=units.count
        var result=[0],i=0
        while i<units.count {
            let u=units[i];i+=1
            if u==13 || u==10 || u==0x2028 || u==0x2029 {
                if u==13 && i<units.count && units[i]==10 {i+=1}
                if result.count>=maxLines {starts=[];complete=false;return}
                result.append(i)
            }
        }
        starts=result;complete=true
    }
    var count:Int {starts.count}
    func line(containing offset:Int)->Int? {
        guard complete,offset>=0,offset<=length,!starts.isEmpty else{return nil}
        var low=0,high=starts.count
        while low<high {let m=(low+high)/2;if starts[m]<=offset{low=m+1}else{high=m}}
        return low
    }
    func number(atStart offset:Int)->Int? {
        guard let line=line(containing:offset),line>0,starts[line-1]==offset else{return nil}
        return line
    }
}
enum CodeSyntax {
    static let maximumUTF16=96_000,maximumTokens=20_000
    /// Single-pass lexical styles for the three actual upstream grammars; bounded source length and token count.
    static func tokens(_ text:String,mode:CodeHighlightMode)->[CodeToken] {
        guard [.json,.yaml,.nginx].contains(mode),text.utf16.count<=maximumUTF16 else{return []}
        let units=Array(text.utf16),n=units.count
        var result=[CodeToken](),i=0,statementStart=true
        func horizontal(_ c:UInt16)->Bool {c==9 || c==32}
        func newline(_ c:UInt16)->Bool {c==10 || c==13 || c==0x2028 || c==0x2029}
        func digit(_ c:UInt16)->Bool {c>=48 && c<=57}
        func word(_ c:UInt16)->Bool {(c>=65 && c<=90)||(c>=97 && c<=122)||digit(c)||c==95||c==45||c==46||(c>=128 && !newline(c))}
        func afterSpace(_ at:Int)->Int {var j=at;while j<n && (horizontal(units[j]) || mode == .json && newline(units[j])){j+=1};return j}
        func keyColon(_ j:Int)->Bool {j<n && units[j]==58 && (mode != .yaml || j+1==n || horizontal(units[j+1]) || newline(units[j+1]) || [91,123].contains(units[j+1]))}
        func emit(_ start:Int,_ end:Int,_ style:CodeTokenStyle){if end>start,result.count<maximumTokens{result.append(.init(range:NSRange(location:start,length:end-start),style:style))}}
        while i<n && result.count<maximumTokens {
            let c=units[i],begin=i
            if newline(c){i+=1;statementStart=true;continue}
            if horizontal(c){i+=1;continue}
            if mode != .json && c==35 && (mode != .yaml || i==0 || horizontal(units[i-1]) || newline(units[i-1])) {
                i+=1;while i<n && !newline(units[i]){i+=1};emit(begin,i,.comment);continue
            }
            if c==34 || (c==39 && mode != .json) {
                let quote=c;i+=1
                while i<n {
                    if units[i]==92 && quote==34 && i+1<n {i+=2;continue}
                    if units[i]==quote {
                        i+=1
                        if mode == .yaml && quote==39 && i<n && units[i]==39 {i+=1;continue}
                        break
                    }
                    if newline(units[i]) {break}
                    i+=1
                }
                let after=afterSpace(i)
                emit(begin,i,mode != .nginx && keyColon(after) ? .key:.string)
                statementStart=false;continue
            }
            if mode == .nginx && c==36 {
                i+=1
                if i<n && units[i]==123 {i+=1;while i<n && word(units[i]){i+=1};if i<n && units[i]==125{i+=1}}
                else{while i<n && word(units[i]){i+=1}}
                emit(begin,i,.variable);statementStart=false;continue
            }
            if mode == .yaml && (c==38 || c==42 || c==33) {
                i+=1;while i<n && word(units[i]){i+=1};emit(begin,i,.variable);statementStart=false;continue
            }
            if digit(c) || ((c==45 || c==43) && i+1<n && digit(units[i+1])) {
                i+=1
                while i<n && (digit(units[i]) || [46,101,69,43,45].contains(units[i])){i+=1}
                emit(begin,i,.number);statementStart=false;continue
            }
            if word(c) {
                i+=1;while i<n && word(units[i]){i+=1}
                let value=String(decoding:units[begin..<i],as:UTF16.self).lowercased(),after=afterSpace(i)
                if mode == .yaml && keyColon(after) {emit(begin,i,.key)}
                else if ["true","false","null"].contains(value) || (mode != .json && ["yes","no","on","off"].contains(value)){emit(begin,i,.literal)}
                else if mode == .nginx && statementStart {emit(begin,i,.directive)}
                statementStart=false;continue
            }
            i+=1
            if [123,125,91,93,58,59,44].contains(c) {
                emit(begin,i,.operatorToken)
                if mode == .nginx {statementStart=[123,125,59].contains(c)}
            } else {statementStart=false}
        }
        return result
    }
}
