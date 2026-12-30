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
    @State private var shareDetails:PanelFile?
    @State private var favoriteDetails:PanelFile?
    private var keys:[String] {kind == .downloads ? rows.compactMap{$0["key"] as? String}:[]}
    var body:some View {
        collectionList
            .task{await load()}
            .refreshable{await load()}
            .task(id:store.transferName){if kind == .downloads && store.transferName==nil {cached=(try? DownloadShelf.files(store.desk.api.server.id)) ?? []}}
            .sheet(item:$shareDetails,onDismiss:{Task{await load()}}){f in NavigationStack{FileActionScreen(store:store,kind:.share,files:[f])}}
            .sheet(item:$favoriteDetails){f in NavigationStack{FileActionScreen(store:store,kind:.edit,files:[f])}}
            .task(id:kind){await pollExistingTransfers()}
            .task(id:keys){await watchCurrentKeys()}
            .alert("未完成",isPresented:Binding(get:{message != nil},set:{if !$0{message=nil}})){Button("好"){}}message:{Text(message ?? "")}
            .confirmationDialog(confirm ?? "",isPresented:Binding(get:{confirm != nil},set:{if !$0{confirm=nil}}),titleVisibility:.visible){
                Button("确认",role:.destructive){Task{await perform()}}
                Button("取消",role:.cancel){}
            }
    }
    private var collectionList:some View {
        List {
            if kind == .downloads {localDownloads}
            Section(kind == .downloads ? "服务器下载任务" : kind.title){
                if !loading && rows.isEmpty{Text("暂无记录").foregroundStyle(.secondary)}
                ForEach(Array(rows.enumerated()),id:\.offset){_,r in row(r)}
                if total>rows.count{Button("载入更多"){Task{await load(reset:false)}}.disabled(loading)}
            }
            if let monitorError{Text(monitorError).font(.caption).foregroundStyle(.secondary)}
            if loading{ProgressView()}
            if kind == .recycle && !rows.isEmpty{
                Button("永久清空回收站",role:.destructive){selected=nil;confirm="永久清空此服务器回收站中的全部内容？此操作不可撤销。"}
            }
        }
    }
    @ViewBuilder private var localDownloads:some View {
        if let active=store.transfers.active {currentTransfer(active)}
        Section("此设备上的下载"){
            ForEach(cached,id:\.self){u in localDownloadRow(u)}
            if cached.isEmpty{Text("此面板还没有下载的文件").foregroundStyle(.secondary)}
        }
        if !store.transferHistory.isEmpty{
            Section("近期传输"){
                ForEach(store.transferHistory){record in historyRow(record)}
                Button("清除已结束记录"){store.transfers.clearHistory()}
            }
        }
        if !cached.isEmpty{
            Button("删除全部本机下载",role:.destructive){selected=["allLocal":true];confirm="将删除此服务器档案下的所有本机下载副本，服务器原件不受影响。"}
                .disabled(store.transferName != nil)
        }
    }
    private func currentTransfer(_ active:FileTransferRecord)->some View {
        let byteCount=ByteCountFormatter.string(fromByteCount:store.transfers.transferred,countStyle:.file)
        let rate=ByteCountFormatter.string(fromByteCount:Int64(store.transfers.speed),countStyle:.file)
        return Section("本次传输"){
            Text(active.name)
            if active.total>0{ProgressView(value:store.transferProgress);Text(byteCount+" · "+rate+"/s").font(.caption).foregroundStyle(.secondary)}else{ProgressView()}
            Button("取消传输"){store.cancelTransfer()}
        }
    }
    private func localDownloadRow(_ u:URL)->some View {
        NavigationLink{
            PanelQuickLook(item:u).navigationTitle(u.lastPathComponent)
                .toolbar{ToolbarItem(placement:.topBarTrailing){ShareLink(item:u)}}
        }label:{Label(u.lastPathComponent,systemImage:"doc")}
        .swipeActions{Button(role:.destructive){selected=["local":u];confirm="删除此设备下载的副本？服务器原件不会更改。"}label:{Label("删除",systemImage:"trash")}}
    }
    private func historyRow(_ record:FileTransferRecord)->some View {
        VStack(alignment:.leading,spacing:5){
            HStack{Text(record.name).lineLimit(2);Spacer();Text(record.status).font(.caption).foregroundStyle(.secondary)}
            Text(record.date.formatted(.dateTime.month().day().hour().minute())).font(.caption2).foregroundStyle(.secondary)
            if let detail=record.detail {Text(detail).font(.caption).foregroundStyle(.secondary)}
            if record.status != "已完成" && record.status != "传输中" {
                if record.direction=="download" && record.origin==store.desk.api.server.baseURL.absoluteString {
                    Button("重新下载"){store.retry(record)}.buttonStyle(.borderless).disabled(store.transferName != nil)
                }else if record.direction=="upload"{Text("请重新选择未完成的源文件上传。").font(.caption).foregroundStyle(.secondary)}
            }
        }.swipeActions{Button(role:.destructive){store.transfers.removeRecord(record.id)}label:{Label("移除记录",systemImage:"trash")}.disabled(record.status=="传输中")}
    }
    private func row(_ d:[String:Any])->some View {
        let path=d["path"] as? String ?? d["sourcePath"] as? String ?? ""
        let name=d["fileName"] as? String ?? d["name"] as? String ?? d["key"] as? String ?? path
        return HStack {
            rowDetails(d,path:path,name:name)
            if let key=d["key"] as? String,let p=progress[key]{progressRow(p)}
            Spacer()
            rowActions(d,path:path,name:name)
        }
    }
    private func progressRow(_ p:RemoteProgress)->some View {
        VStack(alignment:.trailing){
            Text(p.name).font(.caption).lineLimit(1)
            ProgressView(value:p.ratio)
            Text(p.ratio.formatted(.percent.precision(.fractionLength(0)))).font(.caption2)
        }.frame(maxWidth:120)
    }
    private func rowDetails(_ d:[String:Any],path:String,name:String)->some View {
        VStack(alignment:.leading,spacing:4){
            Text(name.isEmpty ? path:name).lineLimit(2)
            if !path.isEmpty{Text(path).font(.caption).foregroundStyle(.secondary).lineLimit(2)}
            if let date=d["deleteTime"] as? String{Text(date).font(.caption2).foregroundStyle(.secondary)}
            if kind == .shares{
                if d["hasPassword"] as? Bool == true{Label("需要密码",systemImage:"lock").font(.caption2)}
                if d["permanent"] as? Bool == true {Text("永久有效").font(.caption2)}
                else if let expires=d["expiresAt"] as? NSNumber {Text(Date(timeIntervalSince1970:expires.doubleValue).formatted()).font(.caption2)}
            }
        }
    }
    @ViewBuilder private func rowActions(_ d:[String:Any],path:String,name:String)->some View {
        switch kind {
        case .favorites:
            let text=d["isTxt"] as? Bool == true && d["isDir"] as? Bool != true
            Button{openFavorite(path:path,name:name,isText:text,isDirectory:d["isDir"] as? Bool == true)}label:{Image(systemName:text ? "doc.text":"folder")}.buttonStyle(.borderless).accessibilityLabel("打开收藏")
            Button{selected=d;confirm="移除该收藏？不会删除原文件。"}label:{Image(systemName:"star.slash")}.buttonStyle(.borderless).accessibilityLabel("移除收藏")
        case .shares:
            if let c=d["code"] as? String,let u=try? store.desk.shareURL(c){ShareLink(item:u){Image(systemName:"square.and.arrow.up")}.buttonStyle(.borderless)}
            Button{openShare(d,path:path,name:name)}label:{Image(systemName:"slider.horizontal.3")}.buttonStyle(.borderless).accessibilityLabel("分享详情")
            Button{selected=d;confirm="撤销此链接？已发送的链接将失效。"}label:{Image(systemName:"xmark.circle").symbolRenderingMode(.monochrome)}.buttonStyle(.borderless).accessibilityLabel("撤销分享")
        case .recycle:
            Button("还原"){selected=d;confirm="将所选文件还原到原位置？"}.buttonStyle(.borderless)
            Button(role:.destructive){var item=d;item["permanentDelete"]=true;selected=item;confirm="永久删除这一回收站项目？无法恢复。"}label:{Image(systemName:"trash")}.buttonStyle(.borderless).accessibilityLabel("永久删除")
        case .downloads:
            Button("停止"){selected=d;confirm="停止服务器上的此项下载？"}.buttonStyle(.borderless)
        default:EmptyView()
        }
    }
    private func openFavorite(path:String,name:String,isText:Bool,isDirectory:Bool){
        do{
            if isText{favoriteDetails=try PanelFile(["name":name,"path":path]);return}
            try store.openPath(isDirectory ? path:FilePaths.parent(path));dismiss()
        }catch{message=error.localizedDescription}
    }
    private func openShare(_ data:[String:Any],path:String,name:String){
        do{shareDetails=try PanelFile(["path":path,"name":name,"shareCode":data["code"] as? String ?? ""])}
        catch{message=error.localizedDescription}
    }
    private func pollExistingTransfers()async {
        guard kind == .downloads else{return}
        while !Task.isCancelled {
            do{
                try await Task.sleep(for:.seconds(4))
                if let d=try await store.desk.api.request("GET","/api/v2/files/wget/process/keys") as? [String:Any],let live=d["keys"] as? [String],!Task.isCancelled {
                    rows=live.map{["key":$0]};total=rows.count
                }
            }catch{if Task.isCancelled{return}}
        }
    }
    private func watchCurrentKeys()async {
        progress=[:];monitorError=nil
        do {try await store.desk.remoteProgress(keys:keys){progress=$0}}
        catch{if !Task.isCancelled{monitorError="实时进度不可用，可下拉刷新。"}}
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
        do {let d=selected ?? [:];if d["allLocal"] as? Bool == true {for file in cached {try DownloadShelf.remove(file,for:store.desk.api.server.id)}}
            else if let local=d["local"] as? URL {try DownloadShelf.remove(local,for:store.desk.api.server.id)}
            else {switch kind {
            case .favorites:guard let id=(d["id"] ?? d["ID"]) as? Int else{throw PanelAPIError.invalidResponse};_=try await store.desk.post("/favorite/del",["id":id])
            case .shares:guard let p=d["path"] as? String else{throw PanelAPIError.invalidResponse};_=try await store.desk.post("/share/del",["path":p])
            case .downloads:guard let key=d["key"] as? String else{throw PanelAPIError.invalidResponse};_=try await store.desk.post("/wget/stop",["key":key])
            case .recycle:
                if selected == nil {_=try await store.desk.post("/recycle/clear")}
                else {guard let from=d["from"] as? String,let n=d["rName"] as? String else{throw PanelAPIError.invalidResponse};if d["permanentDelete"] as? Bool == true {let path=try FilePaths.join(from,n);_=try await store.desk.post("/del",["path":path,"isDir":d["isDir"] as? Bool ?? false,"forceDelete":true])}else{_=try await store.desk.post("/recycle/reduce",["from":from,"rName":n])}}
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
