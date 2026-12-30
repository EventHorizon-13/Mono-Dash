// SPDX-License-Identifier: GPL-3.0-only
import Foundation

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
        guard let data = try await post("/content", ["path":path,"expand":true,"page":1,"pageSize":100,"isDetail":false]) as? [String:Any],
              let s = data["content"] as? String, !s.contains("\0"), data["isDir"] as? Bool != true else { throw FileDeskError.message("此文件不能作为文本读取") }
        if let size=(data["size"] as? NSNumber)?.int64Value, size != Int64(s.utf8.count) {throw FileDeskError.message("服务器返回的内容与文件字节大小不一致，未打开编辑器，以避免保存时破坏文件。")}
        return s
    }
    func exists(_ path:String) async throws -> Bool {
        guard let result = try await post("/check", ["path":path,"withInit":false]) as? Bool else {throw FileDeskError.message("无法确认目标文件是否存在")}
        return result
    }
    func verifyAvailable(_ path: String) async throws {
        if try await exists(path) { throw FileDeskError.message("目标已经存在。为避免覆盖，请更换名称或目录。") }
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
