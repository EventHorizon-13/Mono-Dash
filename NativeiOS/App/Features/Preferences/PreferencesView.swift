// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct PreferencesView:View {
    @ObservedObject var store:ServerStore
    @StateObject private var purchase=NativePurchase.shared
    @AppStorage("mono.appearance") private var appearance="system"
    @AppStorage("mono.icon") private var icon="default"
    @AppStorage("mono.cardStyle") private var style="simple"
    @AppStorage("mono.language") private var language=""
    @AppStorage("mono.refresh.enabled") private var refresh=true
    @AppStorage("mono.refresh.seconds") private var interval=5
    @AppStorage("mono.timeout") private var timeout=60
    @AppStorage("mono.live.enabled") private var live=true
    @AppStorage("mono.widget.headers") private var widgetHeaders=false
    init(store:ServerStore) { self.store=store }
    var body:some View {
        List {
            Section {
                NavigationLink { MonoPremiumView() } label: { HStack { PanelDestination(title:"Mono Dash Unlimited",symbol:"sparkles"); Spacer(); Text(purchase.isUnlimited ? "已解锁":"免费版").font(.subheadline).foregroundStyle(.secondary) } }
                NavigationLink { MonoLockSettings() } label: { PanelDestination(title:"应用锁",symbol:"lock.shield") }
                NavigationLink { MonoSyncView(store:store) } label: { PanelDestination(title:"同步与迁移",symbol:"arrow.triangle.2.circlepath") }
            }
            Section("外观") {
                Picker("显示模式",selection:$appearance) {
                    Text("跟随系统").tag("system").accessibilityIdentifier("prefs.appearance.system")
                    Text("浅色").tag("light").accessibilityIdentifier("prefs.appearance.light")
                    Text("深色").tag("dark").accessibilityIdentifier("prefs.appearance.dark")
                }
                // Announce the actual choice on the collapsed native Picker.
                .accessibilityValue(Text(LocalizedStringKey(appearance == "light" ? "浅色" : appearance == "dark" ? "深色" : "跟随系统")))
                .accessibilityIdentifier("prefs.appearance.mode")
                Picker("图标",selection:$icon) {Text("默认").tag("default");Text("深色").tag("dark");Text("随外观变化").tag("adaptive")}
                Picker("服务器卡片",selection:$style) {Text("简洁").tag("simple");Text("终端风格").tag("terminal")}
                Picker("语言",selection:$language) {Text("跟随系统").tag("");Text("简体中文").tag("zh-Hans");Text(verbatim:"English").tag("en")}
            }
            Section("网络与状态") {
                Toggle("自动刷新服务器",isOn:$refresh)
                if refresh { Stepper("每 \(interval) 秒刷新",value:$interval,in:1...300) }
                Stepper("请求超时：\(timeout) 秒",value:$timeout,in:5...300)
                NavigationLink { HeadersEditor() } label: { PanelDestination(title:"自定义请求头",symbol:"network") }
                Toggle("实时活动",isOn:$live).onChange(of:live){ _,v in if !v { Task {await NativeActivity.clear()} }}
            }
            Section {
                Toggle("允许小组件使用自定义请求头",isOn:$widgetHeaders)
                    .disabled(!NativeWidgetBridge.available)
                if !NativeWidgetBridge.available { Text("此安装未获得 Apple App Group，小组件无法读取服务器资料。").font(.footnote).foregroundStyle(.secondary) }
            } header:{Text("小组件")} footer:{Text("仅在你允许时，小组件才会通过分隔的共享钥匙串读取自定义请求头。这些请求头可能包含身份凭据。")}
            Section("支持") {
                NavigationLink { CacheTools() } label: { PanelDestination(title:"缓存管理",symbol:"internaldrive") }
                NavigationLink { MonoAbout() } label: { PanelDestination(title:"关于与许可证",symbol:"info.circle") }
                Link(destination:URL(string:"https://github.com/EventHorizon-13/Mono-Dash/issues")!){ PanelDestination(title:"反馈问题",symbol:"bubble.left.and.bubble.right") }
            }
        }.navigationTitle("设置")
    }
}
private struct MonoPremiumView:View {
    @ObservedObject var purchase=NativePurchase.shared
    var body:some View {
        Form {
            Section {
                Label("Mono Dash Unlimited",systemImage:"square.stack.3d.up").font(.title2.bold())
                Text(purchase.isUnlimited ? "已解锁多服务器管理。":"免费版可管理一台服务器。解锁后可以添加更多。")
            }
            Section("App Store") {
                ForEach(purchase.offers){p in Button{Task{await purchase.buyOffering(p)}} label:{HStack{Text(p.name);Spacer();Text(p.price)}}}
                ForEach(purchase.products,id:\.id){p in Button { Task { await purchase.buy(p) } } label: {HStack{Text(p.displayName);Spacer();Text(p.displayPrice)}} }
                Button("恢复购买"){Task{await purchase.restore()}}
                if purchase.loading {ProgressView()}
                if let status=purchase.status {Text(status).foregroundStyle(.secondary)}
            }.disabled(purchase.loading)
            if NativeRevenueBridge.shared.betaURL != nil { NavigationLink("申请 TestFlight 内测"){NativeBetaForm()} }
            Section { Text("购买由 App Store 验证。单独签名的分支与原应用不是同一商品，不能迁移另一个包名的购买。").font(.footnote).foregroundStyle(.secondary) }
        }.navigationTitle("Unlimited").task{await purchase.loadProducts()}
    }
}
private struct HeadersEditor:View {
    @State var content=""; @State var status:String?
    var body:some View {
        Form {
            Section { TextEditor(text:$content).autocorrectionDisabled().textInputAutocapitalization(.never).font(.system(.body,design:.monospaced)).frame(minHeight:132) } header:{Text("自定义请求头")} footer:{Text("每行一个“名称: 值”。仅保存在此设备的钥匙串，会发给你添加的面板；不会导出。小组件默认无法读取，除非你在设置中明确允许。")}
            Button("保存"){do{try NativeRequestPrefs.putHeaders(content);status="已保存。"}catch{status=error.localizedDescription}}
            if let status {Text(status).foregroundStyle(.secondary)}
        }.navigationTitle("请求头").task{do{content=try NativeRequestPrefs.headers().sorted{$0.key<$1.key}.map{"\($0.key): \($0.value)"}.joined(separator:"\n")}catch{status=error.localizedDescription}}
    }
}
private enum NativeLocalCache {
    private static var folder:URL?{FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask).first}
    static func size()throws->Int64 {
        let fm=FileManager.default
        guard let folder, let files=fm.enumerator(at:folder,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey],options:[]) else{return 0}
        var total:Int64=0
        for case let file as URL in files {
            let values=try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
            if values.isSymbolicLink == true {files.skipDescendants();continue}
            if values.isRegularFile == true {total+=Int64(values.fileSize ?? 0)}
        }
        return total
    }
    static func clear()throws {
        guard let folder else{return}
        let fm=FileManager.default
        for item in try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.isSymbolicLinkKey]) {
            do {try fm.removeItem(at:item)}
            catch let err as NSError where err.domain==NSCocoaErrorDomain && err.code==NSFileNoSuchFileError {continue}
        }
    }
}
private struct CacheTools:View {
    @State var confirm=false;@State var text="";@State var busy=false;@State var error:String?
    private let cache=URLCache.shared
    var body:some View {
        Form {
            Section {
                LabeledContent("网络响应缓存",value:ByteCountFormatter.string(fromByteCount:Int64(cache.currentDiskUsage+cache.currentMemoryUsage),countStyle:.file))
                LabeledContent("应用缓存目录",value:text)
            } footer:{Text("保留下载管理器的文件、服务器资料、API 密钥和备忘录。正在进行的传输使用的临时目录不在清理范围内。")}
            Button("清理缓存",role:.destructive){confirm=true}.disabled(busy)
            if busy {ProgressView()}
            if let error {Text(error).foregroundStyle(.secondary)}
        }.navigationTitle("缓存管理").task{await measure()}
        .confirmationDialog("清理此应用的缓存？",isPresented:$confirm){Button("清理缓存",role:.destructive){Task {await clear()}}} message:{Text("不会删除服务器、API 密钥、备忘或已导出的文件。")}
    }
    private func measure()async {
        do {let size=try await Task.detached {try NativeLocalCache.size()}.value
            text=ByteCountFormatter.string(fromByteCount:size,countStyle:.file)
        }catch{self.error=error.localizedDescription;text="—"}
    }
    private func clear()async {
        guard !busy else{return};busy=true;error=nil
        defer{busy=false}
        cache.removeAllCachedResponses()
        do {try await Task.detached {try NativeLocalCache.clear()}.value}
        catch{self.error=error.localizedDescription}
        await measure()
    }
}
private struct MonoAbout:View {
    @State private var copied=false
    var body:some View {
        let info=Bundle.main.infoDictionary ?? [:]
        Form {
            Section {LabeledContent("版本",value:(info["CFBundleShortVersionString"] as? String ?? "—") + " (" + (info["CFBundleVersion"] as? String ?? "—") + ")");Text("原生 iOS 客户端，基于 Mono Dash 的协议、组件与设计。")}
            Section("项目与帮助") {
                Link("本分支源码",destination:URL(string:"https://github.com/EventHorizon-13/Mono-Dash/tree/ios26-native")!)
                Button(copied ? "已复制仓库链接":"复制仓库链接",systemImage:"doc.on.doc"){
                    UIPasteboard.general.string="https://github.com/EventHorizon-13/Mono-Dash";copied=true
                }
                Link("Mono Dash 原项目",destination:URL(string:"https://github.com/nowubh/Mono-Dash")!)
                Link("社区支持",destination:URL(string:"https://t.me/mono_dash")!)
                Link("原项目隐私政策",destination:URL(string:"https://github.com/nowubh/Mono-Dash/blob/main/PRIVACY.zh-CN.md")!)
                Link("原项目使用条款",destination:URL(string:"https://github.com/nowubh/Mono-Dash/blob/main/TERMS.zh-CN.md")!)
            }
            Section("开源许可证") {
                NativeLicenseLink(name: "Mono Dash · GPL-3.0", resource: "MonoDash-GPL")
                NativeLicenseLink(name: "SwiftTerm · MIT", resource: "SwiftTerm-LICENSE")
                NativeLicenseLink(name: "RevenueCat · MIT", resource: "RevenueCat-MIT")
                NativeLicenseLink(name: "swift-png · h · swift-argument-parser", resource: "SwiftPackages-Notices")
            }
        }.navigationTitle("关于")
    }
}
private struct NativeLicenseLink: View {
    let name: String
    let resource: String

