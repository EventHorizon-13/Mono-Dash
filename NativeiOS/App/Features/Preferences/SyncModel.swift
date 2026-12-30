// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CryptoKit

/// Schema v1 of upstream StorageService. Dates may use Dart microsecond fractions.
struct NativeSyncRow: Codable, Equatable {
    var syncId: String; var name: String?; var host: String; var port: Int; var isHttps: Bool
    var allowInsecureConnections: Bool?; var sortIndex: Int?; var createdAt: String?; var updatedAt: String?
    var apiKey: String?; var basePath: String?
    var id: UUID? { UUID(uuidString: syncId) }
    var date: Date { NativeSnapshot.date(updatedAt) ?? .distantPast }
    var url: URL? {
        guard (1...65535).contains(port), !host.isEmpty, host.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "/@?#"))) == nil else { return nil }
        var c = URLComponents(); c.scheme = isHttps ? "https" : "http"; c.host = host; c.port = port
        let path = basePath ?? ""; guard path.isEmpty || path.hasPrefix("/") else { return nil }; c.path = path
        guard let result = c.url, result.host != nil else { return nil }; return result
    }
    static func equivalentEndpoint(_ lhs:URL,_ rhs:URL)->Bool {
        func canonical(_ u:URL)->String {
            guard var c=URLComponents(url:u,resolvingAgainstBaseURL:false) else{return u.absoluteString}
            c.scheme=c.scheme?.lowercased()
            c.host=c.host?.lowercased()
            if (c.scheme=="https" && c.port==443) || (c.scheme=="http" && c.port==80) { c.port=nil }
            while c.percentEncodedPath.hasSuffix("/") { c.percentEncodedPath.removeLast() }
            return c.string ?? u.absoluteString
        }
        return canonical(lhs)==canonical(rhs)
    }
    func scrub() -> Self { var r = self; r.apiKey = nil; return r }
}

