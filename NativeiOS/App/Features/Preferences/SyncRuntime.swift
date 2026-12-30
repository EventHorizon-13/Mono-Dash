// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SwiftUI
import Combine
import Network
import CryptoKit
import WidgetKit

private final class NoDAVRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
struct NativeDAV {
    let target: URL; let root: URL; let username: String; let password: String
    private let sessionConfiguration: () -> URLSessionConfiguration
    init(base: String, path: String, username: String, password: String, sessionConfiguration: @escaping () -> URLSessionConfiguration = { .ephemeral }) throws {
        guard let c = URLComponents(string: base), let baseURL = c.url, c.scheme?.lowercased() == "https",
              c.host != nil, c.user == nil, c.password == nil, c.query == nil, c.fragment == nil else {
            throw NativePreferenceError.reason("请填写 HTTPS WebDAV 根地址，不要在地址内填写密码。")
        }
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !parts.isEmpty, parts.allSatisfy({ ![".",".."].contains($0) && !$0.contains("\\") && !$0.contains("%") }) else { throw NativePreferenceError.reason("同步文件路径无效。") }
        root = baseURL; target = parts.reduce(baseURL) { $0.appendingPathComponent($1) }
        self.username = username; self.password = password; self.sessionConfiguration=sessionConfiguration
    }
    func request(_ method: String, at url: URL, body: Data? = nil, condition: (String,String)? = nil) async throws -> (Data,HTTPURLResponse) {
        var r = URLRequest(url:url); r.timeoutInterval=30; r.httpMethod=method; r.httpBody=body
        if !username.isEmpty { r.setValue("Basic " + Data("\(username):\(password)".utf8).base64EncodedString(), forHTTPHeaderField:"Authorization") }
        if body != nil { r.setValue("application/json; charset=utf-8", forHTTPHeaderField:"Content-Type") }
        if let (key,value)=condition { r.setValue(value,forHTTPHeaderField:key) }
        let config = sessionConfiguration(); config.urlCredentialStorage=nil; config.httpCookieStorage=nil
        let session = URLSession(configuration:config, delegate:NoDAVRedirect(), delegateQueue:nil)
        defer { session.finishTasksAndInvalidate() }
        let (bytes,res) = try await session.bytes(for:r)
        guard let http=res as? HTTPURLResponse, (res.expectedContentLength <= 1_000_000) else { throw NativePreferenceError.reason("WebDAV 响应无效或过大。") }
        var d=Data()
        for try await byte in bytes { guard d.count < 1_000_000 else { throw NativePreferenceError.reason("WebDAV 文件太大。") }; d.append(byte) }
        return (d,http)
    }
    func read() async throws -> (NativeSnapshot?,(String,String)?) {
        let (data,http) = try await request("GET",at:target)
        if http.statusCode==404 {return (nil,("If-None-Match","*"))}
        guard http.statusCode==200 else { throw NativePreferenceError.reason("读取 WebDAV 失败：HTTP \(http.statusCode)。") }
        let v = try NativeSnapshot.read(data)
        if let etag=http.value(forHTTPHeaderField:"ETag"), !etag.hasPrefix("W/") { return (v,("If-Match",etag)) }
        if let last=http.value(forHTTPHeaderField:"Last-Modified") { return (v,("If-Unmodified-Since",last)) }
        return (v,nil)
    }
    func write(_ snap:NativeSnapshot, condition:(String,String)?) async throws {
        guard let condition else { throw NativePreferenceError.reason("服务端未提供 ETag 或修改时间，已停止写入以免覆盖其他设备。") }
        var result = try await request("PUT",at:target,body:snap.data(),condition:condition).1
        if [404,409].contains(result.statusCode), condition.0 == "If-None-Match" {
            let parents = target.deletingLastPathComponent().pathComponents.dropFirst(root.pathComponents.count)
            var u = root
            for p in parents { u.appendPathComponent(p, isDirectory:true); let code = try await request("MKCOL",at:u).1.statusCode
                guard [200,201,204,405].contains(code) else { throw NativePreferenceError.reason("无法创建 WebDAV 目录（HTTP \(code)）。") } }
            result = try await request("PUT",at:target,body:snap.data(),condition:condition).1
        }
        guard [200,201,204].contains(result.statusCode) else { throw NativePreferenceError.reason(result.statusCode == 412 ? "远端已更新，稍后重试；未覆盖其他设备。" : "写入 WebDAV 失败：HTTP \(result.statusCode)。") }
    }
}

