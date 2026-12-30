// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CryptoKit

enum PanelAPIError: LocalizedError {
    case invalidURL, invalidResponse, redirect, http(Int,String), business(Int,String)
    var status: Int? { if case let .http(n,_) = self { return n }; return nil }
    var errorDescription: String? {
        switch self {
        case .invalidURL: return String(localized:"面板地址不正确。请输入完整的 http(s) 地址。")
        case .invalidResponse: return String(localized:"响应不是有效的 1Panel v2 数据。请确认地址、API 权限和版本。")
        case .redirect: return String(localized:"面板发生重定向。请直接填写最终地址，以免泄露凭证。")
        case let .http(code,_): return "HTTP \(code) · \(HTTPURLResponse.localizedString(forStatusCode: code))"
        case let .business(code, msg): return "1Panel \(code)" + (msg.isEmpty ? "" : " · \(msg)")
        }
    }
}

struct PanelServer: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    var baseURL: URL
    init(id: UUID = UUID(), name: String, baseURL: URL) {
        self.id = id; self.name = name; self.baseURL = baseURL
    }
}

// Never replay signed requests against the redirect target, including WebSocket upgrades.
private final class NoCredentialRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class PanelAPI {
    let server: PanelServer
    let session: URLSession
    private let secret: String
    private let now: () -> Date

    init(server: PanelServer, key: String, configuration: URLSessionConfiguration = .ephemeral, now: @escaping () -> Date = Date.init) {
        self.server = server; secret = key; self.now = now
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil; configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil; configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForRequest = TimeInterval(min(300,max(5,UserDefaults.standard.object(forKey:"mono.timeout") as? Int ?? 60)))
        session = URLSession(configuration: configuration, delegate: NoCredentialRedirect(), delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }

    static func endpoint(_ input: String) throws -> URL {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var c = URLComponents(string:value), let scheme = c.scheme?.lowercased(), ["http","https"].contains(scheme),
              let host = c.host, !host.isEmpty, c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
              !value.contains("\\"), !value.contains(where: \.isWhitespace), c.port.map({(1...65535).contains($0)}) ?? true else { throw PanelAPIError.invalidURL }
        c.scheme = scheme; while c.percentEncodedPath.hasSuffix("/") { c.percentEncodedPath.removeLast() }
        guard let url = c.url else { throw PanelAPIError.invalidURL }; return url
    }

    static func token(key: String, epoch: Int64) -> String {
        // The existing 1Panel v2 API credential format; CryptoKit supplies the legacy digest.
        Insecure.MD5.hash(data: Data("1panel\(key)\(epoch)".utf8)).map { String(format:"%02x",$0) }.joined()
    }
    func signedRequest(_ method: String, _ path: String, query: [String:String] = [:]) throws -> URLRequest {
        let base = try Self.endpoint(server.baseURL.absoluteString)
        guard path.hasPrefix("/api/"), !path.contains("?"), !path.contains("#"), !path.contains("\\"),
              !path.split(separator:"/").contains(where:{ s in let p = String(s).removingPercentEncoding ?? ""; return p == ".." || p == "." || p.contains("/") || p.contains("\\") }),
              var c = URLComponents(url:base,resolvingAgainstBaseURL:false) else { throw PanelAPIError.invalidURL }
        // Routes are pre-escaped where necessary. Reject bad encodings before assigning percentEncodedPath.
        guard let encoded = URL(string:"https://example.invalid" + path)?.percentEncodedPathForPanel,
              !encoded.isEmpty else { throw PanelAPIError.invalidURL }
        c.percentEncodedPath += encoded
        c.queryItems = query.isEmpty ? nil : query.sorted { $0.key < $1.key }.map { URLQueryItem(name:$0.key,value:$0.value) }
        // '+' in query values must not become a space in form-style parsers.
        if let q = c.percentEncodedQuery { c.percentEncodedQuery = q.replacingOccurrences(of:"+",with:"%2B") }
        guard let url = c.url else { throw PanelAPIError.invalidURL }
        var req = URLRequest(url:url); req.httpMethod = method.uppercased()
        for (key, value) in try NativeRequestPrefs.headers() { req.setValue(value,forHTTPHeaderField:key) }
        let epoch = Int64(now().timeIntervalSince1970)
        req.setValue(Self.token(key:secret,epoch:epoch),forHTTPHeaderField:"1Panel-Token")
        req.setValue(String(epoch),forHTTPHeaderField:"1Panel-Timestamp")
        req.setValue("Mono-Dash/1.1.7 (iOS Native)",forHTTPHeaderField:"User-Agent")
        req.setValue(Locale.preferredLanguages.first ?? "en",forHTTPHeaderField:"Accept-Language")
        req.setValue("application/json",forHTTPHeaderField:"Accept")
        return req
    }
    func request(_ method:String, _ path:String, body:[String:Any]? = nil, query:[String:String] = [:]) async throws -> Any {
        try await requestJSON(method,path,body:body,query:query)
    }
    func requestJSON(_ method:String,_ path:String, body:Any? = nil,query:[String:String] = [:]) async throws -> Any {
        var req = try signedRequest(method,path,query:query)
        if let body { req.setValue("application/json",forHTTPHeaderField:"Content-Type"); req.httpBody = try JSONSerialization.data(withJSONObject:body) }
        let (data,response) = try await session.data(for:req)
        guard let http = response as? HTTPURLResponse else { throw PanelAPIError.invalidResponse }
        if (300..<400).contains(http.statusCode) { throw PanelAPIError.redirect }
        guard (200..<300).contains(http.statusCode) else { throw PanelAPIError.http(http.statusCode,"") }
        let obj = try? JSONSerialization.jsonObject(with:data)
        guard let envelope = obj as? [String:Any], let raw = envelope["code"], let code = Int(String(describing:raw)) else { throw PanelAPIError.invalidResponse }
        guard code == 200 else {
            let message = String((envelope["message"] as? String ?? "").prefix(300)).replacingOccurrences(of:secret,with:"•••")
            throw PanelAPIError.business(code,message)
        }
        return envelope["data"] ?? NSNull()
    }
}
private extension URL { var percentEncodedPathForPanel: String? { URLComponents(url:self,resolvingAgainstBaseURL:false)?.percentEncodedPath } }
