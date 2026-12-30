// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct FileCollections: View {
    @ObservedObject var store:FilesState
    let kind:FileSheetKind
    @Environment(\.dismiss) private var dismiss
    @State private var rows=[[String:Any]]()
    @State private var total=0
    @State private var page=1
    @State private var loading=false
    @State private var message:String?
    @State private var confirm:String?
    @State private var selected:[String:Any]?
    @State private var cached=[URL]()
    @State private var progress: [String:RemoteProgress] = [:]
    @State private var monitorError:String?
    private var keys:[String] {kind == .downloads ? rows.compactMap{$0["key"] as? String}:[]}
    var body:some View {
        List {
            if kind == .downloads {
                if let n=store.transferName {Section("本次传输"){Text(n);ProgressView(value:store.transferProgress);Button("取消传输"){store.cancelTransfer()}}}
                Section("此设备上的下载") {
                    ForEach(cached,id:\.self){u in NavigationLink {PanelQuickLook(item:u).navigationTitle(u.lastPathComponent).toolbar{ShareLink(item:u)}} label:{Label(u.lastPathComponent,systemImage:"doc")}.swipeActions {Button(role:.destructive){selected=["local":u];confirm="删除此设备下载的副本？服务器原件不会更改。"}label:{Label("删除",systemImage:"trash")}}}
                    if cached.isEmpty {Text("此面板还没有下载的文件").foregroundStyle(.secondary)}
                }
                if !store.transferHistory.isEmpty {Section("近期传输"){ForEach(Array(store.transferHistory.enumerated()),id:\.offset){Text($0.element)}}}
            }
            Section(kind == .downloads ? "服务器下载任务" : kind.title) {
                if !loading && rows.isEmpty {Text("暂无记录").foregroundStyle(.secondary)}
                ForEach(Array(rows.enumerated()),id:\.offset) {_,r in row(r)}
                if total>rows.count {Button("载入更多"){Task{await load(reset:false)}}.disabled(loading)}
            }
            if let monitorError { Text(monitorError).font(.caption).foregroundStyle(.secondary) }; if loading {ProgressView()}
            if kind == .recycle && !rows.isEmpty {Button("永久清空回收站",role:.destructive){selected=nil;confirm="永久清空此服务器回收站中的全部内容？此操作不可撤销。"}}
        }.task {await load()}.refreshable {await load()}
        .task(id:keys) {
            progress=[:];monitorError=nil
            do {try await store.desk.remoteProgress(keys:keys){progress=$0}}
            catch {if !Task.isCancelled {monitorError="实时进度不可用，可下拉刷新。"}}
        }
        .alert("未完成",isPresented:Binding(get:{message != nil},set:{if !$0{message=nil}})){Button("好"){}}message:{Text(message ?? "")}
        .confirmationDialog(confirm ?? "",isPresented:Binding(get:{confirm != nil},set:{if !$0 {confirm=nil}}),titleVisibility:.visible){Button("确认",role:.destructive){Task{await perform()}};Button("取消",role:.cancel){}}
    }
    @ViewBuilder private func row(_ d:[String:Any])->some View {
        let path=d["path"] as? String ?? d["sourcePath"] as? String ?? "", name=d["fileName"] as? String ?? d["name"] as? String ?? d["key"] as? String ?? path
        HStack {
            VStack(alignment:.leading,spacing:4) {Text(name.isEmpty ? path:name).lineLimit(2);if !path.isEmpty {Text(path).font(.caption).foregroundStyle(.secondary).lineLimit(2)};if let date=d["deleteTime"] as? String { Text(date).font(.caption2).foregroundStyle(.secondary) }}
            if let key=d["key"] as? String, let p=progress[key] { VStack(alignment:.trailing){ Text(p.name).font(.caption).lineLimit(1);ProgressView(value:p.ratio);Text(p.ratio.formatted(.percent.precision(.fractionLength(0)))).font(.caption2) }.frame(maxWidth:120)}
            Spacer()
            switch kind {
            case .favorites:
                Button {do{try store.openPath((d["isDir"] as? Bool == true) ? path:FilePaths.parent(path));dismiss()}catch{message=error.localizedDescription}} label:{Image(systemName:"folder")}.buttonStyle(.borderless).accessibilityLabel("打开目录")
                Button {selected=d;confirm="移除该收藏？不会删除原文件。"}label:{Image(systemName:"star.slash")}.buttonStyle(.borderless).accessibilityLabel("移除收藏")
            case .shares:
                if let c=d["code"] as? String,let u=try? store.desk.shareURL(c){ShareLink(item:u){Image(systemName:"square.and.arrow.up")}.buttonStyle(.borderless)}
                Button{selected=d;confirm="撤销此链接？已发送的链接将失效。"}label:{Image(systemName:"link.badge.plus").symbolRenderingMode(.monochrome)}.buttonStyle(.borderless).accessibilityLabel("撤销分享")
            case .recycle: Button("还原"){selected=d;confirm="将所选文件还原到原位置？"}.buttonStyle(.borderless)
            case .downloads: Button("停止"){selected=d;confirm="停止服务器上的此项下载？"}.buttonStyle(.borderless)
            default:EmptyView()
            }
        }
    }
    private func load(reset:Bool=true) async {
        guard !loading else{return};loading=true;defer{loading=false};do {
            let p=reset ? 1:page+1
            if kind == .downloads {
                cached=try DownloadShelf.files(store.desk.api.server.id)
                let d=try await store.desk.api.request("GET","/api/v2/files/wget/process/keys") as? [String:Any]
                rows=(d?["keys"] as? [String] ?? []).map{["key":$0]};total=rows.count
            }else {
                let route=kind == .favorites ? "/favorite/search":kind == .shares ? "/share/search":"/recycle/search"
                guard let d=try await store.desk.post(route,["page":p,"pageSize":50]) as? [String:Any] else{throw PanelAPIError.invalidResponse}
                let new=d["items"] as? [[String:Any]] ?? []
                rows = reset ? new:rows+new;page=p;total=new.isEmpty ? rows.count:d["total"] as? Int ?? rows.count
            }
        }catch{message=error.localizedDescription}
    }
    private func perform() async {
        do {let d=selected ?? [:];if let local=d["local"] as? URL {try DownloadShelf.remove(local,for:store.desk.api.server.id)}
            else {switch kind {
            case .favorites:guard let id=(d["id"] ?? d["ID"]) as? Int else{throw PanelAPIError.invalidResponse};_=try await store.desk.post("/favorite/del",["id":id])
            case .shares:guard let p=d["path"] as? String else{throw PanelAPIError.invalidResponse};_=try await store.desk.post("/share/del",["path":p])
            case .downloads:guard let key=d["key"] as? String else{throw PanelAPIError.invalidResponse};_=try await store.desk.post("/wget/stop",["key":key])
            case .recycle:
                if selected == nil {_=try await store.desk.post("/recycle/clear")}
                else {guard let from=d["from"] as? String,let n=d["rName"] as? String else{throw PanelAPIError.invalidResponse};_=try await store.desk.post("/recycle/reduce",["from":from,"rName":n])}
            default:break
            }}
            await load();await store.load()
        }catch{message=error.localizedDescription}
    }
}
enum DownloadShelf {
    static func root(_ server:UUID) throws ->URL {
        let base=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        var folder=base.appending(path:"PanelDownloads").appending(path:server.uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        var vals=URLResourceValues();vals.isExcludedFromBackup=true;try folder.setResourceValues(vals)
        return folder
    }
    static func files(_ server:UUID)throws->[URL]{
        let fm=FileManager.default
        return try fm.contentsOfDirectory(at:root(server),includingPropertiesForKeys:nil).flatMap{ folder in
            (try? fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.creationDateKey],options:.skipsHiddenFiles)) ?? []
        }.sorted { (($0.path as NSString).lastPathComponent).localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
    static func remove(_ file:URL,for server:UUID)throws {
        let rootURL=try root(server).standardizedFileURL
        let parent=file.deletingLastPathComponent().standardizedFileURL
        guard parent.deletingLastPathComponent().path == rootURL.path,UUID(uuidString:parent.lastPathComponent) != nil else{throw URLError(.noPermissionsToReadFile)}
        try FileManager.default.removeItem(at:parent)
    }
}

