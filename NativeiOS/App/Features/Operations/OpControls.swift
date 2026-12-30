// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import Foundation

typealias OpLoad = () async throws -> Any
struct OpJobReceipt { let api:PanelAPI, id:String }
typealias OpSend = (OpMap) async throws -> Any
enum OpKind { case text, multiline, secret, integer, toggle, lines, pick([String]) }
struct OpField: Identifiable {
    let id:String, title:String, kind:OpKind, required:Bool, note:String
    init(_ key:String,_ title:String,_ kind:OpKind = .text,_ required:Bool = false,_ note:String = "") { self.id=key;self.title=title;self.kind=kind;self.required=required;self.note=note }
}
struct OpForm: View {
    let title: String, fields:[OpField], summary:String
    let load: (() async throws -> OpMap)?
    let send:OpSend
    @State private var values:OpMap
    @State private var busy=false, ready=false, ask=false, submitted=false
    @State private var error="", result=""
    @State private var receipt:OpJobReceipt?
    init(_ title:String, fields:[OpField]=[], initial:OpMap=[:], summary:String="", load:(() async throws -> OpMap)?=nil, send:@escaping OpSend){
        self.title=title;self.fields=fields;self.summary=summary;self.load=load;self.send=send;_values=State(initialValue:initial)
    }
    var body:some View {
        Form {
            if !summary.isEmpty { Section { Text(summary).foregroundStyle(.secondary) } }
            if !ready && !busy && error.isEmpty || busy {ProgressView()} 
            if !error.isEmpty { Section("未完成"){Text(error).foregroundStyle(.red).textSelection(.enabled); if !ready{Button("重新读取"){Task{await prepare()}}} } }
            if ready { ForEach(fields){f in Section { field(f) } footer:{if !f.note.isEmpty{Text(f.note)}} } }
            if submitted { Section { Label("请求已被面板接受",systemImage:"checkmark.circle");if !result.isEmpty{ Text(result).textSelection(.enabled) };if let receipt {NavigationLink("查看任务进度和日志"){OpTaskLog(api:receipt.api,id:receipt.id)}} } }
            if ready && !submitted {Button("确认\(title)"){do{_ = try payload();ask=true}catch{self.error=error.localizedDescription}}.disabled(busy)}
        }.navigationTitle(title).navigationBarTitleDisplayMode(.inline).task{if !ready{await prepare()}}
        .confirmationDialog("确认\(title)？",isPresented:$ask,titleVisibility:.visible){Button("提交到服务器",role:.destructive){Task {await submit()}};Button("取消",role:.cancel){} } message:{Text(summary.isEmpty ? "操作将作用于当前选中的服务器。" : summary)}
    }
    private func bind(_ f:OpField)->Binding<String> { Binding(get:{if case .lines = f.kind, let a=values[f.id] as? [String]{return a.joined(separator:"\n")};return opText(values,f.id)},set:{values[f.id]=$0}) }
    @ViewBuilder private func field(_ f:OpField)->some View {
        switch f.kind {
        case .toggle: Toggle(f.title,isOn:Binding(get:{opBool(values,f.id)},set:{values[f.id]=$0}))
        case .pick(let choices): Picker(f.title,selection:bind(f)){ForEach(choices,id:\.self){Text($0).tag($0)}}
        case .secret: SecureField(f.title,text:bind(f)).textInputAutocapitalization(.never).autocorrectionDisabled()
        case .integer: TextField(f.title,text:bind(f)).keyboardType(.numberPad)
        case .multiline,.lines: VStack(alignment:.leading){Text(f.title).font(.subheadline);TextEditor(text:bind(f)).font(.system(.body,design:.monospaced)).frame(minHeight:90).autocorrectionDisabled().textInputAutocapitalization(.never)}
        case .text: TextField(f.title,text:bind(f)).autocorrectionDisabled().textInputAutocapitalization(.never)
        }
    }
    private func payload()throws->OpMap {
        var d = values
        for f in fields { let s=bind(f).wrappedValue
            if f.required && s.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{throw OpError("请填写「\(f.title)」。")}
            switch f.kind { case .integer: guard let n=Int(s.isEmpty ? "0" : s) else{throw OpError("「\(f.title)」必须是整数。")};d[f.id]=n
            case .lines:d[f.id]=s.components(separatedBy:.newlines).map{$0.trimmingCharacters(in:.whitespaces)}.filter{!$0.isEmpty}
            case .toggle:d[f.id]=opBool(values,f.id)
            case .pick(let choices):d[f.id]=s.isEmpty ? choices.first ?? "" : s
            default:d[f.id]=s }
        };return d
    }
    @MainActor private func prepare()async {busy=true;error="";defer{busy=false};do{if let load {let d = try await load(); values.merge(d){_,new in new}};for f in fields{if case .pick(let c) = f.kind,opText(values,f.id).isEmpty{values[f.id]=c.first}};ready=true}catch{if !Task.isCancelled{self.error=error.localizedDescription}}}
    @MainActor private func submit()async {guard !busy,!submitted else{return};busy=true;error="";defer{busy=false};do{let r=try await send(try payload());receipt=r as? OpJobReceipt;result=receipt?.id ?? opText(opMap(r),"taskID");if !result.isEmpty{result="任务 ID："+result};submitted=true}catch{self.error=error.localizedDescription}}
}
struct OpAction:View {
    let title:String,summary:String;let send:OpLoad
    init(_ title:String,_ summary:String="",_ send:@escaping OpLoad){self.title=title;self.summary=summary;self.send=send}
    var body:some View {NavigationLink(title){OpForm(title,summary:summary){_ in try await send()}}}
}
struct OpReader<Content:View>:View {
    let title:String,load:OpLoad;let display:(Any)->Content
    @State private var data:Any?,error:String?
    init(_ title:String,load:@escaping OpLoad,@ViewBuilder display:@escaping(Any)->Content){self.title=title;self.load=load;self.display=display}
    var body:some View {List {if let error {Text(error).foregroundStyle(.red);Button("重试"){Task{await refresh()}}};if let data{display(data)}else if error==nil{ProgressView()} }.navigationTitle(title).refreshable{await refresh()}.task{await refresh()} }
    @MainActor private func refresh()async{do{let d=try await load();try Task.checkCancellation();data=d;error=nil}catch{if !Task.isCancelled{self.error=error.localizedDescription}}}
}
struct OpRecords<Detail:View,Tools:View>:View {
    let title:String, load:(Int,String) async throws -> Any, label:(OpMap)->String, subtitle:(OpMap)->String, detail:(OpMap)->Detail, tools:()->Tools
    @State private var page=1,search="",applied="",rows:[OpMap]=[],total=0,err="",busy=true,serial=0
    init(_ title:String,load:@escaping(Int,String) async throws -> Any,label:@escaping(OpMap)->String,subtitle:@escaping(OpMap)->String={_ in ""},@ViewBuilder tools:@escaping()->Tools,@ViewBuilder detail:@escaping(OpMap)->Detail){self.title=title;self.load=load;self.label=label;self.subtitle=subtitle;self.tools=tools;self.detail=detail}
    var body:some View {
        List {
            tools()
            Section {
                if busy { ProgressView() }
                if !err.isEmpty { Text(err).foregroundStyle(.red);Button("重试"){Task{await refresh()}} }
                if !busy && rows.isEmpty && err.isEmpty{ContentUnavailableView.search(text:applied)}
                ForEach(rows.indices,id:\.self){i in let row=rows[i];NavigationLink { detail(row) }label:{VStack(alignment:.leading,spacing:3){Text(label(row));let s=subtitle(row);if !s.isEmpty{Text(s).font(.caption).foregroundStyle(.secondary)}}}}
            } footer:{if total>0{Text("共 \(total) 项")}}
            if page>1 || page*30<total {Section {HStack {Button("上一页"){page-=1}.disabled(page==1);Spacer();Text("\(page)").monospacedDigit();Spacer();Button("下一页"){page+=1}.disabled(page*30>=total)}.buttonStyle(.borderless)}}
        }.navigationTitle(title).searchable(text:$search,prompt:"搜索\(title)").onSubmit(of:.search){page=1;applied=search}.onChange(of:search){_,s in if s.isEmpty{page=1;applied=""}}
        .task(id:"\(page):\(applied)"){await refresh()}.refreshable{await refresh()}
    }
    @MainActor private func refresh()async{serial+=1;let n=serial;busy=true;err="";do{let x=try await load(page,applied);let items=try opItems(x);try Task.checkCancellation();guard n==serial else{return};if x is [OpMap]{rows=items.filter{applied.isEmpty || (label($0)+" "+subtitle($0)).localizedCaseInsensitiveContains(applied)};total=0}else{rows=items;total=opNumber(opMap(x),"total")};busy=false}catch{if !Task.isCancelled && n==serial{rows=[];total=0;busy=false;err=error.localizedDescription}}}
}
struct OpFacts:View {let d:OpMap,keys:[(String,String)];init(_ d:OpMap,_ keys:[(String,String)]){self.d=d;self.keys=keys}
    var body:some View {ForEach(keys.indices,id:\.self){i in let k=keys[i];let s=opValue(d,k.0);if !s.isEmpty{LabeledContent(k.1){Text(s).textSelection(.enabled).multilineTextAlignment(.trailing)}}}}
}
func opPost(_ api:PanelAPI,_ path:String,_ data:OpMap) async throws -> Any {try await api.request("POST","/api/v2/"+path,body:data)}
func opGet(_ api:PanelAPI,_ path:String) async throws -> Any {try await api.request("GET","/api/v2/"+path)}
func opPage(_ page:Int,_ text:String,_ key:String="info")->OpMap{["page":page,"pageSize":30,key:text]}

