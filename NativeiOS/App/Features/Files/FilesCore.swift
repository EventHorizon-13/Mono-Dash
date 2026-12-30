// SPDX-License-Identifier: GPL-3.0-only
import Foundation

enum FileDeskError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let s) = self { return s }; return nil }
}

enum FilePaths {
    static func absolute(_ path: String) throws -> String {
        guard path.hasPrefix("/"), !path.contains("\0"), !path.split(separator: "/").contains("..") else {
            throw FileDeskError.message("请输入完整的服务器路径（以 / 开头，不能包含 ..）")
        }
        return "/" + path.split(separator: "/").filter { $0 != "." }.joined(separator: "/")
    }
    static func leaf(_ name: String) throws -> String {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name != ".", name != "..", !name.contains("/"),
              !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw FileDeskError.message("文件名不能为空，也不能包含路径分隔符或控制字符。") }
        return name
    }
    static func join(_ path: String, _ leaf: String) throws -> String {
        let base = try absolute(path)
        return (base == "/" ? "/" : base + "/") + (try self.leaf(leaf))
    }
    static func parent(_ path: String) -> String {
        let parent = (path as NSString).deletingLastPathComponent
        return parent.isEmpty ? "/" : parent
    }
}
struct PanelFile: Identifiable, Hashable {
    let path: String, name: String, user: String, group: String, mode: String, modified: String, mime: String, linkPath: String
    let directory: Bool, symlink: Bool, size: Int64, favorite: Int, share: String
    var id: String { path }
    init(_ d: [String: Any], in parent: String = "/") throws {
        let raw = d["path"] as? String ?? ""
        name = (d["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (raw as NSString).lastPathComponent
        path = raw.hasPrefix("/") ? try FilePaths.absolute(raw) : try FilePaths.join(parent, name)
        user = d["user"] as? String ?? ""; group = d["group"] as? String ?? ""
        mode = d["mode"] as? String ?? ""; modified = d["modTime"] as? String ?? ""
        mime = d["mimeType"] as? String ?? ""; linkPath = d["linkPath"] as? String ?? ""
        directory = d["isDir"] as? Bool ?? false; symlink = d["isSymlink"] as? Bool ?? false
        size = (d["size"] as? NSNumber)?.int64Value ?? 0
        favorite = d["favoriteID"] as? Int ?? 0; share = d["shareCode"] as? String ?? ""
    }
    var suffix: String { (name as NSString).pathExtension.lowercased() }
    var isText: Bool { mime.hasPrefix("text/") || ["json","yaml","yml","toml","xml","conf","ini","md","txt","log","csv","sh","go","js","py","html","css","env","sql","swift","dockerfile"].contains(suffix) || ["Dockerfile","Makefile",".env",".gitignore"].contains(name) }
    var symbol: String { directory ? "folder" : symlink ? "link" : mime.hasPrefix("image/") ? "photo" : isText ? "doc.text" : "doc" }
    var sizeLabel: String { ByteCountFormatter.string(fromByteCount: size, countStyle: .file) }
}
struct FileSearchSpec: Equatable {
    var path = "/", query = "", hidden = true, recursive = false, sort = "name", descending = false
    func body(page: Int) -> [String: Any] {
        ["path": path, "expand": true, "showHidden": hidden, "page": page, "pageSize": 100, "search": query,
         "containSub": recursive, "sortBy": sort, "sortOrder": descending ? "descending" : "ascending"]
    }
}
struct FileDesk {
    let api: PanelAPI
    func post(_ route: String, _ body: [String: Any] = [:]) async throws -> Any {
        try await api.request("POST", "/api/v2/files" + route, body: body)
    }
    func items(_ spec: FileSearchSpec, page: Int) async throws -> ([PanelFile], Int) {
        guard let data = try await post("/search", spec.body(page: page)) as? [String: Any] else { throw FileDeskError.message("服务器未返回目录信息") }
        let items = try (data["items"] as? [[String: Any]] ?? []).map { try PanelFile($0, in: spec.path) }
        return (items, data["itemTotal"] as? Int ?? items.count)
    }
    func content(_ path: String) async throws -> String {
        guard let data = try await post("/content", ["path":path,"expand":true,"page":1,"pageSize":100,"isDetail":true]) as? [String:Any],
              let s = data["content"] as? String else { throw FileDeskError.message("此文件不能作为文本读取") }
        return s
    }
    func verifyAvailable(_ path: String) async throws {
        guard let exists = try await post("/check", ["path":path,"withInit":false]) as? Bool else { throw FileDeskError.message("无法确认目标文件是否存在") }
        if exists { throw FileDeskError.message("目标已经存在。为避免覆盖，请更换名称或目录。") }
    }
    func shareURL(_ code: String) throws -> URL {
        let endpoint = "/api/v2/files/search"
        guard let url = try api.signedRequest("POST", endpoint).url, var parts = URLComponents(url:url,resolvingAgainstBaseURL:false),
              parts.path.hasSuffix(endpoint), !code.isEmpty else { throw FileDeskError.message("无法生成分享地址") }
        parts.path = String(parts.path.dropLast(endpoint.count)); parts.query = nil; parts.fragment = nil
        guard let base = parts.url else { throw URLError(.badURL) }
        return base.appending(path: "s").appending(component: try FilePaths.leaf(code))
    }
}

