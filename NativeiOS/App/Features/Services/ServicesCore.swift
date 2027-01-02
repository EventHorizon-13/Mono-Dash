// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

typealias SvcData = [String: Any]

enum SvcValues {
    static func text(_ v: Any?) -> String {
        switch v { case let s as String: return s; case let n as NSNumber: return n.stringValue
        case let a as [String]: return a.joined(separator: ", "); default: return "" }
    }
    static func int(_ v: Any?) -> Int { (v as? NSNumber)?.intValue ?? Int(text(v)) ?? 0 }
    static func rows(_ v: Any) -> [SvcData] {
        if let a = v as? [SvcData] { return a }
        if let d = v as? SvcData { for key in ["items","list","data"] { if let a = d[key] as? [SvcData] { return a } } }
        return []
    }
    static func first(_ obj: SvcData, _ keys: [String]) -> String {
        for k in keys { let t = text(obj[k]); if !t.isEmpty { return t } }; return ""
    }
    static func path(_ raw: String) -> String { raw.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn:"-._~"))) ?? "" }
    static func lines(_ raw: String) -> [String] { raw.components(separatedBy:.newlines).map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }.filter { !$0.isEmpty } }
}
struct SvcProblem: LocalizedError {
    let description: String
    init(_ description:String){ self.description=description }
    var errorDescription:String? {description}
}
enum SvcFieldKind {
    case text, secret, number, longText, toggle, choice([String]), choices([(String,String)])
    case remotePath(PanelAPI,SvcPathMode), remoteMounts(PanelAPI), fixedText
    case lookup(target:String, load:([String:String]) async throws -> [(String,String)])
}
struct SvcField: Identifiable {
    let id:String; let title:String; let kind:SvcFieldKind; let initial:String; let required:Bool; let visibleWhen:String?
    init(_ id:String,_ title:String,_ kind:SvcFieldKind = .text,_ initial:String="",_ required:Bool=false, when:String?=nil){
        self.id=id;self.title=title;self.kind=kind;self.initial=initial;self.required=required;self.visibleWhen=when
    }
}
enum SvcCompatibility {
    // Only retry an alternate endpoint when the route itself does not exist.
    // Never repeat a mutation after timeout, auth error or validation error.
    static func tryRoute(_ api:PanelAPI,_ method:String,_ first:String,_ fallback:String,body:SvcData) async throws -> Any {
        do { return try await api.request(method,first,body:body) }
        catch let e as PanelAPIError {
            guard e.status == 404 || e.status == 405 else {throw e}
            return try await api.request(method,fallback,body:body)
        }
    }
    static func fileLog(_ api:PanelAPI,type:String,id:Int,name:String="",page:Int=1,pageSize:Int=500,latest:Bool=true,extra:SvcData=[:]) async throws -> Any {
        var b=extra;b["type"]=type;b["id"]=id;b["page"]=page;b["pageSize"]=pageSize;b["latest"]=latest;b["taskID"]=""
        if !name.isEmpty { b["name"]=name }
        return try await tryRoute(api,"POST","/api/v2/files/read/"+SvcValues.path(type),"/api/v2/files/read",body:b)
    }
}
struct SvcEditor: View {
    let title:String, fields:[SvcField], confirm:String, dismissAfterSave:Bool
    let save:(SvcData) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var values:[String:String]
    @State private var busy=false
    @State private var confirmOpen=false
    @State private var error:String?
    init(_ title:String, _ fields:[SvcField], confirm:String="将修改服务器上的设置。", dismissAfterSave:Bool=true, save:@escaping (SvcData) async throws -> Void){
        self.title=title;self.fields=fields;self.confirm=confirm;self.dismissAfterSave=dismissAfterSave;self.save=save
        var v=[String:String](); for f in fields { v[f.id]=f.initial };_values=State(initialValue:v)
    }
    private func bind(_ f:SvcField)->Binding<String> { Binding(get:{ values[f.id] ?? "" },set:{values[f.id]=$0}) }
    @ViewBuilder private func control(_ f:SvcField)->some View {
        let b=bind(f)
        switch f.kind {
        case .lookup(let target,let load): NavigationLink(f.title){SvcOptionLookup(title:f.title,load:{try await load(values)},choose:{values[target]=$0})}
        case .fixedText: LabeledContent(f.title,value:b.wrappedValue)
        case .remotePath(let api,let mode):
            VStack(alignment:.leading,spacing:8){
                Text(f.title).font(.caption).foregroundStyle(.secondary)
                TextField(f.title,text:b).textInputAutocapitalization(.never).autocorrectionDisabled().font(.system(.body,design:.monospaced)).accessibilityIdentifier("svc.field."+f.id)
                NavigationLink{SvcRemotePathPicker(api:api,mode:mode,value:b)}label:{Label("浏览服务器路径",image: MonoIcon.folder.asset)}.accessibilityIdentifier("svc.path."+f.id)
            }
        case .remoteMounts(let api):
            NavigationLink{SvcRemoteMountsEditor(api:api,value:b)}label:{LabeledContent(f.title,value:SvcMountWire.count(b.wrappedValue).formatted())}
        case .toggle: Toggle(f.title,isOn:Binding(get:{b.wrappedValue=="true"},set:{b.wrappedValue=$0 ? "true":"false"}))
        case .choice(let a): Picker(f.title,selection:b){ ForEach(a,id:\.self){ Text($0).tag($0) } }
        case .choices(let a): Picker(f.title,selection:b){ ForEach(a.indices,id:\.self){ Text(a[$0].0).tag(a[$0].1) } }
        case .longText: Section(f.title){ TextEditor(text:b).font(.system(.body,design:.monospaced)).frame(minHeight:96).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("svc.field."+f.id) }
        case .secret: SecureField(f.title,text:b).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("svc.field."+f.id)
        default: VStack(alignment:.leading){ Text(f.title).font(.caption).foregroundStyle(.secondary); TextField(f.title,text:b).keyboardType(numberKind(f) ? .numbersAndPunctuation:.default).autocorrectionDisabled().textInputAutocapitalization(.never).accessibilityIdentifier("svc.field."+f.id) }
        }
    }
    private func numberKind(_ f:SvcField)->Bool{if case .number=f.kind{return true};return false}
    private func encoded() throws -> SvcData {
        var result=SvcData()
        for f in fields {if let condition=f.visibleWhen,values[condition] != "true"{continue};let s=values[f.id] ?? ""
            if f.required && s.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {throw SvcProblem("请填写「\(f.title)」。")}
            switch f.kind {case .lookup:continue;case .number: if !s.isEmpty { guard let n=Int(s) else {throw SvcProblem("「\(f.title)」需要整数。")};result[f.id]=n}
            case .toggle: result[f.id]=s=="true"
            case .remotePath: result[f.id]=s.isEmpty ? "" : try FilePaths.absolute(s)
            default: result[f.id]=s }
        };return result
    }
    var body:some View {
        Form { ForEach(fields){f in if f.visibleWhen==nil || values[f.visibleWhen ?? ""]=="true"{control(f)} }
            if let error { Text(error).foregroundStyle(.red) }
            Button { do{_=try encoded();confirmOpen=true}catch{self.error=error.localizedDescription} } label:{if busy {ProgressView()}else{ Text("提交") }}.disabled(busy).accessibilityIdentifier("svc.editor.submit")
        }.navigationTitle(title).navigationBarTitleDisplayMode(.inline).scrollDismissesKeyboard(.interactively)
        .confirmationDialog(title,isPresented:$confirmOpen,titleVisibility:.visible){Button("确认提交"){Task{busy=true;defer{busy=false};do{try await save(try encoded());if dismissAfterSave{dismiss()}}catch{self.error=error.localizedDescription}}};Button("取消",role:.cancel){}}message:{Text(confirm)}
    }
}
struct SvcJobEditor:View{
    let api:PanelAPI,title:String,fields:[SvcField],confirm:String
    let submit:(SvcData,String)async throws->Void
    @State private var job:String?
    init(_ api:PanelAPI,_ title:String,_ fields:[SvcField],confirm:String,submit:@escaping(SvcData,String)async throws->Void){self.api=api;self.title=title;self.fields=fields;self.confirm=confirm;self.submit=submit}
    var body:some View{if let job{OpTaskLog(api:api,id:job)}else{SvcEditor(title,fields,confirm:confirm,dismissAfterSave:false){v in let id=UUID().uuidString;try await submit(v,id);job=id}}}
}
struct SvcOptionLookup:View {
    let title:String,load:()async throws->[(String,String)],choose:(String)->Void
    @Environment(\.dismiss) private var dismiss
    var body:some View{SvcFetch(load:{try await load()}){v in let options=v as? [(String,String)] ?? [];List{if options.isEmpty{ContentUnavailableView("没有可选项",image: MonoIcon.tray.asset)}else{ForEach(options.indices,id:\.self){i in Button(options[i].0){choose(options[i].1);dismiss()}}}}}.navigationTitle(title)}
}
struct SvcAction:View {
    let title:String, detail:String, destructive:Bool, perform:() async throws -> Void
    @State private var show=false
    @State private var busy=false
    @State private var result:String?
    init(_ title:String,detail:String="",destructive:Bool=false,perform:@escaping () async throws -> Void){self.title=title;self.detail=detail;self.destructive=destructive;self.perform=perform}
    var body:some View{
        Button(role: destructive ? .destructive:nil){ show=true }label:{ HStack{ Text(title);if busy{ProgressView()} } }.disabled(busy)
        .confirmationDialog(title,isPresented:$show,titleVisibility:.visible){Button(title,role:destructive ? .destructive:nil){Task{busy=true;defer{busy=false};do{try await perform();result="操作已提交"}catch{result=error.localizedDescription}}};Button("取消",role:.cancel){}}message:{Text(detail)}
        .alert("操作结果",isPresented:Binding(get:{result != nil},set:{if !$0{result=nil}})){Button("好"){result=nil}}message:{Text(result ?? "")}
    }
}
struct SvcFetch<Content:View>:View {
    let load:() async throws -> Any, content:(Any)->Content
    @State private var value:Any?
    @State private var error:String?
    @State private var active=true
    init(load:@escaping () async throws -> Any,@ViewBuilder content:@escaping (Any)->Content){self.load=load;self.content=content}
    private func refresh()async{active=true;defer{active=false};do{let next=try await load();try Task.checkCancellation();value=next;error=nil}catch is CancellationError{}catch{self.error=error.localizedDescription}}
    var body:some View {
        Group{ if let error {ContentUnavailableView{Label("加载失败",image: MonoIcon.warning.asset)}description:{Text(error)}actions:{Button("重试"){Task{await refresh()}}} }
            else if let value {content(value)}else if active{ProgressView("正在加载")} }
        .task{await refresh()}.refreshable{await refresh()}
    }
}
struct SvcPaged<Detail:View>:View{
    // Only the catalog and certificate browser opt into an inline scope picker.
    let filters: AnyView?
    let customRow: ((SvcData) -> AnyView)?
    let catalog: Bool
    let title:String,api:PanelAPI,path:String,query:[String:String],image:((SvcData)->AnyView)?,makeBody:(Int,String)->SvcData,headline:[String],sub:[String],detail:(SvcData)->Detail
    @State private var rows:[SvcData]=[]
    @State private var page=1
    @State private var more=false
    @State private var busy=false
    @State private var q=""
    @State private var error:String?
    @State private var generation=UUID()
    init(_ title:String,_ api:PanelAPI,_ path:String,headline:[String],sub:[String]=[],query:[String:String]=[:],image:((SvcData)->AnyView)?=nil,
         filters: AnyView? = nil, catalog: Bool = false, row: ((SvcData) -> AnyView)? = nil,
         body:@escaping (Int,String)->SvcData={p,s in ["page":p,"pageSize":30,"info":s]},@ViewBuilder detail:@escaping(SvcData)->Detail){
        self.filters = filters; self.customRow = row; self.catalog = catalog
        self.title=title;self.api=api;self.path=path;self.headline=headline;self.sub=sub;self.query=query;self.image=image;self.makeBody=body;self.detail=detail}
    private func fetch(_ next:Int)async{
        if next>1 && busy{return};let g=UUID();generation=g;busy=true;error=nil
        defer{if generation==g {busy=false}}
        do{let val=try await api.request("POST",path,body:makeBody(next,q),query:query);try Task.checkCancellation();guard generation==g else{return}
            let items=SvcValues.rows(val);let total=(val as? SvcData)?["total"] as? Int
            rows=next==1 ? items:rows+items;page=next;more=total.map{rows.count<$0 && !items.isEmpty} ?? (items.count==30)
        }catch is CancellationError{}catch{if generation==g { self.error=error.localizedDescription }}
    }
    @ViewBuilder private var rowsSection: some View {
        if let error {
            Text(error).foregroundStyle(.red)
            Button("重试") { Task { await fetch(1) } }
        }
        ForEach(rows.indices, id: \.self) { i in
            let r = rows[i]
            NavigationLink { detail(r) } label: {
                if let customRow {
                    customRow(r)
                } else {
                    HStack(spacing: 12) {
                        if let image { image(r) }
                        SvcRow(r, headline: headline, sub: sub)
                    }
                }
            }
        }
        if more { Button("加载更多") { Task { await fetch(page + 1) } }.disabled(busy) }
        if busy { ProgressView().frame(maxWidth: .infinity) }
        else if error == nil && rows.isEmpty {
            ContentUnavailableView("没有结果", image: MonoIcon.tray.asset)
        }
    }