    var body: some View {
        NavigationLink(name) {
            ScrollView {
                if let url = Bundle.main.url(forResource: resource, withExtension: "txt"),
                   let text = try? String(contentsOf: url, encoding: .utf8) {
                    Text(verbatim: text)
                        .font(.footnote)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                } else {
                    ContentUnavailableView("未找到许可文本", systemImage: "doc.text")
                }
            }
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
private struct PortableProfiles:FileDocument {
    static var readableContentTypes:[UTType]{[.json]}
    var data:Data
    init(data:Data){self.data=data}
    init(configuration:ReadConfiguration)throws {guard let d=configuration.file.regularFileContents else{throw CocoaError(.fileReadCorruptFile)};data=d}
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper {FileWrapper(regularFileWithContents:data)}
}
private struct MonoSyncView:View {
    @ObservedObject var store:ServerStore; @ObservedObject var sync=NativeSync.shared
    @AppStorage("mono.cloud.enabled") var cloud=false; @AppStorage("mono.dav.enabled") var dav=false
    @AppStorage("mono.cloud.keys") var cloudKeys=false
    @AppStorage("mono.sync.last") var last=0.0
    @State var importing=false; @State var exporting=false; @State var doc:PortableProfiles?
    @State var review:NativeSnapshot?; @State var reviewVisible=false; @State var importKeys=false; @State var report:String?
    var body:some View {
        Form {
            Section {
                Toggle("iCloud 同步",isOn:$cloud).onChange(of:cloud){_,v in if v { run() }}
                if cloud {
                    Toggle("包含服务器 API 密钥",isOn:$cloudKeys).onChange(of:cloudKeys){_,_ in run()}
                }
            } footer:{Text("在同一 Apple 账户下同步服务器地址和名称。默认不上传 API 密钥；选择包含密钥后，它们将存储在账户的 iCloud 键值数据中。侧载签名必须具备 iCloud 能力。")}
            Section {
                NavigationLink { DAVSettings(store:store) } label:{LabeledContent("WebDAV",value:dav ? "已开启":"未开启")}
                if cloud || dav {
                    Button{run()} label:{HStack{Text("立即同步");Spacer();if sync.busy {ProgressView()}}}.disabled(sync.busy)
                    if last>0 {LabeledContent("最近一次合并",value:Date(timeIntervalSince1970:last).formatted())}
                    if let note=sync.status {Text(note).font(.footnote).foregroundStyle(.secondary)}
                }
            } footer:{Text("启动应用、修改服务器、回到前台或网络恢复时自动同步，并在前台每分钟重试。")}
            Section("迁移") {
                Button("从文件导入",systemImage:"square.and.arrow.down"){importing=true}
                Button("导出服务器资料",systemImage:"square.and.arrow.up"){do{doc=PortableProfiles(data:try sync.export(store));exporting=true}catch{report=error.localizedDescription}}
                Text("支持原版 WebDAV 的 data.json 和本地 servers.json。导出不含密钥、请求头、密码或购买记录。").font(.footnote).foregroundStyle(.secondary)
            }
            if let report {Text(report)}
        }.navigationTitle("同步与迁移")
        .fileExporter(isPresented:$exporting,document:doc,contentType:.json,defaultFilename:"MonoDash-Servers"){result in if case .failure(let error)=result {report=error.localizedDescription}}
        .fileImporter(isPresented:$importing,allowedContentTypes:[.json]){result in
            do {
                let u=try result.get();let scope=u.startAccessingSecurityScopedResource();defer{if scope{u.stopAccessingSecurityScopedResource()}}
                if let size=try u.resourceValues(forKeys:[.fileSizeKey]).fileSize,size>1_000_000 {throw NativePreferenceError.reason("文件超过 1 MB。")}
                review=try NativeSnapshot.readPortable(Data(contentsOf:u,options:.mappedIfSafe));importKeys=false;reviewVisible=true
            }catch{report=error.localizedDescription}
        }
        .sheet(isPresented:$reviewVisible,onDismiss:{review=nil}){
            NavigationStack {
                if let s=review {
                    Form {
                        Section("待导入的服务器") { ForEach(s.servers,id:\.syncId){r in VStack(alignment:.leading){Text(r.name ?? r.host);Text(r.url?.absoluteString ?? r.host).font(.caption).foregroundStyle(.secondary)}} }
                        if s.servers.contains(where:{$0.apiKey != nil}) {Toggle("一同导入文件中的 API 密钥",isOn:$importKeys)}
                    }.navigationTitle("核对资料").toolbar {
                        ToolbarItem(placement:.cancellationAction){Button("取消"){reviewVisible=false}}
                        ToolbarItem(placement:.confirmationAction){Button("导入"){do{try sync.importFile(s,into:store,includeKeys:importKeys);report="已合并资料。没有密钥的服务器可在编辑时补入。"}catch{report=error.localizedDescription};reviewVisible=false}}
                    }
                }
            }
        }
    }
    private func run(){Task{await sync.sync(store)}}
}
private struct DAVSettings:View {
    @ObservedObject var store:ServerStore
    @State var address="";@State var path="/mono-dash/data.json";@State var user="";@State var pass="";@State var enabled=false;@State var keys=false;@State var report:String?
    @ObservedObject var sync=NativeSync.shared
    var body:some View {
        Form{
            Section("位置") {
                TextField("HTTPS 根地址",text:$address).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                TextField("文件路径",text:$path).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Section("身份验证") { TextField("用户名",text:$user).textInputAutocapitalization(.never).autocorrectionDisabled();SecureField("WebDAV 密码",text:$pass) }
            Section {Toggle("自动同步",isOn:$enabled);Toggle("包含服务器 API 密钥",isOn:$keys)} footer:{Text(keys ? "API 密钥将在你的 WebDAV 存储中以明文保存。只对你独占的受信任存储启用。" : "默认仅同步服务器资料；WebDAV 密码始终只存在本机钥匙串。")}
            Button("保存配置"){save()}.disabled(sync.busy)
            if let note=report ?? sync.status {Text(note).font(.footnote).foregroundStyle(.secondary)}
        }.navigationTitle("WebDAV").onAppear{
            let d=UserDefaults.standard;address=d.string(forKey:"mono.dav.url") ?? "";path=d.string(forKey:"mono.dav.path") ?? "/mono-dash/data.json";user=d.string(forKey:"mono.dav.user") ?? "";enabled=d.bool(forKey:"mono.dav.enabled");keys=d.bool(forKey:"mono.dav.keys")
            do{pass=try PrivateItems.read("dav.password").map{String(decoding:$0,as:UTF8.self)} ?? ""}catch{report=error.localizedDescription}
        }
    }
    private func save(){
        do{
            if enabled || !address.isEmpty {_ = try NativeDAV(base:address,path:path,username:user,password:pass)}
            try PrivateItems.put(pass.isEmpty ? nil:Data(pass.utf8),key:"dav.password")
            let d=UserDefaults.standard;for(k,v) in ["mono.dav.url":address,"mono.dav.path":path,"mono.dav.user":user]{d.set(v,forKey:k)}
            d.set(enabled,forKey:"mono.dav.enabled");d.set(keys,forKey:"mono.dav.keys");report="已保存。"
            if enabled {Task{await sync.sync(store);report=sync.status}}
        }catch{report=error.localizedDescription}
    }
}
