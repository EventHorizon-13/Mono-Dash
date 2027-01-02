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
struct MonoHome: View {
    @ObservedObject var store:ServerStore
    @State private var traces: [UUID: ProfileTrace] = [:]
    @State private var selected:MonoDesk?
    @State private var message:String?
    var body: some View {
        Group {
            if let current = selected, store.servers.contains(where:{$0.id == current.id}) {
                PanelWorkspace(api:current.api, shortcut:current.shortcut, exit:{ selected = nil })
                    .id(current.id)
            } else {
                NavigationStack {
                    ProfileLibrary(store: store, traces: $traces, open: open)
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
private struct ProfileCard: View {
    let server: PanelServer
    let snapshot: ProfileSnapshot?
    let history: [ProfilePoint]
    @AppStorage("mono.cardStyle") private var style = "simple"
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityDifferentiateWithoutColor) private var distinguish
    private var terminal: Bool { style == "terminal" }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(server.name).font(.title2.weight(.semibold))
                        .lineLimit(type.isAccessibilitySize ? nil : 2)
                    HStack(spacing: 8) {
                        if let snapshot, snapshot.error == nil {
                            Image(systemName: distinguish ? "checkmark.circle" : "circle.fill")
                                .font(distinguish ? .caption : .system(size: 7))
                                .foregroundStyle(Color.monitorOnline)
                        }
                        Text(server.baseURL.host() ?? server.baseURL.absoluteString)
                            .lineLimit(1).truncationMode(.middle)
                        if let latency = snapshot?.latency, snapshot?.error == nil {
                            Text("·")
                            Text("\(latency) ms").monospacedDigit().fixedSize()
                        }
                    }.font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if !type.isAccessibilitySize, snapshot?.error == nil {
                    ProfileSparkline(points: history)
                }
            }
            if let snapshot {
                if let error = snapshot.error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                        .padding(.trailing, 42)
                } else {
                    if terminal {
                        VStack(alignment: .leading, spacing: 5) {
                            if let processes = snapshot.processes {
                                LabeledContent("进程", value: String(processes))
                            }
                            let fields = [snapshot.host, snapshot.distro, snapshot.ip, snapshot.uptime]
                            Text(fields.filter { !$0.isEmpty }.joined(separator: " · "))
                        }.font(.system(.footnote, design: .monospaced)).foregroundStyle(.secondary)
                    }
                    ProfileReadings(snapshot: snapshot, terminal: terminal).padding(.trailing, 36)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
}

private struct EmptyLibrary: View {
    let add: () -> Void
    var body: some View {
        ContentUnavailableView {
            VStack(spacing: 24) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 42, weight: .medium)).foregroundStyle(Color.monitorSpark)
                    .accessibilityHidden(true)
                Text("添加第一台服务器").font(.title2.bold())
            }
        } description: {
            Text("连接自己的 1Panel，查看主机状态并管理服务。")
        } actions: {
            Button(action: add) {
                Label("连接面板", systemImage: "plus").font(.headline).padding(.horizontal, 16)
            }
            .buttonStyle(.glassProminent).controlSize(.large)
            .accessibilityIdentifier("empty.add")
        }
    }
}

private struct ProfileFormID:Identifiable { let entry:PanelServer?; let id=UUID() }

private struct ProfileLibrary:View {
    @ObservedObject var store: ServerStore
    @Binding var traces: [UUID: ProfileTrace]
    let open: (PanelServer, ProfileShortcut?) -> Void
    @State private var showingSettings = false
    @State private var searching = false
    @State private var editMode: EditMode = .inactive
    @FocusState private var focusSearch: Bool
    private var active: Bool { !showingSettings }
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
            if searching {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索名称或地址", text: $search)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .focused($focusSearch).submitLabel(.search)
                        .onAppear { focusSearch = true }
                    if !search.isEmpty {
                        Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("清除")
                    }
                }
                .padding(.horizontal, 14).frame(minHeight: 44)
                .background(.quaternary, in: Capsule()).listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            if let failure = store.loadError { Section{Label(failure,systemImage:"exclamationmark.triangle") } }
            if !store.servers.isEmpty {
                Section {
                    ForEach(shown){ entry in
                        profileRow(entry)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 26, leading: 24, bottom: 26, trailing: 24))
                            .listRowSeparator(.hidden, edges: .top)
                            .listRowSeparator(shown.last?.id == entry.id ? .hidden : .visible, edges: .bottom)
                            .swipeActions(edge:.trailing,allowsFullSwipe:false){
                                Button("删除",systemImage:"trash",role:.destructive){removing=entry}
                                Button("编辑",systemImage:"pencil"){editor=ProfileFormID(entry:entry)}.tint(Color.monitorBlue)
                            }
                    }.onMove{from,to in
                        guard search.isEmpty else{return}; do{try store.reorder(from:from,to:to)}catch{self.error=error.localizedDescription}
                    }.moveDisabled(!search.isEmpty)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.monitorPaper)
        .environment(\.editMode, $editMode)
        .overlay {
            if !searching && store.servers.isEmpty && store.loadError == nil {
                EmptyLibrary(add: add)
            } else if shown.isEmpty && !search.isEmpty { ContentUnavailableView.search(text:search).allowsHitTesting(false) }
        }
        .navigationTitle("服务器")
        .navigationBarTitleDisplayMode(.large)
        .navigationDestination(isPresented: $showingSettings) { PreferencesView(store: store) }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if editMode.isEditing {
                    Button("完成") { withAnimation { editMode = .inactive } }
                } else {
                    Button("设置", systemImage: "gearshape") { showingSettings = true }
                        .accessibilityIdentifier("servers.settings")
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !editMode.isEditing && !store.servers.isEmpty {
                    Button {
                        searching.toggle()
                        if !searching { search = "" }
                    } label: {
                        Image(systemName: searching ? "xmark" : "magnifyingglass")
                    }.accessibilityLabel(searching ? Text("关闭") : Text("搜索"))
                }
                Button("添加服务器", systemImage: "plus", action: add).accessibilityIdentifier("servers.add")
            }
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
    private func profileRow(_ entry: PanelServer) -> some View {
        Button { open(entry, nil) } label: {
            ProfileCard(server: entry, snapshot: snapshots[entry.id],
                        history: traces[entry.id]?.points(for: entry.baseURL) ?? [])
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: entry.name))
        .accessibilityValue(Text(verbatim: accessibilitySummary(entry)))
        .accessibilityIdentifier("server.\(entry.id)")
        .contextMenu { actions(entry) }
        .overlay(alignment: .bottomTrailing) {
            if !editMode.isEditing {
                Menu { actions(entry) } label: {
                    Image(systemName: "ellipsis").font(.body).foregroundStyle(.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("更多")
                .accessibilityIdentifier("serverMenu.\(entry.id)")
                .offset(x: 10, y: 9)
            }
        }
    }

    @ViewBuilder private func actions(_ entry: PanelServer) -> some View {
        if let snapshot = snapshots[entry.id], snapshot.error == nil {
            Section {
                ProfileShortcuts(snapshot: snapshot) { open(entry, $0) }
            }
        }
        Button("编辑", systemImage: "pencil") { editor = ProfileFormID(entry: entry) }
        Button("备忘录", systemImage: "note.text") { memoEntry = entry }
        if store.servers.count > 1 && !searching {
            Button("调整顺序", systemImage: "arrow.up.arrow.down") { withAnimation { editMode = .active } }
        }
        Button("删除", systemImage: "trash", role: .destructive) { removing = entry }
    }

    private func accessibilitySummary(_ entry: PanelServer) -> String {
        guard let snapshot = snapshots[entry.id] else { return String(localized: "连接中") }
        if let error = snapshot.error { return error }
        var summary = [entry.baseURL.absoluteString, String(localized: "在线")]
        if let latency = snapshot.latency { summary.append("\(latency) ms") }
        for (name, value) in [("CPU", snapshot.cpu), (String(localized: "内存"), snapshot.ram),
                              (String(localized: "磁盘"), snapshot.disk)] {
            if let value { summary.append(name + " " + (value / 100).formatted(.percent.precision(.fractionLength(0)))) }
        }
        return summary.joined(separator: ", ")
    }

    private func add(){
        if NativePurchase.shared.mayAdd(currentCount:store.servers.count) {editor=ProfileFormID(entry:nil)}
        else {error=String(localized:"免费版支持一台服务器。请前往设置查看或恢复多服务器授权。")}
    }
    private func refresh() async {
        let entries = store.servers
        let ids = Set(entries.map(\.id))
        traces = traces.filter { ids.contains($0.key) }
        snapshots = snapshots.filter { ids.contains($0.key) }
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
                } catch {
                    snapshots[s.id] = ProfileSnapshot(error: error.localizedDescription)
                    traces[s.id] = nil
                }
            }
            for await (id, val) in group where !Task.isCancelled {
                guard let entry = entries.first(where: { $0.id == id }), store.servers.contains(entry) else { continue }
                snapshots[id] = val
                traces[id, default: ProfileTrace()].append(val.cpu, for: entry.baseURL, at: Date(), interval: interval)
            }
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
            Section {
                HStack(spacing: 12) {
                    PanelSymbol(name: "server.rack", size: 42)
                    TextField("名称",text:$name).font(.headline).accessibilityIdentifier("edit.name")
                }.padding(.vertical, 5)
            }
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "link").foregroundStyle(.secondary).frame(width: 24).accessibilityHidden(true)
                    TextField("https://主机名:端口",text:$endpoint).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("edit.url")
                }
                HStack(spacing: 12) {
                    Image(systemName: "key").foregroundStyle(.secondary).frame(width: 24).accessibilityHidden(true)
                    SecureField(canReuseKey ? "API Key（留空保留原密钥）" : "API Key",text:$key).textContentType(.password).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("edit.key")
                }
            } header: { Text("连接信息") } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Label("在 1Panel 的面板设置中启用 API，并允许此设备的 IP 访问。",systemImage:"info.circle").font(.footnote).foregroundStyle(.secondary)
                    if endpoint.lowercased().hasPrefix("http://"){Label("HTTP 不加密。只在可信局域网内使用。",systemImage:"exclamationmark.triangle").foregroundStyle(.orange).font(.footnote)}
                }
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
