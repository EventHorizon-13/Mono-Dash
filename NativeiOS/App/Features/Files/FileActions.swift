// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
struct FileActionScreen: View {
    @ObservedObject var store: FilesState
    let kind: FileSheetKind, files: [PanelFile]
    @Environment(\.dismiss) private var dismiss
    @State private var name=""
    @State private var destination=""
    @State private var format="zip"
    @State private var secret=""
    @State private var mode="644"
    @State private var owner=""
    @State private var group=""
    @State private var linkTarget=""
    @State private var url=""
    @State private var createType="file"
    @State private var recursive=false
    @State private var expires=1440
    @State private var users=[String]()
    @State private var groups=[String]()
    @State private var share:URL?
    @State private var original=""
    @State private var content=""
    @State private var metadata=[String:String]()
    @State private var busy=false
    @State private var ready=false
    @State private var discard=false
    @State private var confirm=false
    @State private var failure:String?
    @State private var findRequest=0
    @State private var readOnly=false
    private let formats=["zip","gz","bz2","tar.bz2","tar","tgz","tar.gz","xz","tar.xz","rar","7z"]
    private var first:PanelFile? {files.first}
    private var management:Bool {[.shares,.favorites,.recycle,.downloads].contains(kind)}
    private var mutates:Bool {![.path,.downloads,.favorites,.shares,.recycle,.details].contains(kind)}
    var body:some View {
        Group {
            if management {FileCollections(store:store,kind:kind)}
            else if kind == .edit {editor}
            else {Form {
                if !files.isEmpty {Section("所选项目"){ForEach(files.prefix(5)) {f in Label(f.path,systemImage:f.symbol).font(.footnote).textSelection(.enabled)};if files.count>5 { Text("共 \(files.count) 项") }}}
                inputs
                if let share {Section("可访问此文件的链接") {ShareLink(item:share){Label("发送分享链接",systemImage:"square.and.arrow.up")};Text(share.absoluteString).font(.footnote).textSelection(.enabled)}}
                if kind == .details {Section {ForEach(metadata.keys.sorted(),id:\.self){ key in LabeledContent(key,value:metadata[key] ?? "").textSelection(.enabled)};Button("计算占用空间"){Task {await calculateSize()}}}}
                if busy {ProgressView()}
            }}
        }
        .navigationTitle(kind.title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement:.cancellationAction){Button("关闭"){ if kind == .edit && original != content {discard=true} else {dismiss()} }}
            if !management && kind != .details {ToolbarItem(placement:.confirmationAction){
                Button(kind == .path ? "前往" : kind == .edit ? "保存":"确定"){
                    if [.permissions,.edit,.move,.extract,.share].contains(kind){confirm=true}else{Task{await submit()}}
                }.disabled(busy || !ready || (kind == .edit && content == original))
            }}
        }
        .interactiveDismissDisabled(busy || (kind == .edit && content != original))
        .task {await initial()}
        .alert("操作未完成",isPresented:Binding(get:{failure != nil},set:{if !$0 {failure=nil}})){Button("好"){}} message:{Text(failure ?? "")}
        .confirmationDialog("放弃未保存的修改？",isPresented:$discard,titleVisibility:.visible){Button("放弃",role:.destructive){dismiss()};Button("继续编辑",role:.cancel){}}
        .confirmationDialog("确认\(kind.title)？",isPresented:$confirm,titleVisibility:.visible){Button("确认"){Task{await submit()}};Button("取消",role:.cancel){}} message:{
            Text(kind == .share ? "拥有此链接的人将可访问所选文件。" : kind == .permissions && recursive ? "将同时更改全部子项目的权限。" : kind == .extract ? "目标目录若有同名文件，可能被覆盖。":"将修改服务器上的所选项目。")
        }
    }
    @ViewBuilder private var editor:some View {
        if !ready {if busy {ProgressView("读取文件…")}else {ContentUnavailableView {Label("无法读取文件",systemImage:"doc.badge.ellipsis")} actions:{Button("重试"){Task{await initial()}}}}}
        else {VStack(alignment:.leading) {
            Text(first?.path ?? "").font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(2).padding(.horizontal)
            FileTextEditor(text:$content,fileName:first?.name ?? "",readOnly:readOnly,findRequest:findRequest)
        }.toolbar {ToolbarItem(placement:.bottomBar) {Button("查找",systemImage:"magnifyingglass"){findRequest+=1}};ToolbarItem(placement:.bottomBar){Toggle("只读",isOn:$readOnly)}}
        }
    }
    @ViewBuilder private var inputs:some View {
        switch kind {
        case .create:Section {
            Picker("类型",selection:$createType){Text("文件").tag("file");Text("文件夹").tag("dir");Text("符号链接").tag("soft");Text("硬链接").tag("hard")}
            field("名称",$name);if ["soft","hard"].contains(createType){field("链接指向的绝对路径",$linkTarget)}
            field("八进制权限",$mode)
        }.onChange(of:createType) {_,v in mode = v == "dir" ? "755":"644"}
        case .bundle:Section { Text("将在服务器 /tmp 下创建唯一的临时 ZIP，下载后仅清理本次临时文件，不更改原文件。可在“下载与传输”再次打开本机副本。").font(.subheadline).foregroundStyle(.secondary) }
        case .rename:Section {field("新名称",$name)}
        case .copy,.move:Section {field("目标目录（绝对路径）",$destination);Text("目标已存在时不覆盖。").font(.footnote).foregroundStyle(.secondary)}
        case .archive,.extract:Section {Picker("格式",selection:$format){ForEach(formats,id:\.self){Text($0).tag($0)}};if kind == .archive {field("压缩包名称（不含后缀）",$name)};field("目标目录",$destination);SecureField("密码（选填）",text:$secret)}
        case .permissions:Section {
            field("八进制权限，例如 644",$mode)
            if users.isEmpty {field("所有者",$owner)}else {Picker("所有者",selection:$owner){ForEach(Array(Set(users + [owner])).sorted(),id:\.self){Text($0).tag($0)}}}
            if groups.isEmpty {field("用户组",$group)}else {Picker("用户组",selection:$group){ForEach(Array(Set(groups + [group])).sorted(),id:\.self){Text($0).tag($0)}}}
            Toggle("包括子目录和文件",isOn:$recursive)
        }
        case .share: Section {Picker("有效期",selection:$expires){Text("1 小时").tag(60);Text("1 天").tag(1440);Text("7 天").tag(10080);Text("永久").tag(0)};SecureField("提取密码（选填）",text:$secret)}
        case .remote:Section {field("HTTP 或 HTTPS 下载地址",$url).keyboardType(.URL);field("保存到服务器目录",$destination);field("文件名",$name)}
        case .path:Section {field("目录路径",$destination);Button("根目录"){destination="/"};Button("站点根目录"){Task{await websiteRoot()}}}
        default:EmptyView()
        }
    }
    private func field(_ title:String,_ value:Binding<String>)->some View {TextField(title,text:value).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityLabel(title)}
    private func initial() async {
        guard !ready else{return};busy=true;defer{busy=false}
        name = first?.name ?? ""; destination=store.spec.path
        if let f=first {
            owner=f.user;group=f.group;mode=(f.mode.range(of:"^[0-7]{3,4}$",options:.regularExpression) != nil) ? f.mode : (f.directory ? "755":"644")
            if kind == .extract {format=formats.sorted{$0.count>$1.count}.first{f.name.lowercased().hasSuffix("."+$0)} ?? "zip"}
        }
        do {
            if kind == .edit, let f=first {original=try await store.desk.content(f.path);content=original}
            if kind == .details, let f=first {
                let details=try await store.desk.post("/content",["path":f.path,"expand":false,"isDetail":true,"page":1,"pageSize":1]) as? [String:Any] ?? [:]
                metadata=["所有者":details["user"] as? String ?? f.user,"用户组":details["group"] as? String ?? f.group,"权限":details["mode"] as? String ?? f.mode,"大小":f.sizeLabel,"修改时间":f.modified,"类型":f.directory ? "目录":f.mime]
                if f.symlink {metadata["链接到"]=f.linkPath}
            }
            if kind == .permissions, let d=try? await store.desk.post("/user/group") as? [String:Any] {users=(d["users"] as? [[String:Any]] ?? []).compactMap{$0["username"] as? String};groups=d["groups"] as? [String] ?? []}
            if kind == .share, let item=first, !item.share.isEmpty {share=try store.desk.shareURL(item.share)}
            ready=true
        }catch{failure=error.localizedDescription}
    }
    private func calculateSize() async {guard let f=first else{return};do{let d=try await store.desk.post("/size",["path":f.path]) as? [String:Any];guard let n=d?["size"] as? NSNumber else{throw PanelAPIError.invalidResponse};metadata["占用空间"]=ByteCountFormatter.string(fromByteCount:n.int64Value,countStyle:.file)}catch{failure=error.localizedDescription}}
    private func websiteRoot() async {do {
        var value:Any
        do { value=try await store.desk.api.request("GET","/api/v2/settings/website/dir") }
        catch let e as PanelAPIError where [404,405].contains(e.status ?? 0){value=try await store.desk.api.request("GET","/api/v2/files/path/websiteDir")}
        guard let dir=value as? String else {throw PanelAPIError.invalidResponse};destination=try FilePaths.absolute(dir)
    }catch{failure=error.localizedDescription}}
    private func submit() async {
        guard !busy else{return};busy=true;defer{busy=false};let d=store.desk, paths=files.map(\.path)
        do {
            switch kind{
            case .bundle:dismiss();store.startBundle(files);return
            case .path:try store.openPath(destination)
            case .create:
                let full=try FilePaths.join(store.spec.path,name);try await d.verifyAvailable(full)
                var body:[String:Any]=["path":full,"isDir":createType=="dir","mode":try octal(),"content":"","isLink":["hard","soft"].contains(createType),"isSymlink":createType != "hard","sub":false]
                if ["hard","soft"].contains(createType){body["linkPath"]=try FilePaths.absolute(linkTarget)}
                _=try await d.post("",body)
            case .rename:
                guard let f=first else {return};let dest=try FilePaths.join(FilePaths.parent(f.path),name);try await d.verifyAvailable(dest)
                _=try await d.post("/rename",["oldName":f.path,"newName":dest])
            case .move,.copy:
                let dst=try FilePaths.absolute(destination)
                for f in files {if f.directory && (dst==f.path || dst.hasPrefix(f.path+"/")) {throw FileDeskError.message("不能将目录移动或复制到其自身内部。")}
                    try await d.verifyAvailable(FilePaths.join(dst,f.name))}
                _=try await d.post("/move",["oldPaths":paths,"newPath":dst,"type":kind == .move ? "cut":"copy","name":"","cover":false,"coverPaths":[] as [String]])
            case .archive:
                let dst=try FilePaths.absolute(destination), filename = try FilePaths.leaf(name)+"."+format
                try await d.verifyAvailable(FilePaths.join(dst,filename));_=try await d.post("/compress",["files":paths,"dst":dst,"type":format,"name":filename,"replace":false,"secret":secret])
            case .extract:
                guard let f=first else{return};_=try await d.post("/decompress",["path":f.path,"dst":try FilePaths.absolute(destination),"type":format,"secret":secret])
            case .permissions:
                guard !owner.isEmpty && !group.isEmpty else {throw FileDeskError.message("请指定所有者和用户组。")}
                _=try await d.post("/batch/role",["paths":paths,"mode":try octal(),"user":owner,"group":group,"sub":recursive])
            case .share:
                guard let f=first else{return};let res=try await d.post("/share/create",["path":f.path,"expireMinutes":expires,"password":secret]) as? [String:Any]
                guard let code=res?["code"] as? String else{throw PanelAPIError.invalidResponse};share=try d.shareURL(code);await store.load();return
            case .remote:
                guard let remote=URLComponents(string:url),["https","http"].contains(remote.scheme?.lowercased() ?? ""), remote.host != nil,remote.user == nil, remote.password == nil else{throw FileDeskError.message("请输入有效的 HTTP(S) 下载地址。")}
                let dst=try FilePaths.absolute(destination), filename=try FilePaths.leaf(name);try await d.verifyAvailable(FilePaths.join(dst,filename))
                _=try await d.post("/wget",["url":url,"path":dst,"name":filename,"ignoreCertificate":false])
            case .edit:
                guard let f=first else{return};let current=try await d.content(f.path)
                guard current==original else {throw FileDeskError.message("服务器上的文件已被修改。为避免覆盖他人的内容，未写入；请先复制自己的修改，再重新打开文件。")}
                _=try await d.post("/save",["path":f.path,"content":content]);original=content
            default:return
            }
            dismiss();if mutates{await store.load()}
        }catch{failure=error.localizedDescription}
    }
    private func octal() throws -> Int {
        guard mode.range(of:"^[0-7]{3,4}$",options:.regularExpression) != nil,let n=Int(mode,radix:8) else{throw FileDeskError.message("权限必须是 3 或 4 位八进制数字。")};return n
    }
}