    @ViewBuilder private var pageList: some View {
        if let filters {
            let list = List {
                Section {
                    filters
                        .listRowInsets(EdgeInsets(top: 2, leading: catalog ? 20 : 0,
                                                  bottom: catalog ? 10 : 2, trailing: catalog ? 20 : 0))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                Section { rowsSection }
            }
            .listSectionSpacing(14)
            .contentMargins(.top, 6, for: .scrollContent)
            .searchable(text: $q, placement: .toolbar, prompt: "搜索")
            .searchToolbarBehavior(.minimize)
            if catalog { list.listStyle(.plain) }
            else { list.listStyle(.insetGrouped) }
        } else {
            List { rowsSection }
                .listStyle(.insetGrouped)
                .contentMargins(.top, 8, for: .scrollContent)
                .searchable(text: $q, placement: .toolbar, prompt: "搜索")
                .searchToolbarBehavior(.minimize)
        }
    }

    var body: some View {
        pageList
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .font(.subheadline)
            .task(id: q) {
                do {
                    try await Task.sleep(for: .milliseconds(220))
                    try Task.checkCancellation()
                    await fetch(1)
                } catch {}
            }
            .refreshable { await fetch(1) }
    }
}
struct SvcRow:View {
    let r:SvcData,headline:[String],sub:[String]
    init(_ r:SvcData,headline:[String],sub:[String]=[]){self.r=r;self.headline=headline;self.sub=sub}
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(SvcValues.first(r, headline)).font(.subheadline.weight(.medium))
            let subtitle = sub.map { SvcValues.text(r[$0]) }.filter { !$0.isEmpty }.joined(separator: " · ")
            if !subtitle.isEmpty { Text(subtitle).font(.footnote).foregroundStyle(.secondary) }
        }.padding(.vertical, 3)
    }
}
struct SvcFacts:View{
    let data:SvcData,keys:[(String,String)]
    init(_ data:SvcData,_ keys:[(String,String)]){self.data=data;self.keys=keys}
    var body:some View{ForEach(keys.indices,id:\.self){i in let (k,t)=keys[i]; let s=SvcValues.text(data[k]);if !s.isEmpty{LabeledContent(t){Text(s).textSelection(.enabled)}}}}
}
struct SvcText:View{let title:String, value:String;var body:some View{ScrollView{Text(value).font(.system(.body,design:.monospaced)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding()}.navigationTitle(title)}}
