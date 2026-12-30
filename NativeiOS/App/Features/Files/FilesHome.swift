// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers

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
    @Published var transferName: String?
    @Published var transferProgress: Double = 0
    @Published var transferHistory:[String] = []
    private var page = 0, generation = UUID(), transferTask: Task<Void,Never>?
    private var deleteGeneration = UUID(), pendingDeletion: [PanelFile] = []
    init(_ api: PanelAPI,initialPath:String) {
        desk=FileDesk(api:api)
        do {spec.path=try FilePaths.absolute(initialPath)}catch{self.error=error.localizedDescription}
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
            var seen=Set(rows.map(\.id)); rows += fresh.filter {seen.insert($0.id).inserted}; page=p; total = fresh.isEmpty ? rows.count : n
        } catch is CancellationError {} catch { if generation == gen && !Task.isCancelled { self.error=error.localizedDescription } }
    }
    func openPath(_ path: String) throws { spec.query=""; spec.path = try FilePaths.absolute(path); selection=[]; editMode=false }
    func show(_ s: FileSheetKind, _ files: [PanelFile] = []) { target=files;sheet=s }
    func open(_ f: PanelFile) { if editMode { if selection.contains(f.path) { selection.remove(f.path) } else {selection.insert(f.path)}; return }
        if f.directory { do {try openPath(f.path)} catch {self.error=error.localizedDescription} }
        else if f.isText && f.size <= 2*1024*1024 {show(.edit,[f])} else {startDownload(f)}
    }
    func askDelete(_ files: [PanelFile]) async {
        guard !files.isEmpty, !files.contains(where:{$0.path == "/"}) else{return}; let gen = UUID(); deleteGeneration=gen
        let recycle = (try? await desk.api.request("GET","/api/v2/files/recycle/status")) as? String
        guard gen == deleteGeneration else{return}; pendingDeletion=files
        deletePrompt = recycle == "Enable" ? "将 \(files.count) 项移到服务器回收站？" : "服务器未确认回收站已开启。删除 \(files.count) 项可能无法恢复。"
    }
    func remove() async {
        let files=pendingDeletion; pendingDeletion=[]; guard !files.isEmpty else{return}; var completed=0
        do {for f in files { _ = try await desk.post("/del",["path":f.path,"isDir":f.directory,"forceDelete":false]); completed += 1 }; editMode=false }
        catch { self.error="已删除 \(completed)/\(files.count) 项。\(error.localizedDescription)" }
        await load()
    }
    func favorite(_ file: PanelFile) async {
        do { if file.favorite > 0 { _ = try await desk.post("/favorite/del",["id":file.favorite]) }
            else { _ = try await desk.post("/favorite",["path":file.path]) }; await load() }
        catch { self.error=error.localizedDescription }
    }
    func startDownload(_ f: PanelFile) {
        start(f.name,direction:"download",bytes:f.size) { progress in let url = try await self.desk.download(f,progress:progress); self.preview = .init(url:url) }
    }
    func startBundle(_ files:[PanelFile]) {
        start("打包下载",direction:"download",bytes:0) {progress in
            let url = try await self.desk.bundle(files,progress:progress); self.preview = .init(url:url)
        }
    }
    func upload(_ files:[URL]) {
        let destination=spec.path
        let sizes=files.map{ url -> Int64 in
            let scoped=url.startAccessingSecurityScopedResource();defer{if scoped {url.stopAccessingSecurityScopedResource()}}
            return Int64((try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0)
        }
        let sum=sizes.reduce(0,+)
        start(files.count == 1 ? files[0].lastPathComponent : "\(files.count) 个文件",direction:"upload",bytes:sum) { progress in
            for (index,url) in files.enumerated() {
                let previous=sizes.prefix(index).reduce(0,+)
                try await self.desk.upload(url,to:destination) { fraction in
                    progress(sum>0 ? (Double(previous)+fraction*Double(sizes[index]))/Double(sum):(Double(index)+fraction)/Double(files.count))
                }
            }; await self.load()
        }
    }
    private func start(_ name:String,direction:String,bytes:Int64,operation:@escaping @MainActor (@escaping @Sendable (Double)->Void) async throws ->Void) {
        guard transferTask == nil else { error="请等待当前传输完成或先取消。";return }
        transferName=name; transferProgress=0
        let id=UUID().uuidString, since=Date()
        transferTask=Task {
            await NativeActivity.beginTransfer(id:id,name:name,direction:direction)
            var failed=false, lastLive = Date.distantPast
            do { try await operation { f in Task { @MainActor [weak self] in
                guard let self, self.transferName == name else {return}; self.transferProgress=f
                if Date().timeIntervalSince(lastLive) >= 1, bytes > 0 {
                    lastLive=Date(); let done=Int64(min(1,max(0,f))*Double(bytes))
                    await NativeActivity.updateTransfer(id:id,transferred:done,total:bytes,speed:Double(done)/max(1,Date().timeIntervalSince(since)))
                }
            } }; transferHistory.insert(name+" · 已完成",at:0) }
            catch { failed=true; if !Task.isCancelled { self.error=error.localizedDescription }; transferHistory.insert(name+(Task.isCancelled ? " · 已取消":" · 失败"),at:0) }
            transferName=nil; transferTask=nil; await NativeActivity.endTransfer(id:id,failed:failed)
        }
    }
    func cancelTransfer() { transferTask?.cancel() }
}
struct FilesHome: View {
    @StateObject private var state: FilesState
    @State private var search = ""
    @State private var importing = false
    init(api:PanelAPI,initialPath:String="/") { _state=StateObject(wrappedValue:FilesState(api,initialPath:initialPath)) }
    private var chosen:[PanelFile] {state.rows.filter { state.selection.contains($0.id) }}
    var body: some View {
        List {
            Section {
                Button {state.show(.path)} label:{Label(state.spec.path,systemImage:"folder").font(.subheadline.monospaced()).lineLimit(2)}
                if state.spec.path != "/" {Button {try? state.openPath(FilePaths.parent(state.spec.path))} label:{Label("上一级",systemImage:"arrow.up")}}
            }
            if let name=state.transferName {
                Section("传输中") {VStack(alignment:.leading) { Text(name); ProgressView(value:state.transferProgress) }; Button("取消传输",role:.cancel) {state.cancelTransfer()} }
            }
            Section {
                if state.loading && state.rows.isEmpty {ProgressView("正在读取目录…")}
                if !state.loading && state.rows.isEmpty {ContentUnavailableView("没有文件",systemImage:"folder",description:Text("当前目录为空，或没有符合条件的文件。"))}
                ForEach(state.rows) {f in
                    Button {state.open(f)} label:{
                        HStack(spacing:12) {
                            if state.editMode { Image(systemName:state.selection.contains(f.id) ? "checkmark.circle.fill":"circle").foregroundStyle(.tint) }
                            Image(systemName:f.symbol).foregroundStyle(f.directory ? Color.accentColor : .secondary).frame(width:24)
                            VStack(alignment:.leading,spacing:3) {Text(f.name).foregroundStyle(.primary).lineLimit(2); Text([f.directory ? "" : f.sizeLabel, f.modified].filter{ !$0.isEmpty }.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)}
                            Spacer(); if f.favorite > 0 { Image(systemName:"star.fill").font(.caption).foregroundStyle(.secondary) }; if f.directory {Image(systemName:"chevron.right").font(.caption).foregroundStyle(.tertiary)}
                        }
                    }.contextMenu { fileMenu(f) }
                }
                if state.rows.count < state.total {Button("载入更多（\(state.rows.count)/\(state.total)）") {Task {await state.load(next:true)}}.disabled(state.loading)}
            }
        }
        .navigationTitle("文件").searchable(text:$search,prompt:"搜索当前目录")
        .task(id:search) {try? await Task.sleep(for:.milliseconds(300)); if !Task.isCancelled {state.spec.query=search}}
        .task(id:state.spec) {await state.load()}.refreshable {await state.load()}
        .toolbar {
            ToolbarItem(placement:.topBarTrailing){Menu {
                Button("上传文件",systemImage:"square.and.arrow.up"){importing=true}
                Button("新建",systemImage:"plus"){state.show(.create)}
                Button("远程下载",systemImage:"arrow.down.to.line"){state.show(.remote)}
                Divider()
                Button("收藏",systemImage:"star"){state.show(.favorites)}
                Button("已分享",systemImage:"person.2"){state.show(.shares)}
                Button("回收站",systemImage:"trash"){state.show(.recycle)}
                Button("下载与传输",systemImage:"arrow.down.circle"){state.show(.downloads)}
                Divider()
                Picker("排序",selection:$state.spec.sort){Text("名称").tag("name");Text("大小").tag("size");Text("修改时间").tag("modTime")}
                Toggle("降序",isOn:$state.spec.descending); Toggle("显示隐藏文件",isOn:$state.spec.hidden);Toggle("搜索子目录",isOn:$state.spec.recursive)
            } label:{Image(systemName:"ellipsis.circle").accessibilityLabel("文件选项")}}
            ToolbarItem(placement:.topBarTrailing){Button(state.editMode ? "完成":"选择"){state.editMode.toggle(); state.selection=[]}}
            if state.editMode {ToolbarItem(placement:.bottomBar){Menu("操作 (\(chosen.count))"){multiMenu(chosen)}.disabled(chosen.isEmpty)}}
        }
        .sheet(item:$state.sheet) { kind in NavigationStack { FileActionScreen(store:state,kind:kind,files:state.target) } }
        .sheet(item:$state.preview) {file in
            NavigationStack {PanelQuickLook(item:file.url).navigationTitle(file.url.lastPathComponent).navigationBarTitleDisplayMode(.inline).toolbar {
                ToolbarItem(placement:.cancellationAction){Button("关闭"){state.preview=nil}};ToolbarItem(placement:.confirmationAction){ShareLink(item:file.url)}
            }}
        }
        .fileImporter(isPresented:$importing,allowedContentTypes:[.item],allowsMultipleSelection:true){r in
            switch r {case .success(let files):if !files.isEmpty {state.upload(files)};case .failure(let e):state.error=e.localizedDescription}
        }
        .alert("删除文件？",isPresented:Binding(get:{state.deletePrompt != nil},set:{if !$0 {state.deletePrompt=nil}})) {
            Button("删除",role:.destructive){Task {await state.remove()}};Button("取消",role:.cancel){}
        } message:{Text(state.deletePrompt ?? "")}
        .alert("文件操作失败",isPresented:Binding(get:{state.error != nil},set:{if !$0 {state.error=nil}})){Button("好"){state.error=nil}} message:{Text(state.error ?? "")}
    }
    @ViewBuilder private func multiMenu(_ files:[PanelFile])->some View {
        if files.count > 1 || files.first?.directory == true {Button("打包下载",systemImage:"arrow.down.doc"){state.show(.bundle,files)}}
        Button("复制到",systemImage:"document.on.document"){state.show(.copy,files)}
        Button("移动到",systemImage:"folder"){state.show(.move,files)}
        Button("压缩",systemImage:"archivebox"){state.show(.archive,files)}
        Button("修改权限",systemImage:"lock"){state.show(.permissions,files)}
        Button("删除",systemImage:"trash",role:.destructive){Task {await state.askDelete(files)}}
    }
    @ViewBuilder private func fileMenu(_ f:PanelFile)->some View {
        Button("信息",systemImage:"info.circle"){state.show(.details,[f])}
        Button(f.favorite > 0 ? "取消收藏":"收藏",systemImage:"star"){Task {await state.favorite(f)}}
        if !f.directory {
            Button("下载 / 预览",systemImage:"arrow.down"){state.startDownload(f)}
            if f.isText && f.size <= 2*1024*1024 {Button("编辑文本",systemImage:"pencil"){state.show(.edit,[f])}}
            if ["zip","tar","gz","bz2","xz","tgz","7z","rar"].contains(f.suffix) {Button("解压",systemImage:"archivebox"){state.show(.extract,[f])}}
        }
        Button("重命名",systemImage:"character.cursor.ibeam"){state.show(.rename,[f])}
        Button("分享链接",systemImage:"square.and.arrow.up"){state.show(.share,[f])}; multiMenu([f])
    }
}

