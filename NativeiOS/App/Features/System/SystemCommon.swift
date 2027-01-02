// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SwiftUI

func sysPath(_ method:String,_ path:String,_ api:PanelAPI,_ body:SysObject?=nil) async throws -> Any {
    try await api.request(method, "/api/v2/" + path, body:body)
}
struct SysNotice: View {
    let message:String; var retry:(() -> Void)? = nil
    var body:some View {
        VStack(alignment:.leading,spacing:6) { Label("请求未完成",image: MonoIcon.error.asset).font(.headline); Text(message).font(.footnote).textSelection(.enabled); if let retry { Button("重试", action:retry) } }.accessibilityElement(children:.contain)
    }
}
struct SysFacts: View {
    var obj:SysObject; var keys:[(String,String)]
    var body:some View {
        ForEach(keys.indices,id:\.self) { idx in
            let entry = keys[idx]
            if let value = obj[entry.0], !(value is NSNull), sysText(value,"") != "" {
                LabeledContent(entry.1) { Text(sysText(value)).multilineTextAlignment(.trailing).textSelection(.enabled) }
            }
        }
    }
}
struct SysMetric:View {
    let label:String; let value:Double?; var detail:String? = nil
    var body:some View { VStack(alignment:.leading,spacing:6) {
        LabeledContent(label) { Text(value.map { String(format:"%.1f%%", $0) } ?? "—").monospacedDigit() }
        if let value { ProgressView(value:min(100,max(0,value)),total:100).accessibilityHidden(true) }
        if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
    }.padding(.vertical,3).accessibilityElement(children:.combine) }
}
struct SysPage<Row:View>:View {
    let api:PanelAPI; let title:String; let route:String
    var filters:SysObject = [:]; var searchKey:String? = nil
    var generation:Int = 0; let row:(SysObject)->Row
    @State private var needle = ""
    @State private var submitted = ""
    @State private var page = 1
    @State private var total:Int?
    @State private var rows:[SysObject] = []
    @State private var fail:String?
    @State private var busy=false
    @State private var reload=0
    @State private var serial=0
    var body:some View { List {
        if busy { ProgressView("正在读取…") }
        if let fail { SysNotice(message:fail) { reload += 1 } }
        if !busy && fail == nil && rows.isEmpty { ContentUnavailableView("没有记录",image: MonoIcon.tray.asset) }
        ForEach(rows.indices,id:\.self) { i in row(rows[i]) }
        if page > 1 || (total.map { page*30 < $0 } ?? (rows.count == 30)) {
            HStack {
                Button("上一页") { page -= 1 }.disabled(page <= 1 || busy); Spacer()
                Text("第 \(page) 页").font(.footnote).foregroundStyle(.secondary); Spacer()
                Button("下一页") { page += 1 }.disabled(busy || (total.map { page*30 >= $0 } ?? (rows.count < 30)))
            }.buttonStyle(.borderless)
        }
    }.navigationTitle(title).modifier(SysSearch(enabled:searchKey != nil,text:$needle,submit: {
        submitted=needle.trimmingCharacters(in:.whitespacesAndNewlines); page=1; reload += 1
    })).refreshable { await load() }.task(id:"\(route)-\(submitted)-\(page)-\(generation)-\(reload)") { await load() }
    }
    @MainActor private func load() async {
        serial += 1; let token=serial; busy=true; fail=nil
        let n=page; var p=filters; p["page"]=n; p["pageSize"]=30
        if let searchKey, !submitted.isEmpty { p[searchKey]=submitted }
        defer { if serial==token { busy=false } }
        do { let v=try await sysPath("POST",route,api,p); let r=try sysRows(v)
            try Task.checkCancellation(); guard serial==token else {return}
            rows=r; total=(v as? SysObject).flatMap { sysInt($0["total"]) }
        } catch { if !Task.isCancelled && serial==token { rows=[]; total=nil; fail=error.localizedDescription } }
    }
}
private struct SysSearch:ViewModifier {
    let enabled:Bool; @Binding var text:String; let submit:()->Void
    @ViewBuilder func body(content:Content)->some View {
        if enabled { content.searchable(text:$text,prompt:"搜索").onSubmit(of:.search,submit).onChange(of:text) { _,v in if v.isEmpty { submit() } } }
        else { content }
    }
}
struct SysConfirmation:Identifiable {
    let id=UUID(); let title:String; let details:String; var destructive:Bool=true; let execute:@MainActor ()async throws->Void
}
struct SysActionState:ViewModifier {
    @Binding var pending:SysConfirmation?; @State private var working=false
    @State private var failure:String?
    func body(content:Content)->some View {
        content.disabled(working)
        .overlay { if working { ProgressView("正在提交…").padding().glassEffect(.regular,in:.rect(cornerRadius:16)) } }
        .alert(pending?.title ?? "",isPresented:Binding(get:{pending != nil},set:{ if !$0 {pending=nil} }),presenting:pending) { job in
            Button("取消",role:.cancel){}
            Button("确认",role:job.destructive ? .destructive : nil) { Task { @MainActor in
                working=true; defer {working=false}
                do { try await job.execute() } catch { failure=error.localizedDescription }
            } }
        } message: { Text($0.details) }
        .alert("操作未完成",isPresented:Binding(get:{failure != nil},set:{ if !$0 {failure=nil} })) { Button("好") {failure=nil} } message:{ Text(failure ?? "") }
    }
}
extension View {
    func sysActions(_ action:Binding<SysConfirmation?>) -> some View { modifier(SysActionState(pending:action)) }
}
struct SysListLabel:View {
    let title:String; let detail:String; var symbol: MonoIcon?=nil
    var body:some View { HStack { if let symbol { MonoGlyph(symbol, size: 20).foregroundStyle(.tint).frame(width:26) }
        VStack(alignment:.leading,spacing:4) { Text(title); if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) } }
    }.accessibilityElement(children:.combine) }
}
