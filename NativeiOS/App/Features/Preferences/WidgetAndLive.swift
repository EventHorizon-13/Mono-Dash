// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ActivityKit
import WidgetKit

@MainActor enum NativeWidgetBridge {
    static var available:Bool {
        guard let group=Bundle.main.object(forInfoDictionaryKey:"MonoAppGroup") as? String,!group.isEmpty else{return false}
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:group) != nil
    }
    // Int identifiers are retained to preserve the original widget configuration format.
    static func refresh(store: ServerStore) {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "MonoAppGroup") as? String,
              let access = Bundle.main.object(forInfoDictionaryKey: "MonoWidgetKeychainGroup") as? String,
              !group.isEmpty, !access.isEmpty, FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil,
              let udf = UserDefaults(suiteName: group) else { return }
        var ids = udf.dictionary(forKey: "native.int.ids") as? [String: Int] ?? [:]
        var sequence = udf.integer(forKey: "native.int.sequence")
        var records: [[String: Any]] = []
        let allowed = !UserDefaults.standard.bool(forKey: "mono.lock.enabled") || UserDefaults.standard.bool(forKey: "mono.lock.widgets")
        if allowed {
            for (i, server) in store.servers.enumerated() {
                guard let host = server.baseURL.host else { continue }
                let tag = server.id.uuidString
                if ids[tag] == nil { sequence += 1; ids[tag] = sequence }
                guard let id = ids[tag] else { continue }
                let secure = server.baseURL.scheme == "https"
                records.append(["id": id, "profileID": server.id.uuidString, "name": server.name, "displayName": server.name, "host": host,
                    "port": server.baseURL.port ?? (secure ? 443 : 80), "urlString": server.baseURL.absoluteString,
                    "isHttps": secure, "allowInsecureConnections": false, "sortIndex": i])
                do {
                    let key = try store.key(for:server.id)
                    try PrivateItems.put(key.isEmpty ? nil:Data(key.utf8),key:"server_\(id)",service:"MonoDashServerWidget",group:access)
                } catch {
                    // An unconfigured or inaccessible local credential must
                    // never leave an older shared credential usable by widgets.
                    try? PrivateItems.put(nil,key:"server_\(id)",service:"MonoDashServerWidget",group:access)
                }
            }
        }
        let active = Set(records.compactMap { $0["id"] as? Int })
        let known=Set(store.servers.map{$0.id.uuidString})
        for (tag,id) in Array(ids) where !active.contains(id) {
            try? PrivateItems.put(nil,key:"server_\(id)",service:"MonoDashServerWidget",group:access)
            // Hide private data but preserve widget-selected identifiers across
            // a temporary lock/privacy setting. Remove only deleted profiles.
            if !known.contains(tag) {ids.removeValue(forKey:tag)}
        }
        let std = UserDefaults.standard
        if allowed,std.bool(forKey:"mono.widget.headers"),let headers=try? NativeRequestPrefs.headers(),!headers.isEmpty,
           let data=try? JSONEncoder().encode(headers) {
            try? PrivateItems.put(data,key:"custom_headers",service:"MonoDashServerWidget",group:access)
        } else {try? PrivateItems.put(nil,key:"custom_headers",service:"MonoDashServerWidget",group:access)}
        for cacheKey in ["server_widget_snapshots", "server_widget_errors"] {
            if let raw = udf.string(forKey: cacheKey)?.data(using: .utf8), let dict = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] {
                let clean = dict.filter { active.contains(Int($0.key) ?? -1) }
                if let content = try? JSONSerialization.data(withJSONObject: clean) { udf.set(String(decoding: content, as: UTF8.self), forKey: cacheKey) }
            }
        }
        udf.set(ids, forKey: "native.int.ids"); udf.set(sequence, forKey: "native.int.sequence")
        if let data = try? JSONSerialization.data(withJSONObject: records) { udf.set(String(decoding: data, as: UTF8.self), forKey: "server_widget_servers") }
        let settings: [String: Any] = ["requestTimeoutSeconds": std.object(forKey: "mono.timeout") as? Int ?? 60,
            "customHeaders": [String: String](), "appIconName": std.string(forKey: "mono.icon") ?? "default",
            "appLocaleCode": std.string(forKey: "mono.language") ?? ""]
        if let data = try? JSONSerialization.data(withJSONObject: settings) { udf.set(String(decoding: data, as: UTF8.self), forKey: "server_widget_settings") }
        WidgetCenter.shared.reloadAllTimelines()
    }
}
@MainActor enum NativeActivity {
    private static var prepared=false
    static func prepareOnLaunch() async {
        guard !prepared else{return};prepared=true
        await clear()
    }
    private static var allowed: Bool { ActivityAuthorizationInfo().areActivitiesEnabled && UserDefaults.standard.object(forKey: "mono.live.enabled") as? Bool != false && !UserDefaults.standard.bool(forKey: "mono.lock.enabled") }
    static func beginTransfer(id: String, name: String, direction: String) async {
        guard allowed, !Activity<FileTransferActivityAttributes>.activities.contains(where: { $0.attributes.id == id }) else { return }
        let data = FileTransferActivityAttributes.ContentState(progress: 0, transferredBytes: 0, totalBytes: 0, speedBytesPerSecond: 0, status: "preparing", updatedAt: Date())
        _ = try? Activity.request(attributes: FileTransferActivityAttributes(id: id, direction: direction, fileName: name), content: ActivityContent(state: data, staleDate: nil), pushType: nil)
    }
    static func updateTransfer(id: String, transferred: Int64, total: Int64, speed: Double) async {
        guard allowed, let a = Activity<FileTransferActivityAttributes>.activities.first(where: { $0.attributes.id == id }) else { return }
        let state = FileTransferActivityAttributes.ContentState(progress: total > 0 ? min(1, max(0, Double(transferred)/Double(total))) : 0, transferredBytes: transferred, totalBytes: total, speedBytesPerSecond: speed, status: "running", updatedAt: Date())
        await a.update(ActivityContent(state: state, staleDate: Date().addingTimeInterval(120)))
    }
    static func endTransfer(id: String, failed: Bool) async {
        guard let a = Activity<FileTransferActivityAttributes>.activities.first(where: { $0.attributes.id == id }) else { return }
        var state = a.content.state; state.status = failed ? (Task.isCancelled ? "cancelled":"failed") : "completed"; state.updatedAt = Date()
        if !failed { state.progress = 1 }; await a.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .after(Date().addingTimeInterval(15)))
    }
    static func beginTerminal(id: String, title: String) async {
        guard allowed, !Activity<TerminalActivityAttributes>.activities.contains(where: {$0.attributes.id == id}) else { return }
        let state = TerminalActivityAttributes.ContentState(title: title, subtitle: "终端会话", status: "connected", updatedAt: Date())
        _ = try? Activity.request(attributes: TerminalActivityAttributes(id: id), content: ActivityContent(state: state, staleDate: nil), pushType: nil)
    }
    static func endTerminal(id: String) async {
        guard let a = Activity<TerminalActivityAttributes>.activities.first(where: { $0.attributes.id == id }) else { return }
        var state = a.content.state; state.status = "disconnected"; state.updatedAt = Date()
        await a.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .immediate)
    }
    static func clear() async {
        for a in Activity<FileTransferActivityAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
        for a in Activity<TerminalActivityAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
    }
}
