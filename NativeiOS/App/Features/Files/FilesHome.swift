// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers
import UIKit
import PhotosUI
import Combine

enum FileSheetKind: String, Identifiable {
    case bundle, create, rename, copy, move, archive, extract, share, permissions, details, edit, path, remote, favorites, shares, recycle, downloads
    var id: String { rawValue }
    var title: String {
        switch self {
        case .bundle:return "打包下载";case .create: return "新建"; case .rename: return "重命名"; case .copy: return "复制到"; case .move:return "移动到"
        case .archive:return "压缩"; case .extract:return "解压"; case .share:return "分享文件"; case .permissions:return "权限与所有者"
        case .details:return "文件信息"; case .edit:return "编辑文本"; case .path:return "前往文件夹"; case .remote:return "远程下载"
        case .favorites:return "收藏"; case .shares:return "已分享"; case .recycle:return "回收站"; case .downloads:return "下载与传输"
        }
    }
}
@MainActor
final class FilesState: ObservableObject {
    let desk: FileDesk
    @Published var spec = FileSearchSpec()
    @Published var rows: [PanelFile] = []
    @Published var total = 0
    @Published var loading = false
    @Published var error: String?
    @Published var selection = Set<String>()
    @Published var sheet: FileSheetKind?
    @Published var target: [PanelFile] = []
    @Published var editMode = false
    @Published var deletePrompt: String?
    @Published var preview: DownloadedPanelFile?
    @Published var grid=false {didSet{UserDefaults.standard.set(grid,forKey:viewKey)}}
    var viewKey:String {"mono.file.grid."+desk.api.server.id.uuidString}
    private var pathKey:String {"mono.file.path."+desk.api.server.id.uuidString}
    let transfers: FileTransferCenter
    private var transferObservation:AnyCancellable?
    var transferName:String?{transfers.active?.name}
    var transferProgress:Double{transfers.progress}
    var transferHistory:[FileTransferRecord]{transfers.history}
    private var page = 0, generation = UUID()
    private var recoveringPath=false
    private var deleteGeneration = UUID(), pendingDeletion: [PanelFile] = []
    @Published var recycleEnabled=false
    @Published var forceDelete=false
    init(_ api: PanelAPI,initialPath:String?) {
        desk=FileDesk(api:api);transfers=FileTransferCenter.acquire(server:api.server.id)
        let last=UserDefaults.standard.string(forKey:pathKey)
        grid=UserDefaults.standard.bool(forKey:viewKey)
        recoveringPath=initialPath==nil && last != nil
        do {spec.path=try FilePaths.absolute(initialPath ?? last ?? "/")}catch{self.error=error.localizedDescription}
        transferObservation=transfers.objectWillChange.sink{[weak self] _ in self?.objectWillChange.send()}
    }
    func load(next: Bool = false) async {
        guard !next || (!loading && rows.count < total) else { return }
        let gen = UUID(), criteria = spec, p = next ? page + 1 : 1
        generation = gen; loading = true
        if !next { rows = []; total=0; page=0; selection=[] }
        defer { if generation == gen { loading = false } }
        do {
            let (fresh,n) = try await desk.items(criteria,page:p)
            try Task.checkCancellation()
            guard generation == gen, spec == criteria else {return}
            var seen=Set(rows.map(\.id)); rows += fresh.filter {seen.insert($0.id).inserted}; page=p; total = fresh.isEmpty ? rows.count : n;recoveringPath=false;UserDefaults.standard.set(criteria.path,forKey:pathKey)
        } catch is CancellationError {} catch { if generation == gen && !Task.isCancelled { if recoveringPath && criteria.path != "/" {recoveringPath=false; spec.path="/"}else{self.error=error.localizedDescription} } }
    }
    func openPath(_ path: String) throws { spec.query=""; spec.path = try FilePaths.absolute(path); selection=[]; editMode=false }
    func show(_ s: FileSheetKind, _ files: [PanelFile] = []) { target=files;sheet=s }
    func open(_ f: PanelFile) { if editMode { if selection.contains(f.path) { selection.remove(f.path) } else {selection.insert(f.path)}; return }
        if f.directory { do {try openPath(f.path)} catch {self.error=error.localizedDescription} }
        else if f.special {show(.details,[f])}
        else if f.isText && f.size <= 2*1024*1024 {show(.edit,[f])} else {startDownload(f)}
    }
    func askDelete(_ files: [PanelFile]) async {
        guard !files.isEmpty, !files.contains(where:{$0.path == "/"}) else{return}; let gen = UUID(); deleteGeneration=gen
        let recycle = (try? await desk.api.request("GET","/api/v2/files/recycle/status")) as? String
        guard gen == deleteGeneration else{return}; pendingDeletion=files;recycleEnabled=recycle == "Enable";forceDelete=false
        deletePrompt = recycle == "Enable" ? "将 \(files.count) 项移到服务器回收站？" : "服务器未确认回收站已开启。删除 \(files.count) 项可能无法恢复。"
    }
    func remove() async {
        let files=pendingDeletion; pendingDeletion=[]; guard !files.isEmpty else{return}; var completed=0
        do {for f in files { _ = try await desk.post("/del",["path":f.path,"isDir":f.directory,"forceDelete":forceDelete]); completed += 1 }; editMode=false }
        catch { self.error="已删除 \(completed)/\(files.count) 项。\(error.localizedDescription)" }
        await load()
    }
    func favorite(_ file: PanelFile) async {
        do { if file.favorite > 0 { _ = try await desk.post("/favorite/del",["id":file.favorite]) }
            else { _ = try await desk.post("/favorite",["path":file.path]) }; await load() }
        catch { self.error=error.localizedDescription }
    }
    func startDownload(_ f: PanelFile) {downloadMany([f])}
    func downloadMany(_ files:[PanelFile]) {
        guard !files.isEmpty, files.allSatisfy({!$0.directory && !$0.special}) else{return}
        let bytes=FilePaths.sumSizes(files.map(\.size))
        let display=files.count == 1 ? files[0].name:"\(files.count) 个文件"
        let items=files.map{FileTransferItem(path:$0.path,name:$0.name,size:$0.size,directory:false)}
        start(.init(name:display,direction:"download",origin:desk.api.server.baseURL.absoluteString,items:items,bundle:false,total:bytes)) { progress in
            var previous:Int64=0
            for (index,file) in files.enumerated() {
                try Task.checkCancellation()
                let offset=previous
                let url=try await self.desk.download(file){f in progress(bytes>0 ? (Double(offset)+f*Double(max(0,file.size)))/Double(bytes):(Double(index)+f)/Double(files.count))}
                previous = FilePaths.sumSizes([previous,file.size])
                if files.count == 1 && self.sheet == nil {self.preview = .init(url:url)}
            }
        }
    }
    func startBundle(_ files:[PanelFile]) {
        let items=files.map{FileTransferItem(path:$0.path,name:$0.name,size:$0.size,directory:$0.directory)}
        start(.init(name:"打包下载",direction:"download",origin:desk.api.server.baseURL.absoluteString,items:items,bundle:true,total:0)) {progress in
            let url = try await self.desk.bundle(files,progress:progress); if self.sheet == nil {self.preview = .init(url:url)}
        }
    }
    func upload(_ files:[URL],to overridePath:String?=nil,overwrite:Bool=false,cleanupRoot:URL?=nil) {
        guard !files.isEmpty else{return};guard Set(files.map(\.lastPathComponent)).count==files.count else {error="所选源文件中存在同名文件，请分批上传。";if let cleanupRoot{try? FileManager.default.removeItem(at:cleanupRoot)};return};let destination=overridePath ?? spec.path
        let sizes=files.map{ url -> Int64 in
            let scoped=url.startAccessingSecurityScopedResource();defer{if scoped {url.stopAccessingSecurityScopedResource()}}
            return Int64((try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0)
        }
        let sum=FilePaths.sumSizes(sizes), display=files.count == 1 ? files[0].lastPathComponent : "\(files.count) 个文件"
        let record=FileTransferRecord(name:display,direction:"upload",origin:desk.api.server.baseURL.absoluteString,items:[],bundle:false,total:sum)
        if !start(record,operation:{ progress in
            defer{if let cleanupRoot {try? FileManager.default.removeItem(at:cleanupRoot)}}
            for (index,url) in files.enumerated() {
                try Task.checkCancellation()
                let previous=FilePaths.sumSizes(Array(sizes.prefix(index)))
                try await self.desk.upload(url,to:destination,overwrite:overwrite) { fraction in
                    progress(sum>0 ? (Double(previous)+fraction*Double(sizes[index]))/Double(sum):(Double(index)+fraction)/Double(files.count))
                }
            };await self.load()
        }),let cleanupRoot {try? FileManager.default.removeItem(at:cleanupRoot)}
    }
    func retry(_ record: FileTransferRecord) {
        guard record.direction == "download",record.origin == desk.api.server.baseURL.absoluteString, record.status != "已完成" else{return}
        do {let files=try record.items.map{try PanelFile(["path":$0.path,"name":$0.name,"size":$0.size,"isDir":$0.directory])}
            if record.bundle {startBundle(files)}else{downloadMany(files)}
        }catch{self.error=error.localizedDescription}
    }
    @discardableResult private func start(_ record:FileTransferRecord,operation:@escaping @MainActor (@escaping @Sendable (Double)->Void) async throws ->Void)->Bool {
        let started=transfers.start(record,operation:operation,report:{[weak self] in self?.error=$0})
        if !started {error="请等待当前传输完成或先取消。"};return started
    }
    func cancelTransfer() {transfers.cancel()}

}
struct FilesHome: View {
    @StateObject private var state: FilesState
    @State private var search = ""
    @State private var importing = false
    @State private var photos:[PhotosPickerItem]=[]
    @State private var pickingPhotos=false
    @State private var uploadDraft:FileUploadDraft?
    @State private var showingTerminal=false
    init(api:PanelAPI,initialPath:String?=nil) { _state=StateObject(wrappedValue:FilesState(api,initialPath:initialPath)) }
    private var chosen:[PanelFile] {state.rows.filter { state.selection.contains($0.id) }}
    var body: some View {
        browser
            .navigationTitle("文件").searchable(text:$search,prompt:"搜索当前目录")
            .onChange(of:state.spec.path){_,_ in search=""}
            .task(id:search){try? await Task.sleep(for:.milliseconds(300));if !Task.isCancelled {state.spec.query=search}}
            .task(id:state.spec){await state.load()}
            .refreshable{await state.load()}
            .toolbar{browserToolbar}
            .sheet(item:$state.sheet){kind in NavigationStack{FileActionScreen(store:state,kind:kind,files:state.target)}}
            .sheet(item:$state.preview){file in previewScreen(file)}
            .fileImporter(isPresented:$importing,allowedContentTypes:[.item],allowsMultipleSelection:true,onCompletion:importFiles)
            .photosPicker(isPresented:$pickingPhotos,selection:$photos,maxSelectionCount:30,matching:.images,preferredItemEncoding:.current)
            .onChange(of:photos){_,picked in stagePhotos(picked)}
            .sheet(item:$uploadDraft){draft in FileUploadConfirm(draft:draft){overwrite in state.upload(draft.urls,to:draft.destination,overwrite:overwrite,cleanupRoot:draft.cleanupRoot)}}
            .navigationDestination(isPresented:$showingTerminal){TerminalHome(api:state.desk.api,target:.hostDirectory(path:state.spec.path))}
            .alert("删除文件？",isPresented:Binding(get:{state.deletePrompt != nil},set:{if !$0{state.deletePrompt=nil}})){
                deleteButtons
            }message:{Text((state.deletePrompt ?? "")+(state.recycleEnabled ? " 选择永久删除将无法恢复。":""))}
            .alert("文件操作失败",isPresented:Binding(get:{state.error != nil},set:{if !$0{state.error=nil}})){Button("好"){state.error=nil}}message:{Text(state.error ?? "")}
    }
    private var browser:some View {
        List {
            pathSection
            transferSection
            directorySection
        }
    }
    private var pathSection:some View {
        Section {
            HStack(spacing: 12) {
                if state.spec.path != "/" {
                    Button { try? state.openPath(FilePaths.parent(state.spec.path)) } label: {
                        Image(systemName: "arrow.up").frame(width: 44, height: 44)
                            .background(Color.monitorBlue.opacity(0.08), in: Circle())
                    }.accessibilityLabel("上一级")
                }
                Button { state.show(.path) } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "folder.fill").foregroundStyle(Color.monitorSpark)
                        Text(state.spec.path).font(.system(.subheadline, design: .monospaced))
                            .lineLimit(2).truncationMode(.middle).foregroundStyle(.primary)
                        Spacer(minLength: 2)
                        Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(.secondary)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }
            }.buttonStyle(.borderless)
        }
    }
    @ViewBuilder private var transferSection:some View {
        if let name=state.transferName {
            Section("传输中"){
                VStack(alignment:.leading){Text(name);if let active=state.transfers.active,active.total>0{ProgressView(value:state.transferProgress)}else{ProgressView()}}
                Button("取消传输",role:.cancel){state.cancelTransfer()}
            }
        }
    }
    private var directorySection:some View {
        Section {
            if state.loading && state.rows.isEmpty {ProgressView("正在读取目录…")}
            if !state.loading && state.rows.isEmpty {ContentUnavailableView("没有文件",systemImage:"folder",description:Text("当前目录为空，或没有符合条件的文件。"))}
            if state.grid {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:94),spacing:10)],spacing:16){ForEach(state.rows){f in gridTile(f)}}
                .listRowInsets(EdgeInsets(top:12,leading:12,bottom:12,trailing:12))
            }else {
                ForEach(state.rows){f in listRow(f)}
            }
            if state.rows.count < state.total {Button("载入更多（\(state.rows.count)/\(state.total)）"){Task{await state.load(next:true)}}.disabled(state.loading)}
        }
    }
    private func icon(_ file: PanelFile, grid: Bool) -> some View {
        let tint: Color
        let symbol: String
        let ext = file.suffix
        if file.directory { tint = .monitorSpark; symbol = "folder.fill" }
        else if file.symlink || file.special { tint = .secondary; symbol = file.symbol }
        else if file.isImage { tint = .monitorViolet; symbol = "photo" }
        else if ["zip","7z","tgz","tar","gz","bz2","xz","rar"].contains(ext) {
            tint = .monitorOchre; symbol = "doc.zipper"
        } else if ["json","sh","yaml","yml","conf","py","js","toml","css","html"].contains(ext) {
            tint = .monitorJade; symbol = "chevron.left.forwardslash.chevron.right"
        } else if ext == "pdf" { tint = .red; symbol = "doc.richtext" }
        else { tint = .secondary; symbol = file.symbol }
        return Image(systemName: symbol)
            .font(.system(size: grid ? 43 : 27, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: grid ? 60 : 36, height: grid ? 52 : 42)
            .accessibilityHidden(true)
    }
    private func gridTile(_ f:PanelFile)->some View {
        Button {state.open(f)}label:{
            VStack(spacing:6){
                icon(f, grid: true)
                Text(f.name).font(.caption).foregroundStyle(.primary).lineLimit(2).multilineTextAlignment(.center)
                if f.favorite>0{Image(systemName:"star.fill").font(.caption2).foregroundStyle(.orange)}
            }.frame(maxWidth:.infinity).frame(minHeight:80).contentShape(Rectangle())
                .overlay(alignment:.topTrailing){if state.editMode {selectionIcon(f)}}
        }.buttonStyle(.plain).accessibilityIdentifier("files.row."+f.path).contextMenu{fileMenu(f)}
    }
    private func selectionIcon(_ f:PanelFile)->some View {
        Image(systemName:state.selection.contains(f.id) ? "checkmark.circle.fill":"circle").foregroundStyle(Color.accentColor)
    }
    private func listRow(_ f:PanelFile)->some View {
        let summary=[f.directory ? "" : f.sizeLabel,f.modified].filter{!$0.isEmpty}.joined(separator:" · ")
        return Button {state.open(f)}label:{
            HStack(spacing:12){
                if state.editMode{selectionIcon(f)}
                icon(f, grid: false)
                VStack(alignment: .leading, spacing: 4) {
                    Text(f.name).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                        .lineLimit(2).truncationMode(.middle)
                    if !summary.isEmpty { Text(summary).font(.footnote).foregroundStyle(.secondary) }
                }
                Spacer()
                if f.favorite>0{Image(systemName:"star.fill").font(.caption).foregroundStyle(.orange)}
                if f.directory{Image(systemName:"chevron.right").font(.caption).foregroundStyle(.tertiary)}
            }
        }.accessibilityIdentifier("files.row."+f.path).contextMenu{fileMenu(f)}
    }
    @ToolbarContentBuilder private var browserToolbar:some ToolbarContent {
        ToolbarItem(placement:.topBarTrailing){optionsMenu}
        ToolbarItem(placement:.topBarTrailing){Button(state.editMode ? "完成":"选择"){state.editMode.toggle();state.selection=[]}}
        if state.editMode {
            ToolbarItem(placement:.bottomBar){selectAllButton}
            ToolbarItem(placement:.bottomBar){Menu("操作 (\(chosen.count))"){multiMenu(chosen)}.disabled(chosen.isEmpty)}
        }
    }
    private var selectAllButton:some View {
        let all=state.selection.count==state.rows.count && !state.rows.isEmpty
        return Button(all ? "取消全选":"全选已载入"){
            state.selection=all ? []:Set(state.rows.map(\.id))
        }.disabled(state.rows.isEmpty)
    }
    private var optionsMenu:some View {
        Menu {
            Button("上传文件",systemImage:"square.and.arrow.up"){importing=true}
            Button("从相册上传",systemImage:"photo.on.rectangle"){pickingPhotos=true}
            Button("新建",systemImage:"plus"){state.show(.create)}
            Button("远程下载",systemImage:"arrow.down.to.line"){state.show(.remote)}
            Divider()
            Button("收藏",systemImage:"star"){state.show(.favorites)}
            Button("已分享",systemImage:"person.2"){state.show(.shares)}
            Button("回收站",systemImage:"trash"){state.show(.recycle)}
            Button("下载与传输",systemImage:"arrow.down.circle"){state.show(.downloads)}
            Button("在此处打开终端",systemImage:"terminal"){showingTerminal=true}
            Button("刷新",systemImage:"arrow.clockwise"){Task{await state.load()}}
            Divider()
            Picker("排序",selection:$state.spec.sort){Text("名称").tag("name");Text("大小").tag("size");Text("修改时间").tag("modTime")}
            Picker("显示方式",selection:$state.grid){Text("列表").tag(false);Text("图标").tag(true)}
            Toggle("降序",isOn:$state.spec.descending)
            Toggle("显示隐藏文件",isOn:$state.spec.hidden)
            Toggle("搜索子目录",isOn:$state.spec.recursive)
        }label:{Image(systemName:"ellipsis.circle").accessibilityLabel("文件选项")}
    }
    private func previewScreen(_ file:DownloadedPanelFile)->some View {
        NavigationStack{
            PanelQuickLook(item:file.url).navigationTitle(file.url.lastPathComponent).navigationBarTitleDisplayMode(.inline)
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){state.preview=nil}};ToolbarItem(placement:.confirmationAction){ShareLink(item:file.url)}}
        }
    }
    @ViewBuilder private var deleteButtons:some View {
        Button(state.recycleEnabled ? "移到回收站":"删除",role:.destructive){state.forceDelete=false;Task{await state.remove()}}
        if state.recycleEnabled{Button("永久删除",role:.destructive){state.forceDelete=true;Task{await state.remove()}}}
        Button("取消",role:.cancel){}
    }
    private func importFiles(_ result:Result<[URL],Error>){
        switch result{
        case .success(let files):if !files.isEmpty{uploadDraft=FileUploadDraft(urls:files,destination:state.spec.path,cleanupRoot:nil)}
        case .failure(let error):state.error=error.localizedDescription
        }
    }
    private func stagePhotos(_ picked:[PhotosPickerItem]){
        guard !picked.isEmpty else{return}
        let destination=state.spec.path;photos=[]
        Task {do {uploadDraft=try await FilePhotoStaging.prepare(picked,destination:destination)}catch{state.error=error.localizedDescription}}
    }
    @ViewBuilder private func multiMenu(_ files:[PanelFile])->some View {
        if !files.isEmpty && files.allSatisfy({!$0.directory && !$0.special}) {Button(files.count>1 ? "分别下载":"下载",systemImage:"arrow.down"){state.downloadMany(files)}}
        if !files.contains(where:{$0.special}) && (files.count > 1 || files.first?.directory == true) {Button("打包下载",systemImage:"arrow.down.doc"){state.show(.bundle,files)}}
        Button("复制到",systemImage:"document.on.document"){state.show(.copy,files)}
        Button("移动到",systemImage:"folder"){state.show(.move,files)}
        if !files.contains(where:{$0.special}) {Button("压缩",systemImage:"archivebox"){state.show(.archive,files)}}
        Button("修改权限",systemImage:"lock"){state.show(.permissions,files)}
        Button("删除",systemImage:"trash",role:.destructive){Task {await state.askDelete(files)}}
    }
    @ViewBuilder private func fileMenu(_ f:PanelFile)->some View {
        Button("复制路径",systemImage:"document.on.clipboard"){UIPasteboard.general.string=f.path}
        Button("选择",systemImage:"checkmark.circle"){state.editMode=true;state.selection.insert(f.id)}
        Button("信息",systemImage:"info.circle"){state.show(.details,[f])}
        Button(f.favorite > 0 ? "取消收藏":"收藏",systemImage:"star"){Task {await state.favorite(f)}}
        if !f.directory {
            if !f.special {Button("下载 / 预览",systemImage:"arrow.down"){state.startDownload(f)}}
            if f.isText && f.size <= 2*1024*1024 {Button("编辑文本",systemImage:"pencil"){state.show(.edit,[f])}}
            if ["zip","tar","gz","bz2","xz","tgz","7z","rar"].contains(f.suffix) {Button("解压",systemImage:"archivebox"){state.show(.extract,[f])}}
        }
        Button("重命名",systemImage:"character.cursor.ibeam"){state.show(.rename,[f])}
        if !f.directory {Button(f.share.isEmpty ? "分享链接":"管理分享",systemImage:"square.and.arrow.up"){state.show(.share,[f])}}; multiMenu([f])
    }
}