@MainActor final class NativeSync: ObservableObject {
    static let shared=NativeSync()
    @Published private(set) var busy=false
    @Published var status: String?
    private let key="mono.sync.local.v1"; private let cloudKey="mono_dash_server_sync_payload_v1"
    private var queued=false
    private let d=UserDefaults.standard
    func metadata() throws -> NativeSnapshot { guard let data=d.data(forKey:key) else {return .empty}; return try NativeSnapshot.read(data) }
    private func record(_ value:NativeSnapshot) throws { d.set(try value.scrub().data(),forKey:key) }
    private func local(_ store:ServerStore, keys:Bool) throws -> NativeSnapshot {
        guard store.loadError == nil else { throw ProfileError.unavailable }
        let previous = try metadata(), now = NativeSnapshot.stamp(Date())
        var value=previous; var rows:[NativeSyncRow]=[]
        var live=Set<String>(); var changed=false
        for (i, s) in store.servers.enumerated() {
            let id=s.id.uuidString.lowercased(); live.insert(id); let url=s.baseURL
            guard let host=url.host else { throw NativePreferenceError.reason("服务器地址无效。") }
            let old=previous.servers.first(where:{$0.syncId==id}); let tls=url.scheme=="https"
            var row=NativeSyncRow(syncId:id,name:s.name,host:host,port:url.port ?? (tls ? 443 : 80),isHttps:tls,
                allowInsecureConnections:old?.allowInsecureConnections ?? false,sortIndex:i,createdAt:old?.createdAt ?? now,updatedAt:old?.updatedAt ?? now,apiKey:nil,
                basePath: url.path.isEmpty || url.path == "/" ? nil : url.path)
            if row != old || value.tombstones[id] != nil { row.updatedAt=now; value.tombstones.removeValue(forKey:id);changed=true }
            do {
                let secret = try store.key(for:s.id)
                let digest = Data(SHA256.hash(data:Data(secret.utf8)))
                let saved = try PrivateItems.read("dav.keyRevision." + id)
                if old != nil, digest != saved { row.updatedAt=now; changed=true }
                if saved != digest { try PrivateItems.put(digest,key:"dav.keyRevision." + id) }
                if keys { row.apiKey = secret }
            } catch ProfileError.missingKey { }
            rows.append(row)
        }
        for r in previous.servers where !live.contains(r.syncId) { value.tombstones[r.syncId]=now; changed=true }
        value.servers=rows; if changed { value.updatedAt=now }; try record(value); return value
    }
    private func checkCapacity(_ value:NativeSnapshot,store:ServerStore) throws {
        let total=value.servers.count
        let adding=value.servers.contains(where:{r in !store.servers.contains(where:{$0.id==r.id})})
        if total>1 && adding && !NativePurchase.shared.isUnlimited { throw NativePreferenceError.reason("同步包含多台服务器，需要 Unlimited。原数据未覆盖。") }
    }
    private func apply(_ value:NativeSnapshot, local localValue:NativeSnapshot, to store:ServerStore) throws {
        try checkCapacity(value,store:store)
        let live=Set(value.servers.map(\.syncId))
        let jobs=try preflight(value,store:store)
        for (server,key) in jobs {
            try store.importMetadata(server,key:key)
            if let key {
                // A successful remote key application is not itself a fresh
                // local edit; prevent the next sync from advancing its clock.
                let digest=Data(SHA256.hash(data:Data(key.utf8)))
                try PrivateItems.put(digest,key:"dav.keyRevision."+server.id.uuidString.lowercased())
            }
        }
        for old in localValue.servers where !live.contains(old.syncId) && value.tombstones[old.syncId] != nil { if let id=old.id {try store.remove(id)} }
        for (i,r) in value.servers.enumerated() {
            if let current=store.servers.firstIndex(where:{$0.id==r.id}),current != i { try store.reorder(from:IndexSet(integer:current),to:current<i ? i+1 : i) }
        }
        try record(value)
    }
    private func preflight(_ value:NativeSnapshot,store:ServerStore)throws->[(PanelServer,String?)] {
        try checkCapacity(value,store:store)
        var jobs:[(PanelServer,String?)]=[]
        for r in value.servers {
            guard let id=r.id, let rawURL=r.url else {throw NativePreferenceError.reason("服务器资料无效。")}
            let u = try PanelAPI.endpoint(rawURL.absoluteString)
            let old=store.servers.first(where:{$0.id==id})
            // Never apply a local key to a changed origin and never send a stored key to a new URL.
            if let old, !NativeSyncRow.equivalentEndpoint(old.baseURL,u) {
                throw NativePreferenceError.reason("远端更改了「\(old.name)」的地址。为保护 API 密钥，请先在本机核实并手动编辑。")
            }
            // Preserve the local spelling (e.g. implicit :443) for equivalent
            // endpoints. ServerStore must not invalidate a key for this case.
            let name=r.name?.trimmingCharacters(in:.whitespacesAndNewlines)
            let new=PanelServer(id:id,name:name?.isEmpty==false ? name!:(u.host ?? "服务器"),baseURL:old?.baseURL ?? u)
            if old != new || (r.apiKey != nil && (try? store.key(for:id)) != r.apiKey) { jobs.append((new,r.apiKey)) }
        }
        return jobs
    }
    func importFile(_ plan:NativeSnapshot, into store:ServerStore, includeKeys:Bool) throws {
        let own=try local(store,keys:false); var incoming=includeKeys ? plan : plan.scrub()
        incoming.tombstones=[:] // portable import is additive, never an implicit instruction to delete local records.
        try apply(own.merged(incoming),local:own,to:store)
    }
    func export(_ store:ServerStore) throws -> Data { try local(store,keys:false).scrub().data() }
    func sync(_ store:ServerStore) async {
        guard !Task.isCancelled,!MonoLock.shared.locked else{return}
        if busy { queued=true;return }; busy=true
        defer {busy=false; if queued { queued=false; Task { await self.sync(store) } } }
        // Retain edit/deletion clocks even while cloud sync is disabled.
        if !d.bool(forKey:"mono.cloud.enabled") && !d.bool(forKey:"mono.dav.enabled") {
            do {_ = try local(store,keys:false)} catch {status=error.localizedDescription};return
        }
        var problems:[String]=[]
        if d.bool(forKey:"mono.cloud.enabled") {
            do {
                guard FileManager.default.ubiquityIdentityToken != nil else {throw NativePreferenceError.reason("当前安装或 Apple 账户不能使用 iCloud。")}
                let storage=NSUbiquitousKeyValueStore.default; storage.synchronize()
                let keys=d.bool(forKey:"mono.cloud.keys")
                let own=try local(store,keys:keys); var merged=own
                if let text=storage.string(forKey:cloudKey) {
                    let incoming=try NativeSnapshot.read(Data(text.utf8))
                    if !keys,incoming.servers.contains(where:{$0.apiKey != nil}) {
                        throw NativePreferenceError.reason("此 iCloud 备份含 API 密钥。为防止覆盖原密钥，请确认是否启用同步密钥。")
                    }
                    merged=own.merged(keys ? incoming:incoming.scrub())
                }
                let data=try (keys ? merged:merged.scrub()).data()
                guard data.count<900_000 else {throw NativePreferenceError.reason("超过 iCloud 键值存储限制。")}
                try apply(merged,local:own,to:store)
                let str=String(decoding:data,as:UTF8.self)
                if storage.string(forKey:cloudKey) != str {storage.set(str,forKey:cloudKey); guard storage.synchronize() else {throw NativePreferenceError.reason("iCloud 尚未接受本次同步。")} }
            } catch {problems.append("iCloud：" + error.localizedDescription)}
        }
        if d.bool(forKey:"mono.dav.enabled") {
            do {
                let pass=try PrivateItems.read("dav.password").map{String(decoding:$0,as:UTF8.self)} ?? ""
                let dav=try NativeDAV(base:d.string(forKey:"mono.dav.url") ?? "",path:d.string(forKey:"mono.dav.path") ?? "/mono-dash/data.json",username:d.string(forKey:"mono.dav.user") ?? "",password:pass)
                let (remote,condition)=try await dav.read()
                guard !Task.isCancelled,!MonoLock.shared.locked else{return}
                let keys=d.bool(forKey:"mono.dav.keys"), own=try local(store,keys:keys)
                let peer=keys ? remote : remote?.scrub(), merged=own.merged(peer ?? .empty)
                _ = try preflight(merged,store:store)
                // Never silently strip credentials in a remote vault as a side effect of turning off key sync.
                if !keys, remote?.servers.contains(where:{ $0.apiKey != nil }) == true {throw NativePreferenceError.reason("该路径已有包含 API 密钥的备份。请换用无密钥路径，或确认开启同步密钥。")}
                if let remote, remote != merged { try await dav.write(merged,condition:condition) }
                else if remote == nil {try await dav.write(merged,condition:condition)}
                guard !Task.isCancelled,!MonoLock.shared.locked else{return}
                let newest=try local(store,keys:keys)
                if newest != own {queued=true;return}
                try apply(merged,local:own,to:store)
            } catch {problems.append("WebDAV：" + error.localizedDescription)}
        }
        if problems.isEmpty { d.set(Date().timeIntervalSince1970,forKey:"mono.sync.last"); status=d.bool(forKey:"mono.cloud.enabled") ? "本机合并完成，iCloud 将由系统继续同步。":"同步完成。" }
        else { status=problems.joined(separator:"\n") }
    }
}
struct NativeSyncRuntime<Content:View>: View {
    @ObservedObject var store:ServerStore
    @ViewBuilder var content:()->Content
    init(store:ServerStore,@ViewBuilder content:@escaping ()->Content){ self.store=store;self.content=content }
    @Environment(\.scenePhase) private var phase
    @AppStorage("mono.lock.enabled") private var lock=false
    @AppStorage("mono.lock.widgets") private var widget=false
    @AppStorage("mono.widget.headers") private var headers=false
    @AppStorage("mono.timeout") private var timeout=60
    @AppStorage("mono.icon") private var icon="default"
    @AppStorage("mono.language") private var language=""
    @State private var watcher:NWPathMonitor?
    @State private var retry:Task<Void,Never>?
    var body:some View {
        content()
            .onReceive(store.$servers) { _ in schedule() }
            .onChange(of:phase) { _,p in if p == .active { schedule() } }
            .onChange(of:lock) { _,_ in NativeWidgetBridge.refresh(store:store) }
            .onChange(of:widget) { _,_ in NativeWidgetBridge.refresh(store:store) }
            .onChange(of:headers) { _,_ in NativeWidgetBridge.refresh(store:store) }
            .onChange(of:timeout) { _,_ in NativeWidgetBridge.refresh(store:store) }
            .onChange(of:icon) { _,_ in NativeWidgetBridge.refresh(store:store) }
            .onChange(of:language) { _,_ in NativeWidgetBridge.refresh(store:store) }
            .onReceive(NotificationCenter.default.publisher(for:.nativeRequestHeadersChanged)) { _ in NativeWidgetBridge.refresh(store:store) }
            .onReceive(NotificationCenter.default.publisher(for:NSUbiquitousKeyValueStore.didChangeExternallyNotification)) { _ in schedule() }
            .onAppear {
                let monitor=NWPathMonitor(); monitor.pathUpdateHandler={p in if p.status == .satisfied {Task { @MainActor in schedule() }} }
                monitor.start(queue:DispatchQueue(label:"MonoDash.Network.Recovery")); watcher=monitor
            }
            .onDisappear {watcher?.cancel();watcher=nil;retry?.cancel()}
            .task(id: phase == .active) {
                guard phase == .active else{return}
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds:60_000_000_000)
                    if Task.isCancelled {return}
                    await NativeSync.shared.sync(store)
                }
            }
    }
    private func schedule() {
        retry?.cancel(); retry=Task { @MainActor in
            try? await Task.sleep(nanoseconds:700_000_000); guard !Task.isCancelled else {return}
            retry=nil
            NativeWidgetBridge.refresh(store:store); await NativeSync.shared.sync(store)
        }
    }
}
