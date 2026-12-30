// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

@main struct MonoDashNativeApp: App {
    @StateObject private var store = ServerStore()
    var body: some Scene {
        WindowGroup {
            MonoPrivacyGate {
                NativeSyncRuntime(store:store) {
                    MonoHome(store:store)
                }
            }
        }
    }
}
private struct MonoDesk: Identifiable {
    let server:PanelServer; let api:PanelAPI; let shortcut:ProfileShortcut?
    var id:UUID { server.id }
}
private enum HomeTab:Hashable {case servers,settings}
struct MonoHome: View {
    @ObservedObject var store:ServerStore
    @State private var homeTab:HomeTab = .servers
    @State private var selected:MonoDesk?
    @State private var message:String?
    var body: some View {
        Group {
            if let current = selected, store.servers.contains(where:{$0.id == current.id}) {
                PanelWorkspace(api:current.api, shortcut:current.shortcut, exit:{ selected = nil })
                    .id(current.id)
            } else {
                TabView(selection:$homeTab) {
                    Tab("服务器",systemImage:"server.rack",value:.servers) {
                        NavigationStack { ProfileLibrary(store:store,active:homeTab == .servers,open:open) }
                    }
                    Tab("设置",systemImage:"gearshape",value:.settings) {
                        NavigationStack { PreferencesView(store:store) }
                    }
                }
            }
        }
        .task { await NativePurchase.shared.start() }
        .onReceive(NotificationCenter.default.publisher(for:.panelCredentialsChanged)){ event in
            if let id = event.object as? UUID, selected?.id == id { selected = nil }
        }
        .onOpenURL { url in
            guard url.scheme?.lowercased() == "monodash", url.host == "server",
                  let id = UUID(uuidString:url.lastPathComponent), let entry = store.servers.first(where:{$0.id == id}) else { return }
            open(entry)
        }
        .alert("无法打开面板",isPresented:Binding(get:{message != nil},set:{if !$0 {message = nil}})) { Button("好",role:.cancel){} } message:{Text(message ?? "")}
    }
    private func open(_ entry:PanelServer, _ shortcut:ProfileShortcut? = nil) {
        do { selected = MonoDesk(server:entry,api:PanelAPI(server:entry,key:try store.key(for:entry.id)), shortcut:shortcut) }
        catch { message = error.localizedDescription }
    }
}
private struct ProfileCard:View {
    let server:PanelServer
    let snapshot:ProfileSnapshot?
    @AppStorage("mono.cardStyle") var style = "simple"
    var body:some View {
        VStack(alignment:.leading,spacing:11) {
            HStack(spacing:10) {
                Image(systemName:style == "terminal" ? "terminal":"server.rack")
                    .font(.title3).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                VStack(alignment:.leading,spacing:3){
                    Text(server.name).font(.headline)
                    Text(server.baseURL.host() ?? server.baseURL.absoluteString).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength:5)
                if let ms=snapshot?.latency, snapshot?.error==nil { Text("\(ms) ms").monospacedDigit().font(.caption2).foregroundStyle(.secondary) }
                if let s = snapshot { Image(systemName:s.error != nil ? "exclamationmark.circle":"checkmark.circle").foregroundStyle(s.error != nil ? Color.orange : .secondary).accessibilityLabel(s.error != nil ? "连接失败":"在线") }
                Image(systemName:"chevron.right").font(.caption2.bold()).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            if let s = snapshot {
                if let error = s.error {
                    Text(error).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                } else {
                    ViewThatFits(in:.horizontal) {
                        HStack(spacing:24){ metric("CPU",s.cpu); metric("内存",s.ram); metric("磁盘",s.disk) }
                        VStack(alignment:.leading,spacing:6){ metric("CPU",s.cpu); metric("内存",s.ram); metric("磁盘",s.disk) }
                    }
                    if style == "terminal" {
                        if let processes=s.processes { LabeledContent("进程", value:String(processes)).font(.caption.monospacedDigit()) }
                        Text([s.host, s.distro, s.ip, s.uptime].filter{!$0.isEmpty}.joined(separator:" · ")).font(.system(.caption,design:.monospaced)).foregroundStyle(.secondary)
                    }
                }
            }
        }.padding(.vertical,5).contentShape(Rectangle())
    }
    private func metric(_ label:LocalizedStringKey,_ value:Double?) -> some View {
        HStack(spacing:6){
            Text(label).foregroundStyle(.secondary)
            Text(value.map { ($0/100).formatted(.percent.precision(.fractionLength(0))) } ?? "—").monospacedDigit()
        }.font(.system(.caption,design:style == "terminal" ? .monospaced:.default))
    }
}
private struct ProfileFormID:Identifiable { let entry:PanelServer?; let id=UUID() }

private struct ProfileLibrary:View {
    @ObservedObject var store:ServerStore; let active:Bool; let open:(PanelServer,ProfileShortcut?)->Void
    @State private var editor:ProfileFormID?; @State private var removing:PanelServer?
    @State private var error:String?; @State private var search=""
    @State private var snapshots:[UUID:ProfileSnapshot] = [:]
    @State private var memoEntry:PanelServer?
    @Environment(\.scenePhase) var phase
    @AppStorage("mono.refresh.enabled") private var polling=true
    @AppStorage("mono.refresh.seconds") private var interval=5
    var shown:[PanelServer] { search.isEmpty ? store.servers:store.servers.filter{$0.name.localizedCaseInsensitiveContains(search) || $0.baseURL.absoluteString.localizedCaseInsensitiveContains(search)} }
    var token:String { "\(active)|\(phase == .active)|\(polling)|\(interval)|" + store.servers.map{"\($0.id)\($0.baseURL)"}.joined(separator:";") }
    var body:some View {
        List {
            if let failure = store.loadError { Section{Label(failure,systemImage:"exclamationmark.triangle") } }
            if !store.servers.isEmpty {
                Section {
                    ForEach(shown){ entry in
                        VStack(alignment:.leading, spacing:4) {
                        Button{open(entry,nil)} label:{ProfileCard(server:entry,snapshot:snapshots[entry.id])}
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(verbatim:entry.name))
                            .accessibilityValue(Text(verbatim:snapshots[entry.id]?.error ?? entry.baseURL.absoluteString))
                            .accessibilityIdentifier("server.\(entry.id)")
                            .contextMenu {
                                Button("编辑",systemImage:"pencil"){editor=ProfileFormID(entry:entry)}
                                Button("备忘录",systemImage:"note.text"){memoEntry=entry}
                                Button("删除",systemImage:"trash",role:.destructive){removing=entry}
                            }
                        if let snapshot = snapshots[entry.id], snapshot.error == nil {
                            ProfileShortcuts(snapshot:snapshot) { open(entry,$0) }
                        }
                        }
                            .swipeActions(edge:.trailing,allowsFullSwipe:false){
                                Button("删除",systemImage:"trash",role:.destructive){removing=entry}
                                Button("编辑",systemImage:"pencil"){editor=ProfileFormID(entry:entry)}.tint(.blue)
                            }
                    }.onMove{from,to in
                        guard search.isEmpty else{return}; do{try store.reorder(from:from,to:to)}catch{self.error=error.localizedDescription}
                    }.moveDisabled(!search.isEmpty)
                } header:{Text("我的面板")}
            }
        }
        .overlay {
            if store.servers.isEmpty && store.loadError == nil {
                ContentUnavailableView {
                    Label("添加第一台服务器",systemImage:"server.rack")
                } description: { Text("连接自己的 1Panel，查看主机状态并管理服务。") } actions:{
                    Button("连接面板",action:add).buttonStyle(.glassProminent)
                        .accessibilityIdentifier("empty.add")
                }
            } else if shown.isEmpty && !search.isEmpty { ContentUnavailableView.search(text:search) }
        }
        .navigationTitle("服务器").searchable(text:$search,prompt:"搜索名称或地址")
        .toolbar {
            ToolbarItem(placement:.topBarLeading){if store.servers.count>1 {EditButton()}}
            ToolbarItem(placement:.primaryAction){Button("添加服务器",systemImage:"plus",action:add).accessibilityIdentifier("servers.add")}
        }
        .refreshable { await refresh() }
        .task(id:token) {
            guard active && phase == .active else{return}
            repeat {
                await refresh(); guard polling && !Task.isCancelled else{return}
                do {try await Task.sleep(for:.seconds(max(1,min(interval,300))))}catch{return}
            } while !Task.isCancelled
        }
        .sheet(item:$editor){i in NavigationStack{ProfileEditor(store:store,entry:i.entry)}}
        .sheet(item:$memoEntry){entry in NavigationStack{ServerMemo(entry:entry,store:store)}}
        .confirmationDialog("删除保存的服务器？",isPresented:Binding(get:{removing != nil},set:{if !$0 {removing=nil}}),titleVisibility:.visible,presenting:removing){e in
            Button("删除",role:.destructive){do{try store.remove(e.id);UserDefaults.standard.removeObject(forKey:"memo.\(e.id.uuidString)")}catch{self.error=error.localizedDescription}}
        } message:{e in Text("仅移除本机的连接和密钥，不会删除 \(e.name) 上的数据。")}
        .alert("服务器",isPresented:Binding(get:{error != nil},set:{if !$0 {error=nil}})){Button("好",role:.cancel){}} message:{Text(error ?? "")}
    }
    private func add(){
        if NativePurchase.shared.mayAdd(currentCount:store.servers.count) {editor=ProfileFormID(entry:nil)}
        else {error=String(localized:"免费版支持一台服务器。请前往设置查看或恢复多服务器授权。")}
    }
    private func refresh() async {
        let entries=store.servers
        await withTaskGroup(of:(UUID,ProfileSnapshot).self){ group in
            for s in entries {
                guard !Task.isCancelled else{break}
                do {
                    let key=try store.key(for:s.id)
                    group.addTask {
                        let api=PanelAPI(server:s,key:key)
                        do {
                            let clock=ContinuousClock()
                            let started=clock.now
                            guard let d=try await api.request("GET","/api/v2/dashboard/base/all/all") as? [String:Any] else{throw PanelAPIError.invalidResponse}
                            var snap=ProfileSnapshot.parse(d)
                            let time=started.duration(to:clock.now).components
                            snap.latency=Int(time.seconds * 1_000 + time.attoseconds / 1_000_000_000_000_000)
                            return (s.id, snap)
                        }catch{return (s.id,ProfileSnapshot(error:error.localizedDescription))}
                    }
                }catch{snapshots[s.id]=ProfileSnapshot(error:error.localizedDescription)}
            }
            for await (id,val) in group where !Task.isCancelled { snapshots[id]=val }
        }
    }
}

