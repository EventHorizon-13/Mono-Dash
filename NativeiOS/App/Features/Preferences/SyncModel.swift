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
        value.servers = value.servers.map { var r=$0; r.syncId = r.syncId.lowercased(); return r }
        guard Set(value.servers.map(\.syncId)).count == value.servers.count else { throw NativePreferenceError.reason("同步文件有重复标识。") }
        var markers: [String:String] = [:]
        for (k,v) in value.tombstones { guard markers[k.lowercased()] == nil else { throw NativePreferenceError.reason("删除标记重复。") }; markers[k.lowercased()] = v }
        value.tombstones = markers; return value
    }
    func data() throws -> Data { let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; return try e.encode(self) }
    func scrub() -> Self { var copy = self; copy.servers = servers.map { $0.scrub() }; return copy }
    func merged(_ other: Self) -> Self {
        var marks = tombstones
        for (id, d) in other.tombstones where Self.date(d)! > (Self.date(marks[id]) ?? .distantPast) { marks[id] = d }
        var rows: [String: NativeSyncRow] = [:]
        for r in servers + other.servers {
            if let old = rows[r.syncId], old.date >= r.date {
                if old.date == r.date, old.url == r.url, old.apiKey == nil, let key = r.apiKey { rows[r.syncId]?.apiKey = key }
            } else { rows[r.syncId] = r }
        }
        let kept = rows.values.filter { r in (Self.date(marks[r.syncId]) ?? .distantPast) < r.date }
            .sorted { ($0.sortIndex ?? 0,$0.syncId) < ($1.sortIndex ?? 0,$1.syncId) }
        return .init(updatedAt: Self.stamp(max(Self.date(updatedAt) ?? .distantPast, Self.date(other.updatedAt) ?? .distantPast)), servers: kept, tombstones: marks)
    }
}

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
    }
}