struct NativeSnapshot: Codable, Equatable {
    var schemaVersion: Int = 1
    var updatedAt: String
    var servers: [NativeSyncRow]
    var tombstones: [String: String]
    static var empty: Self { .init(updatedAt: stamp(.distantPast), servers: [], tombstones: [:]) }
    static func stamp(_ date: Date) -> String { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f.string(from: date) }
    static func date(_ raw: String?) -> Date? {
        guard let raw else { return nil }; let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; if let d = f.date(from: raw) { return d }
        f.formatOptions = [.withInternetDateTime]; return f.date(from: raw)
    }
    static func read(_ data: Data) throws -> Self {
        guard data.count <= 1_000_000 else { throw NativePreferenceError.reason("同步文件超过 1 MB。") }
        var value = try JSONDecoder().decode(Self.self, from: data)
        guard value.schemaVersion == 1, date(value.updatedAt) != nil, value.servers.count < 1000,
              value.servers.allSatisfy({ $0.id != nil && $0.url != nil && date($0.updatedAt) != nil }),
              value.tombstones.allSatisfy({ UUID(uuidString: $0.key) != nil && date($0.value) != nil }) else {
            throw NativePreferenceError.reason("不支持或损坏的 Mono Dash 同步文件，未覆盖。")
        }
        value.servers = value.servers.map {
            var r=$0; r.syncId=r.syncId.lowercased()
            let key=r.apiKey?.trimmingCharacters(in:.whitespacesAndNewlines)
            r.apiKey=key?.isEmpty == false ? key:nil
            return r
        }
        guard Set(value.servers.map(\.syncId)).count == value.servers.count else { throw NativePreferenceError.reason("同步文件有重复标识。") }
        var markers: [String:String] = [:]
        for (k,v) in value.tombstones { guard markers[k.lowercased()] == nil else { throw NativePreferenceError.reason("删除标记重复。") }; markers[k.lowercased()] = v }
        value.tombstones = markers; return value
    }
    /// An explicit file import may also be the upstream local servers.json array,
    /// not a cloud snapshot. Legacy numeric ids are device-local, so derive a
    /// repeatable local UUID from the source endpoint for rows predating syncId.
    static func readPortable(_ data:Data) throws -> Self {
        guard data.count <= 1_000_000 else { throw NativePreferenceError.reason("同步文件超过 1 MB。") }
        guard var rows = try JSONSerialization.jsonObject(with:data) as? [[String:Any]] else { return try read(data) }
        let now=stamp(Date())
        for i in rows.indices {
            guard let host=rows[i]["host"] as? String,let port=rows[i]["port"] as? Int else { throw NativePreferenceError.reason("旧资料缺少主机或端口。") }
            if let s=rows[i]["syncId"] as? String, !s.isEmpty {
                guard UUID(uuidString:s) != nil else { throw NativePreferenceError.reason("服务器标识无效。") }
            } else {
                let scheme=(rows[i]["isHttps"] as? Bool)==true ? "https":"http"
                let bytes=Array(SHA256.hash(data:Data(("mono-dash/legacy/" + scheme + "://" + host.lowercased() + ":" + String(port)).utf8))).prefix(16)
                let a=Array(bytes)
                rows[i]["syncId"]=UUID(uuid:(a[0],a[1],a[2],a[3],a[4],a[5],(a[6]&15)|80,a[7],(a[8]&63)|128,a[9],a[10],a[11],a[12],a[13],a[14],a[15])).uuidString.lowercased()
            }
            if Self.date(rows[i]["updatedAt"] as? String) == nil { rows[i]["updatedAt"]=now }
            if rows[i]["sortIndex"] as? Int == nil { rows[i]["sortIndex"]=i }
        }
        return try read(JSONSerialization.data(withJSONObject:["schemaVersion":1,"updatedAt":now,"servers":rows,"tombstones":[String:String]()]))
    }
    func data() throws -> Data { let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; return try e.encode(self) }
    func scrub() -> Self { var copy = self; copy.servers = servers.map { $0.scrub() }; return copy }
    func merged(_ other: Self) -> Self {
        var marks = tombstones
        for (id, d) in other.tombstones where Self.date(d)! > (Self.date(marks[id]) ?? .distantPast) { marks[id] = d }
        var rows: [String: NativeSyncRow] = [:]
        for r in servers + other.servers {
            guard let old=rows[r.syncId] else {rows[r.syncId]=r;continue}
            // Use newest metadata. A missing key in a metadata-only copy is
            // not a credential revocation; retain the existing value only
            // when both records identify the exact same normalized endpoint.
            var winner=old.date >= r.date ? old:r
            let loser=old.date >= r.date ? r:old
            if winner.apiKey == nil, let a=winner.url,let b=loser.url,NativeSyncRow.equivalentEndpoint(a,b) {winner.apiKey=loser.apiKey}
            rows[r.syncId]=winner
        }
        let kept = rows.values.filter { r in (Self.date(marks[r.syncId]) ?? .distantPast) < r.date }
            .sorted { ($0.sortIndex ?? 0,$0.syncId) < ($1.sortIndex ?? 0,$1.syncId) }
        return .init(updatedAt: Self.stamp(max(Self.date(updatedAt) ?? .distantPast, Self.date(other.updatedAt) ?? .distantPast)), servers: kept, tombstones: marks)
    }
}

extension Notification.Name { static let nativeRequestHeadersChanged = Self("MonoDash.RequestHeadersChanged") }

enum NativeRequestPrefs {
    static func headers() throws -> [String:String] {
        guard let data = try PrivateItems.read("http.headers") else { return [:] }
        return try JSONDecoder().decode([String:String].self, from: data)
    }
    static func putHeaders(_ content: String) throws {
        var result: [String:String] = [:]
        let restricted = Set(["host","content-length","transfer-encoding","connection","1panel-token","1panel-timestamp","proxy-authorization","cookie"])
        let allowed = Set("!#$%&'*+-.^_`|~0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
        for line in content.split(separator: "\n") {
            guard let split = line.firstIndex(of: ":") else { throw NativePreferenceError.reason("每行格式：名称: 值。") }
            let k=String(line[..<split]).trimmingCharacters(in:.whitespaces), v=String(line[line.index(after: split)...]).trimmingCharacters(in:.whitespaces)
            guard !k.isEmpty, k.allSatisfy({allowed.contains($0)}), !restricted.contains(k.lowercased()), !v.unicodeScalars.contains(where:{CharacterSet.controlCharacters.contains($0)}),
                  !result.keys.contains(where:{$0.caseInsensitiveCompare(k) == .orderedSame}) else { throw NativePreferenceError.reason("请求头重复、无效或由系统管理。") }
            result[k]=v
        }
        try PrivateItems.put(result.isEmpty ? nil : try JSONEncoder().encode(result), key:"http.headers")
        NotificationCenter.default.post(name:.nativeRequestHeadersChanged,object:nil)
    }
}
