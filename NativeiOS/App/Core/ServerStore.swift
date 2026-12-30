// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Combine
import Security

extension Notification.Name { static let panelCredentialsChanged = Self("MonoDash.PanelCredentialsChanged") }

enum ProfileError: LocalizedError {
    case keychain(OSStatus), invalidProfile, missingKey, unavailable
    var errorDescription: String? {
        switch self {
        case let .keychain(n): return String(localized:"钥匙串暂不可用") + " (\(n))"
        case .invalidProfile: return String(localized:"请填写服务器名称、地址和 API 密钥。")
        case .missingKey: return String(localized:"此设备没有此服务器的 API 密钥。请编辑服务器并重新输入。")
        case .unavailable: return String(localized:"无法读取已保存的服务器列表。为避免覆盖原数据，请先恢复备份。")
        }
    }
}
struct ProfileKeychain {
    let service: String
    func base(_ id:UUID) -> [String:Any] { [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:id.uuidString,kSecAttrSynchronizable as String:false] }
    func get(_ id:UUID) throws -> String? {
        var q = base(id); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var value:CFTypeRef?; let status = SecItemCopyMatching(q as CFDictionary,&value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = value as? Data, let key = String(data:bytes,encoding:.utf8) else { throw ProfileError.keychain(status) }; return key
    }
    func put(_ value:String?,for id:UUID) throws {
        let q = base(id)
        if let value {
            let d:[String:Any] = [kSecValueData as String:Data(value.utf8),kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
            var s = SecItemUpdate(q as CFDictionary,d as CFDictionary)
            if s == errSecItemNotFound { s = SecItemAdd(q.merging(d){_ ,v in v} as CFDictionary,nil) }
            guard s == errSecSuccess else { throw ProfileError.keychain(s) }
        } else {
            let s = SecItemDelete(q as CFDictionary); if s != errSecSuccess && s != errSecItemNotFound { throw ProfileError.keychain(s) }
        }
    }
}

@MainActor final class ServerStore: ObservableObject {
    @Published private(set) var servers:[PanelServer] = []
    @Published private(set) var loadError: String?
    private let file:URL
    private let keys:ProfileKeychain
    init(file:URL? = nil, keychainService:String? = nil) {
        self.file = file ?? URL.applicationSupportDirectory.appendingPathComponent("MonoDash",isDirectory:true).appendingPathComponent("profiles.json")
        keys = ProfileKeychain(service:keychainService ?? "\(Bundle.main.bundleIdentifier ?? "MonoDash").APIKeys")
        do {
            let raw = try Data(contentsOf:self.file)
            let list = try JSONDecoder().decode([PanelServer].self,from:raw)
            guard Set(list.map(\.id)).count == list.count else { throw ProfileError.unavailable }; servers = list
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
        } catch { loadError = error.localizedDescription }
    }
    private func persist(_ list:[PanelServer]) throws {
        guard loadError == nil else { throw ProfileError.unavailable }
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONEncoder().encode(list).write(to:file,options:[.atomic,.completeFileProtection])
        servers = list
    }
    func save(_ server:PanelServer, key:String) throws {
        let clean = key.trimmingCharacters(in:.whitespacesAndNewlines)
        var entry = server; entry.name = entry.name.trimmingCharacters(in:.whitespacesAndNewlines)
        entry.baseURL = try PanelAPI.endpoint(entry.baseURL.absoluteString)
        guard !entry.name.isEmpty, !clean.isEmpty else { throw ProfileError.invalidProfile }
        let old = try keys.get(entry.id)
        let closesExisting = servers.contains(where:{$0.id == entry.id && ($0.baseURL != entry.baseURL || old != clean)})
        var all = servers
        if let idx = all.firstIndex(where:{$0.id == entry.id}) { all[idx] = entry } else { all.append(entry) }
        try keys.put(clean,for:entry.id)
        do { try persist(all); if closesExisting { invalidateConnection(entry.id) } } catch { try keys.put(old,for:entry.id); throw error }
    }
    func importMetadata(_ server:PanelServer, key:String?) throws {
        var item=server; item.name=item.name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !item.name.isEmpty else {throw ProfileError.invalidProfile}
        item.baseURL=try PanelAPI.endpoint(item.baseURL.absoluteString)
        let existing=servers.first(where:{$0.id == item.id}), old=try keys.get(item.id)
        let raw=key?.trimmingCharacters(in:.whitespacesAndNewlines)
        let next = (raw?.isEmpty == false) ? raw : ((existing?.baseURL == item.baseURL) ? old:nil)
        var list=servers; if let index=list.firstIndex(where:{$0.id == item.id}) {list[index]=item}else{list.append(item)}
        try keys.put(next,for:item.id)
        do{try persist(list);if existing != nil && (old != next || existing?.baseURL != item.baseURL){invalidateConnection(item.id)}}catch{try keys.put(old,for:item.id);throw error}
    }
    func key(for id:UUID) throws -> String { guard let k = try keys.get(id) else { throw ProfileError.missingKey }; return k }
    func remove(_ id:UUID) throws {
        let old = try keys.get(id); try keys.put(nil,for:id)
        do { try persist(servers.filter{$0.id != id});invalidateConnection(id) } catch { try keys.put(old,for:id); throw error }
    }
    private func invalidateConnection(_ id:UUID) {
        NativeTerminalSessions.end(server:id)
        NotificationCenter.default.post(name:.panelCredentialsChanged,object:id)
    }
    func reorder(from:IndexSet,to:Int) throws {
        guard !from.isEmpty,to >= 0,to <= servers.count, from.allSatisfy({servers.indices.contains($0)}) else { return }
        let selected = from.sorted().map{servers[$0]}; var list = servers.enumerated().compactMap{from.contains($0.offset) ? nil : $0.element}
        list.insert(contentsOf:selected, at:to-from.filter{$0 < to}.count); try persist(list)
    }
}
