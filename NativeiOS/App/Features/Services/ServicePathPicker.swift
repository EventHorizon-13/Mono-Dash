// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

enum SvcPathMode:Equatable {case files,directories,both
    var title:String{switch self{case .files:"选择服务器文件";case .directories:"选择服务器目录";case .both:"选择服务器文件或目录"}}
    var canSelectDirectory:Bool{self != .files}
    var canSelectFile:Bool{self != .directories}
}

/// These pure helpers validate paths and the server's directory identity before
/// any selection. A missing/malformed/forbidden response isn't an empty folder.
enum SvcPathWire {
    static func initial(_ value:String,mode:SvcPathMode)->String {
        guard let absolute=try? FilePaths.absolute(value),!value.isEmpty else{return "/"}
        if mode == .directories || value.hasSuffix("/"){return absolute}
        return FilePaths.parent(absolute)
    }
    static func listing(_ raw:Any,path:String)throws->([PanelFile],Int) {
        let requested=try FilePaths.absolute(path)
        guard let d=raw as? SvcData,
              d["isDir"] as? Bool != false,
              d["isDir"] as? Bool==true || d["items"] is [Any] else{throw SvcProblem("面板没有返回有效的目录。")}
        if let actual=d["path"] as? String, !actual.isEmpty, try FilePaths.absolute(actual) != requested {throw SvcProblem("服务器返回了其他目录，未选取。")}
        let entries:[SvcData]
        if let rawItems=d["items"], !(rawItems is NSNull) {
            guard let valid=rawItems as? [SvcData] else{throw SvcProblem("面板返回的目录项目格式无效。")}
            entries=valid
        } else {entries=[]}
        let items=try entries.map{try PanelFile($0,in:requested)}
        guard items.allSatisfy({FilePaths.parent($0.path)==requested && $0.path != requested}) else{throw SvcProblem("目录中有越出当前目录的路径。")}
        return (items,max(items.count,SvcValues.int(d["itemTotal"])))
    }
}
struct SvcRemotePathPicker:View{
    let api:PanelAPI,mode:SvcPathMode
    @Binding var value:String
    @State private var path:String
    @State private var jump:String
    @State private var hidden=true
    @State private var loading=true
    @State private var total=0
    @State private var page=1
    @State private var revision=0
    @State private var items:[PanelFile]=[]
    @State private var loadedPath:String?
    @State private var error:String?
    @State private var invalidJump:String?
    @Environment(\.dismiss) private var dismiss
    init(api:PanelAPI,mode:SvcPathMode,value:Binding<String>){
        self.api=api;self.mode=mode;_value=value
        let initial=SvcPathWire.initial(value.wrappedValue,mode:mode)
        _path=State(initialValue:initial);_jump=State(initialValue:initial)
    }
    private var key:String{"\(path)|\(page)|\(hidden)|\(revision)"}
    private var ready:Bool{loadedPath==path && !loading && error==nil}
    var body:some View {
        List {
            Section("当前位置"){
                Text(path).font(.footnote.monospaced()).textSelection(.enabled)
                if path != "/" {Button{navigate(FilePaths.parent(path))}label:{Label("上一级",systemImage:"arrow.up")}}
                if mode.canSelectDirectory{Button("选取此目录"){choose(path)}.disabled(!ready)}
                HStack{TextField("输入要浏览的目录",text:$jump).textInputAutocapitalization(.never).autocorrectionDisabled().font(.system(.footnote,design:.monospaced)).accessibilityIdentifier("svc.path.jump");Button("跳转"){commitJump()}.buttonStyle(.borderless)}
                if let invalidJump{Text(invalidJump).foregroundStyle(.red).font(.footnote)}
            }
            if let error{Section{Label(error,systemImage:"exclamationmark.triangle").foregroundStyle(.secondary);Button("重试"){reload()}}}
            if error==nil{
                Section("文件与目录"){
                    ForEach(items){item in
                        if item.directory{
                            Button{navigate(item.path)}label:{HStack{fileLabel(item);Spacer();Image(systemName:"chevron.right").font(.caption).foregroundStyle(.tertiary)}}
                                .disabled(loading)
                        }else if mode.canSelectFile {
                            Button{choose(item.path)}label:{HStack{fileLabel(item);Spacer();if item.path==value{Image(systemName:"checkmark")}}}.disabled(!ready || (mode == .files && item.special))
                        }
                    }
                    if items.count<total{Button("载入更多"){page+=1}.disabled(loading || loadedPath != path)}
                    if loading{ProgressView()}
                    else if items.filter({$0.directory || mode.canSelectFile}).isEmpty {Text("没有符合条件的项目").foregroundStyle(.secondary)}
                }
            }
        }.navigationTitle(mode.title).navigationBarTitleDisplayMode(.inline)
        .toolbar{ToolbarItem(placement:.topBarTrailing){Menu{Toggle("显示隐藏项目",isOn:$hidden);Button("刷新",systemImage:"arrow.clockwise"){reload()};Button("返回根目录"){navigate("/")}}label:{Image(systemName:"ellipsis.circle")}.accessibilityLabel("目录选项")}}
        .task(id:key){let requestedKey=key;await load(requestedKey)}
        .onChange(of:hidden){_,_ in reload()}
    }
    private func fileLabel(_ item:PanelFile)->some View{VStack(alignment:.leading,spacing:2){
        Label(item.name,systemImage:item.symbol).foregroundStyle(.primary)
        if !item.mode.isEmpty || !item.user.isEmpty{Text([item.mode,item.user,item.group].filter{!$0.isEmpty}.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)}
    }}
    private func choose(_ path:String) {
        guard ready else{return}
        do{value=try FilePaths.absolute(path);dismiss()}catch{self.error=error.localizedDescription}
    }
    private func commitJump(){do{let p=try FilePaths.absolute(jump);invalidJump=nil;navigate(p)}catch{invalidJump=error.localizedDescription}}
    private func navigate(_ next:String){
        guard let next=try? FilePaths.absolute(next) else{return}
        path=next;jump=next;invalidJump=nil;reload()
    }
    private func reload(){loading=true;page=1;total=0;items=[];loadedPath=nil;error=nil;revision+=1}
    @MainActor private func load(_ request:String)async{
        guard request==key else{return}
        let directory=path,p=page,spec=FileSearchSpec(path:path,hidden:hidden)
        loading=true;error=nil
        defer{if request==key && !Task.isCancelled {loading=false}}
        do{
            let raw=try await FileDesk(api:api).post("/search",spec.body(page:p))
            let (fresh,count)=try SvcPathWire.listing(raw,path:directory)
            try Task.checkCancellation();guard request==key else{return}
            var seen=Set<String>()
            items=((p==1 ? []:items)+fresh).filter{seen.insert($0.path).inserted}
            total=fresh.isEmpty ? items.count:max(count,items.count)
            loadedPath=path
        }catch is CancellationError{}catch{
            if request==key && !Task.isCancelled{self.error=error.localizedDescription;loadedPath=nil}
        }
    }
}
struct SvcMountRow:Identifiable {
    let id=UUID()
    var source:String,target:String
}
enum SvcMountWire {
    static func initial(_ rows:Any?) -> String {
        let r=(rows as? [SvcData] ?? []).map{["source":SvcValues.text($0["source"]),"target":SvcValues.text($0["target"])]}
        return String(decoding:(try? JSONEncoder().encode(r)) ?? Data("[]".utf8),as:UTF8.self)
    }
    static func rows(_ raw:String)throws->[SvcMountRow] {
        if raw.isEmpty{return []}
        guard let list=try? JSONDecoder().decode([[String:String]].self,from:Data(raw.utf8)) else{throw SvcProblem("挂载数据格式无效。")}
        return list.map{SvcMountRow(source:$0["source"] ?? "",target:$0["target"] ?? "")}
    }
    static func count(_ raw:String)->Int{(try? rows(raw).count) ?? 0}
    static func encode(_ rows:[SvcMountRow])throws->String {
        let d=try rows.map{r in ["source":try FilePaths.absolute(r.source),"target":try FilePaths.absolute(r.target)]}
        return String(decoding:try JSONEncoder().encode(d),as:UTF8.self)
    }
    static func payload(_ raw:String)throws->[SvcData]{
        let data=Data(try encode(rows(raw)).utf8)
        return try JSONDecoder().decode([[String:String]].self,from:data).map{row in row.mapValues{$0 as Any}}
    }
}
struct SvcRemoteMountsEditor:View {
    let api:PanelAPI
    @Binding var value:String
    @State private var rows:[SvcMountRow]
    @State private var error:String?
    @Environment(\.dismiss) private var dismiss
    init(api:PanelAPI,value:Binding<String>){self.api=api;_value=value
        let parsed=Result{try SvcMountWire.rows(value.wrappedValue)}
        switch parsed{case .success(let r):_rows=State(initialValue:r);_error=State(initialValue:nil);case .failure(let e):_rows=State(initialValue:[]);_error=State(initialValue:e.localizedDescription)}
    }
    var body:some View{
        Form {
            if let error{Section{Text(error).foregroundStyle(.red)}}
            ForEach($rows){$row in Section("挂载"){
                TextField("服务器路径",text:$row.source).textInputAutocapitalization(.never).autocorrectionDisabled()
                NavigationLink{SvcRemotePathPicker(api:api,mode:.both,value:$row.source)}label:{Label("浏览服务器路径",systemImage:"folder")}
                TextField("容器中的绝对路径",text:$row.target).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("移除此挂载",role:.destructive){let id=row.id;rows.removeAll{$0.id==id}}
            }}
            Button("添加挂载",systemImage:"plus"){rows.append(SvcMountRow(source:"",target:""))}
        }.navigationTitle("路径挂载").navigationBarTitleDisplayMode(.inline)
        .toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){do{value=try SvcMountWire.encode(rows);dismiss()}catch{self.error=error.localizedDescription}}}}
    }
}