private struct ProfileEditor:View {
    @ObservedObject var store:ServerStore; let entry:PanelServer?
    @Environment(\.dismiss) var dismiss
    @State private var name=""; @State private var endpoint=""; @State private var key=""
    @State private var error:String?; @State private var working=false; @State private var job:Task<Void,Never>?
    var canReuseKey:Bool { guard let entry, let current=try? PanelAPI.endpoint(endpoint) else{return false};return current == entry.baseURL }
    var body:some View {
        Form {
            Section("连接信息"){
                TextField("名称",text:$name).accessibilityIdentifier("edit.name")
                TextField("https://主机名:端口",text:$endpoint).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("edit.url")
                SecureField(canReuseKey ? "API Key（留空保留原密钥）" : "API Key",text:$key).textContentType(.password).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("edit.key")
            }
            Section {
                Label("在 1Panel 的面板设置中启用 API，并允许此设备的 IP 访问。",systemImage:"info.circle").font(.footnote).foregroundStyle(.secondary)
                if endpoint.lowercased().hasPrefix("http://"){Label("HTTP 不加密。只在可信局域网内使用。",systemImage:"exclamationmark.triangle").foregroundStyle(.orange).font(.footnote)}
            }
            if endpoint.lowercased().hasPrefix("https://") {
                Section {
                    DisclosureGroup("使用自签名证书") {
                        Text("请先通过可信渠道取得你自己的 CA 证书，在 iOS 安装并信任该 CA，再用证书上的主机名连接。不会跳过 TLS 验证。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            if let error{Section{Text(error).font(.callout).foregroundStyle(.red).accessibilityIdentifier("edit.error")}}
            if working{Section{ProgressView("正在验证连接…")}}
        }.disabled(working)
        .navigationTitle(entry == nil ? "添加服务器":"编辑服务器").navigationBarTitleDisplayMode(.inline)
        .toolbar{
            ToolbarItem(placement:.cancellationAction){Button("取消"){ job?.cancel(); dismiss() }}
            ToolbarItem(placement:.confirmationAction){Button("保存",action:verify).disabled(working || endpoint.isEmpty || (key.isEmpty && !canReuseKey)).accessibilityIdentifier("edit.save")}
        }
        .onAppear{if let entry {name=entry.name;endpoint=entry.baseURL.absoluteString}}
        .onDisappear{job?.cancel()}
    }
    private func verify(){
        working=true; error=nil
        job=Task{@MainActor in
            defer{working=false}
            do {
                guard entry != nil || NativePurchase.shared.mayAdd(currentCount:store.servers.count) else {throw ProfileError.invalidProfile}
                let address=try PanelAPI.endpoint(endpoint)
                let label=name.trimmingCharacters(in:.whitespacesAndNewlines)
                let server=PanelServer(id:entry?.id ?? UUID(),name:label.isEmpty ? (address.host() ?? address.absoluteString) : label,baseURL:address)
                let inputKey=key.trimmingCharacters(in:.whitespacesAndNewlines)
                if inputKey.isEmpty && canReuseKey {
                    try store.importMetadata(server,key:nil)
                    dismiss(); return
                }
                let secret = inputKey
                guard !secret.isEmpty else {throw ProfileError.invalidProfile}
                let value=try await PanelAPI(server:server,key:secret).request("GET","/api/v2/dashboard/base/all/all")
                guard let data=value as? [String:Any],data["hostname"] != nil || data["currentInfo"] != nil || data["os"] != nil else {throw PanelAPIError.invalidResponse}
                try Task.checkCancellation(); try store.save(server,key:secret); dismiss()
            } catch { if !Task.isCancelled {self.error=error.localizedDescription} }
        }
    }
}
