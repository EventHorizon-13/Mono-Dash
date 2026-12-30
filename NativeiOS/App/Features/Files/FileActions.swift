// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit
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
    @State private var sharingEdit=true
    @State private var protectedShare=false
    @State private var knownSecret=true
    @State private var removeUnknownPassword=false
    @State private var expiryDescription=""
    @State private var revokeShare=false
    @State private var collisionPolicy="stop"
    @State private var browse=false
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
    @State private var codeLanguage=CodeHighlightMode.automatic
    @State private var undoRequest=0
    @State private var redoRequest=0
    @AppStorage("mono.editor.fontSize") private var editorFontSize:Double=14
    @AppStorage("mono.editor.lineNumbers") private var editorLineNumbers=true
    private let formats=["zip","gz","bz2","tar.bz2","tar","tgz","tar.gz","xz","tar.xz","rar","7z"]
    private var first:PanelFile? {files.first}
    private var management:Bool {[.shares,.favorites,.recycle,.downloads].contains(kind)}
    private var mutates:Bool {![.path,.downloads,.favorites,.shares,.recycle,.details].contains(kind)}
    var body:some View {
        screenContent
            .navigationTitle(kind.title).navigationBarTitleDisplayMode(.inline)
            .toolbar{actionToolbar}
            .interactiveDismissDisabled(busy || (kind == .edit && content != original))
            .task{await initial()}
            .sheet(isPresented:$browse){NavigationStack{NativeDirectoryPicker(desk:store.desk,initial:destination){destination=$0;browse=false}}}
            .confirmationDialog("撤销此分享？链接将失效。",isPresented:$revokeShare,titleVisibility:.visible){Button("撤销",role:.destructive){Task{await revoke()}};Button("取消",role:.cancel){}}
            .alert("操作未完成",isPresented:Binding(get:{failure != nil},set:{if !$0{failure=nil}})){Button("好"){}}message:{Text(failure ?? "")}
            .confirmationDialog("放弃未保存的修改？",isPresented:$discard,titleVisibility:.visible){Button("放弃",role:.destructive){dismiss()};Button("继续编辑",role:.cancel){}}
            .confirmationDialog("确认\(kind.title)？",isPresented:$confirm,titleVisibility:.visible){Button("确认"){Task{await submit()}};Button("取消",role:.cancel){}}message:{Text(confirmationMessage)}
    }
    @ViewBuilder private var screenContent:some View {
        if management{FileCollections(store:store,kind:kind)}
        else if kind == .edit{editor}
        else{actionForm}
    }
    private var actionForm:some View {
        Form{
            if !files.isEmpty{selectedItems}
            inputs
            if let share,!sharingEdit{shareSection(share)}
            if kind == .details{metadataSection}
            if busy{ProgressView()}
        }
    }
    private var selectedItems:some View {
        Section("所选项目"){
            ForEach(Array(files.prefix(5))){f in Label(f.path,systemImage:f.symbol).font(.footnote).textSelection(.enabled)}
            if files.count>5{Text("共 \(files.count) 项")}
        }
    }
    private func shareSection(_ url:URL)->some View {
        Section("可访问此文件的链接"){
            Text(url.absoluteString).font(.footnote).textSelection(.enabled)
            if !expiryDescription.isEmpty{LabeledContent("有效期",value:expiryDescription)}
            if protectedShare{Label("需要提取密码",systemImage:"lock")}
            Button("复制链接及密码"){copyShare(url)}
            ShareLink(item:url){Label("发送分享链接",systemImage:"square.and.arrow.up")}
            Button("修改分享设置"){sharingEdit=true}
            Button("撤销分享",role:.destructive){revokeShare=true}
        }
    }
    private func copyShare(_ url:URL){
        var text=url.absoluteString
        if protectedShare && knownSecret && !secret.isEmpty{text += "\n提取密码："+secret}
        UIPasteboard.general.setItems([["public.utf8-plain-text":text]],options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(300)])
    }
    private var metadataSection:some View {
        Section{
            ForEach(metadata.keys.sorted(),id:\.self){key in LabeledContent(key,value:metadata[key] ?? "").textSelection(.enabled)}
            Button("计算占用空间"){Task{await calculateSize()}}
        }
    }
    @ToolbarContentBuilder private var actionToolbar:some ToolbarContent {
        ToolbarItem(placement:.cancellationAction){Button("关闭"){if kind == .edit && original != content{discard=true}else{dismiss()}}}
        if !management && kind != .details && (kind != .share || sharingEdit){
            ToolbarItem(placement:.confirmationAction){
                Button(actionTitle){if [.permissions,.edit,.move,.extract,.share,.remote].contains(kind) || kind == .copy && collisionPolicy=="overwrite"{confirm=true}else{Task{await submit()}}}
                    .disabled(busy || !ready || (kind == .edit && content == original))
            }
        }
    }
    private var actionTitle:String {
        switch kind {case .path:return "前往";case .edit:return "保存";case .share:return "保存分享";default:return "确定"}
    }
    private var confirmationMessage:String {
        if kind == .share {return "拥有此链接及提取密码（如果已设置）的人将可访问所选文件。"}
        if kind == .remote {return "将由服务器访问所填地址并保存内容。"}
        if [.copy,.move].contains(kind) && collisionPolicy=="overwrite" {return "服务器目标目录中的同名项目可能被替换。"}
        if kind == .permissions && recursive {return "将同时更改全部子项目的权限。"}
        if kind == .extract {return "目标目录若有同名文件，可能被覆盖。"}
        return "将修改服务器上的所选项目。"
    }
    @ViewBuilder private var editor:some View {
        if !ready {if busy {ProgressView("读取文件…")}else {ContentUnavailableView {Label("无法读取文件",systemImage:"doc.badge.ellipsis")} actions:{Button("重试"){Task{await initial()}}}}}
        else {VStack(alignment:.leading) {
            Text(first?.path ?? "").font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(2).padding(.horizontal)
            if codeLanguage.resolved(for:first?.name ?? "") != .plain && content.utf16.count>CodeSyntax.maximumUTF16{Text("长文件暂关闭语法着色和折叠，仍可编辑、查找与保存。").font(.caption).foregroundStyle(.secondary).padding(.horizontal)}
            FileTextEditor(text:$content,fileName:first?.name ?? "",readOnly:readOnly,findRequest:findRequest,language:codeLanguage,showLineNumbers:editorLineNumbers,fontSize:editorFontSize,undoRequest:undoRequest,redoRequest:redoRequest)
        }.toolbar {
            ToolbarItem(placement:.bottomBar){Button("查找",systemImage:"magnifyingglass"){findRequest+=1}}
            ToolbarItem(placement:.bottomBar){Toggle(isOn:$readOnly){Label("只读",systemImage:readOnly ? "lock.fill":"lock.open")}}
            ToolbarItem(placement:.bottomBar){Menu{
                Picker("语法高亮",selection:$codeLanguage){ForEach(CodeHighlightMode.allCases){m in Text(m.label).tag(m)}}
                Picker("字体大小",selection:$editorFontSize){ForEach([12.0,14.0,16.0,18.0,20.0,22.0],id:\.self){size in Text("\(Int(size)) pt").tag(size)}}
                Toggle("显示行号",isOn:$editorLineNumbers)
                Divider()
                Button("撤销",systemImage:"arrow.uturn.backward"){undoRequest+=1}.disabled(readOnly)
                Button("重做",systemImage:"arrow.uturn.forward"){redoRequest+=1}.disabled(readOnly)
            }label:{Image(systemName:"textformat.size").accessibilityLabel("编辑器选项")}}
        }
        }
    }
    @ViewBuilder private var inputs:some View {
        switch kind {
        case .create:createInputs
        case .bundle:Section{Text("将在服务器 /tmp 下创建唯一的临时 ZIP，下载后仅清理本次临时文件，不更改原文件。可在“下载与传输”再次打开本机副本。").font(.subheadline).foregroundStyle(.secondary)}
        case .rename:Section{field("新名称",$name)}
        case .copy,.move:destinationInputs
        case .archive,.extract:archiveInputs
        case .permissions:permissionInputs
        case .share:if sharingEdit{shareInputs}
        case .remote:remoteInputs
        case .path:Section{field("目录路径",$destination);Button("根目录"){destination="/"};Button("站点根目录"){Task{await websiteRoot()}}}
        default:EmptyView()
        }
    }
    private var createInputs:some View {
        Section{
            Picker("类型",selection:$createType){Text("文件").tag("file");Text("文件夹").tag("dir");Text("符号链接").tag("soft");Text("硬链接").tag("hard")}
            field("名称",$name)
            if ["soft","hard"].contains(createType){field("链接指向的绝对路径",$linkTarget)}
            field("八进制权限",$mode)
            permissionBits
        }.onChange(of:createType){_,v in mode=v == "dir" ? "755":"644"}
    }
    private var destinationInputs:some View {
        Section{
            field("目标目录（绝对路径）",$destination)
            browseButton
            Picker("同名冲突处理",selection:$collisionPolicy){
                Text("停止，不覆盖").tag("stop");Text("跳过同名项目").tag("skip")
                if files.count==1{Text("自动另取名称").tag("rename")}
                Text("覆盖（需确认）").tag("overwrite")
            }
        }
    }
    private var archiveInputs:some View {
        Section{
            Picker("格式",selection:$format){ForEach(formats,id:\.self){Text($0).tag($0)}}
            if kind == .archive{field("压缩包名称（不含后缀）",$name)}
            field("目标目录",$destination)
            browseButton
            SecureField("密码（选填）",text:$secret)
        }
    }
    private var browseButton:some View{Button("浏览服务器目录",systemImage:"folder"){browse=true}}
    private var permissionInputs:some View {
        Section{
            field("八进制权限，例如 644",$mode);permissionBits
            if users.isEmpty{field("所有者",$owner)}else{Picker("所有者",selection:$owner){ForEach(Array(Set(users+[owner])).sorted(),id:\.self){Text($0).tag($0)}}}
            if groups.isEmpty{field("用户组",$group)}else{Picker("用户组",selection:$group){ForEach(Array(Set(groups+[group])).sorted(),id:\.self){Text($0).tag($0)}}}
            Toggle("包括子目录和文件",isOn:$recursive)
        }
    }
    private var shareInputs:some View {
        Section{
            Picker("有效期",selection:$expires){Text("1 小时").tag(60);Text("6 小时").tag(360);Text("1 天").tag(1440);Text("3 天").tag(4320);Text("7 天").tag(10080);Text("永久").tag(0)}
            SecureField("提取密码（选填）",text:$secret)
            if protectedShare && !knownSecret {Toggle("移除旧密码",isOn:$removeUnknownPassword);Text("服务器未返回原密码，更新分享时请填写新密码或明确选择移除。").font(.caption).foregroundStyle(.secondary)}
        }
    }
    private var remoteInputs:some View {
        Section{
            field("HTTP 或 HTTPS 下载地址",$url).keyboardType(.URL).onChange(of:url){_,v in if name.isEmpty,let link=URL(string:v),!link.lastPathComponent.isEmpty{name=link.lastPathComponent}}
            field("保存到服务器目录",$destination)
            browseButton
            field("文件名",$name)
            NavigationLink("查看进行中的远程下载"){FileCollections(store:store,kind:.downloads).navigationTitle("下载与传输")}
        }
    }
    private var permissionBits:some View {
        ForEach(0..<3){groupIndex in
            HStack{
                Text(["所有者","用户组","其他用户"][groupIndex]).font(.subheadline)
                Spacer()
                ForEach(0..<3){flag in permissionToggle(groupIndex,flag)}
            }
        }
    }
    private func permissionToggle(_ groupIndex:Int,_ flag:Int)->some View {
        let mask=1 << (8-groupIndex*3-flag)
        let binding=Binding<Bool>(get:{((Int(mode,radix:8) ?? 0)&mask) != 0},set:{enabled in
            let old=Int(mode,radix:8) ?? 0
            let next=enabled ? old|mask : old & ~mask
            mode=String(format:"%03o",next)
        })
        return Toggle(["读","写","执行"][flag],isOn:binding).toggleStyle(.button)
            .accessibilityLabel(["所有者","用户组","其他用户"][groupIndex]+["读取","写入","执行"][flag])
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
            if kind == .share, let item=first, !item.share.isEmpty {let raw=try await store.desk.post("/share/detail",["path":item.path]);if let d=raw as? [String:Any]{try applyShare(d)}else if !(raw is NSNull){throw PanelAPIError.invalidResponse}}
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
                var selected=[String](),coverPaths=[String](),newName=""
                guard Set(files.map(\.name)).count == files.count else{throw FileDeskError.message("选中的多个源文件具有同名项目，请分批操作。")}
                for f in files {
                    let target=try FilePaths.join(dst,f.name)
                    if f.directory && (dst==f.path || dst.hasPrefix(f.path+"/")) {throw FileDeskError.message("不能将目录移动或复制到其自身内部。")}
                    if kind == .move && target==f.path {throw FileDeskError.message("不能移动到原目录。")}
                    if try await d.exists(target) {
                        switch collisionPolicy {
                        case "skip":continue
                        case "rename" where files.count==1:
                            let ext=(f.name as NSString).pathExtension,base=ext.isEmpty ? f.name:(f.name as NSString).deletingPathExtension
                            newName=base+"-"+String(UUID().uuidString.prefix(8))+(ext.isEmpty ? "":"."+ext)
                            try await d.verifyAvailable(FilePaths.join(dst,newName))
                        case "overwrite" where target != f.path:coverPaths.append(f.path)
                        default:throw FileDeskError.message("目标已经存在。可选择跳过、另取名称或确认覆盖。")
                        }
                    }
                    selected.append(f.path)
                }
                guard !selected.isEmpty else {throw FileDeskError.message("所有项目均发生同名冲突，未进行移动或复制。")}
                _=try await d.post("/move",["oldPaths":selected,"newPath":dst,"type":kind == .move ? "cut":"copy","name":newName,"cover":!coverPaths.isEmpty,"coverPaths":coverPaths])
            case .archive:
                let dst=try FilePaths.absolute(destination), filename = try FilePaths.leaf(name)+"."+format
                try await d.verifyAvailable(FilePaths.join(dst,filename));_=try await d.post("/compress",["files":paths,"dst":dst,"type":format,"name":filename,"replace":false,"secret":secret])
            case .extract:
                guard let f=first else{return};_=try await d.post("/decompress",["path":f.path,"dst":try FilePaths.absolute(destination),"type":format,"secret":secret])
            case .permissions:
                guard !owner.isEmpty && !group.isEmpty else {throw FileDeskError.message("请指定所有者和用户组。")}
                _=try await d.post("/batch/role",["paths":paths,"mode":try octal(),"user":owner,"group":group,"sub":recursive])
            case .share:
                guard let f=first,!f.directory else{return};if protectedShare && !knownSecret && secret.isEmpty && !removeUnknownPassword {throw FileDeskError.message("请填写新的提取密码或明确移除旧密码。")}
                guard let res=try await d.post("/share/create",["path":f.path,"expireMinutes":expires,"password":secret]) as? [String:Any] else{throw PanelAPIError.invalidResponse};try applyShare(res,submitted:secret);await store.load();return
            case .remote:
                guard let remote=URLComponents(string:url),["https","http"].contains(remote.scheme?.lowercased() ?? ""), remote.host != nil,remote.user == nil, remote.password == nil else{throw FileDeskError.message("请输入有效的 HTTP(S) 下载地址。")}
                let dst=try FilePaths.absolute(destination), filename=try FilePaths.leaf(name);try await d.verifyAvailable(FilePaths.join(dst,filename))
                _=try await d.post("/wget",["url":url,"path":dst,"name":filename,"ignoreCertificate":false]);url="";name="";await store.load();return
            case .edit:
                guard let f=first else{return};let current=try await d.content(f.path)
                guard current==original else {throw FileDeskError.message("服务器上的文件已被修改。为避免覆盖他人的内容，未写入；请先复制自己的修改，再重新打开文件。")}
                _=try await d.post("/save",["path":f.path,"content":content]);original=content
            default:return
            }
            dismiss();if mutates{await store.load()}
        }catch{failure=error.localizedDescription}
    }
    private func applyShare(_ d:[String:Any],submitted:String?=nil)throws {
        guard let code=d["code"] as? String,!code.isEmpty else{throw PanelAPIError.invalidResponse}
        share=try store.desk.shareURL(code)
        secret=(d["password"] as? String) ?? submitted ?? ""
        protectedShare=d["hasPassword"] as? Bool ?? !secret.isEmpty
        knownSecret = !protectedShare || !secret.isEmpty
        if d["permanent"] as? Bool == true {expires=0;expiryDescription="永久"}
        else if let epoch=d["expiresAt"] as? NSNumber {let date=Date(timeIntervalSince1970:epoch.doubleValue);expiryDescription=date.formatted();let minutes=Int(max(0,min(10080,date.timeIntervalSinceNow/60)));expires=[60,360,1440,4320,10080].min(by:{abs($0-minutes)<abs($1-minutes)}) ?? 1440}
        else {expiryDescription=""}
        sharingEdit=false;removeUnknownPassword=false
    }
    private func revoke()async {
        guard let first else{return};busy=true;defer{busy=false}
        do {_=try await store.desk.post("/share/del",["path":first.path]);share=nil;secret="";sharingEdit=true;protectedShare=false;expiryDescription="";await store.load()}
        catch{failure=error.localizedDescription}
    }
    private func octal() throws -> Int {
        guard mode.range(of:"^[0-7]{3,4}$",options:.regularExpression) != nil,let n=Int(mode,radix:8) else{throw FileDeskError.message("权限必须是 3 或 4 位八进制数字。")};return n
    }
}
