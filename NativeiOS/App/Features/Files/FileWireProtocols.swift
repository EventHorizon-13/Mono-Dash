// SPDX-License-Identifier: GPL-3.0-only
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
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
    static func shellQuote(_ value: String) -> String { "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    static func sumSizes(_ sizes:[Int64])->Int64 {sizes.reduce(0){sum,n in let (v,overflow)=sum.addingReportingOverflow(max(0,n));return overflow ? Int64.max:v}}
    static func parent(_ path: String) -> String {
        let parent = (path as NSString).deletingLastPathComponent
        return parent.isEmpty ? "/" : parent
    }
}
struct PanelFile: Identifiable, Hashable {
    let path: String, name: String, user: String, group: String, mode: String, modified: String, mime: String, linkPath: String
    let directory: Bool, symlink: Bool, special:Bool, size: Int64, favorite: Int, share: String
    var id: String { path }
    init(_ d: [String: Any], in parent: String = "/") throws {
        let raw = d["path"] as? String ?? ""
        name = (d["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (raw as NSString).lastPathComponent
        path = raw.hasPrefix("/") ? try FilePaths.absolute(raw) : try FilePaths.join(parent, name)
        user = d["user"] as? String ?? ""; group = d["group"] as? String ?? ""
        mode = d["mode"] as? String ?? ""; modified = d["modTime"] as? String ?? ""
        mime = d["mimeType"] as? String ?? ""; linkPath = d["linkPath"] as? String ?? ""
        directory = d["isDir"] as? Bool ?? false; symlink = d["isSymlink"] as? Bool ?? false
        let ft=(d["type"] as? String ?? "").lowercased();special=["fifo","pipe","socket","device","char","block","character","blockdevice","chardevice"].contains(ft)
        size = max(0,(d["size"] as? NSNumber)?.int64Value ?? 0)
        favorite = d["favoriteID"] as? Int ?? 0; share = d["shareCode"] as? String ?? ""
    }
    var suffix: String { (name as NSString).pathExtension.lowercased() }
    var isText: Bool { !directory && !special && !isImage && (mime.hasPrefix("text/") || ["json","yaml","yml","toml","xml","conf","ini","md","txt","log","csv","sh","go","js","py","html","css","env","sql","swift","dockerfile","php"].contains(suffix) || ["dockerfile","makefile","authorized_keys"].contains(name.lowercased()) || name.hasPrefix(".")) }
    var isImage: Bool { !directory && !special && (mime.hasPrefix("image/") || ["jpg","jpeg","png","gif","webp","bmp","svg","ico"].contains(suffix)) }
    var symbol: String { directory ? "folder" : special ? "hifispeaker" : symlink ? "link" : isImage ? "photo" : isText ? "doc.text" : "doc" }
    var sizeLabel: String { ByteCountFormatter.string(fromByteCount: size, countStyle: .file) }
}
struct FileSearchSpec: Equatable {
    var path = "/", query = "", hidden = true, recursive = false, sort = "name", descending = false
    func body(page: Int) -> [String: Any] {
        ["path": path, "expand": true, "showHidden": hidden, "page": page, "pageSize": 100, "search": query,
         "containSub": recursive && !query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, "sortBy": sort, "sortOrder": descending ? "descending" : "ascending"]
    }
}

enum FileTransferWire {
    static let singleLimit = 10 * 1024 * 1024, chunkSize = 5 * 1024 * 1024
    static func multipart(_ bytes: Data, name: String, directory: String, index: Int, chunks: Int, chunked: Bool, boundary: String, overwrite:Bool=false) throws -> Data {
        let name = try FilePaths.leaf(name)
        var data = Data()
        func line(_ s: String) { data.append(Data((s + "\r\n").utf8)) }
        var fields = [("path",directory),("overwrite",overwrite ? "true":"false")]
        if chunked { fields += [("filename",name),("chunkIndex","\(index)"),("chunkCount","\(chunks)")] }
        for (key, value) in fields {
            line("--" + boundary); line("Content-Disposition: form-data; name=\"\(key)\""); line(""); line(value)
        }
        let safe = name.replacingOccurrences(of:"\\",with:"\\\\").replacingOccurrences(of:"\"",with:"\\\"")
        line("--" + boundary); line("Content-Disposition: form-data; name=\"\(chunked ? "chunk" : "file")\"; filename=\"\(safe)\"")
        line("Content-Type: application/octet-stream"); line(""); data.append(bytes); line(""); line("--" + boundary + "--")
        return data
    }
    static func validate(_ response: URLResponse, uploadJSON: Data? = nil) throws {
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else { throw FileDeskError.message("服务器返回 HTTP \(http.statusCode)") }
        if let data = uploadJSON {
            guard let value = try JSONSerialization.jsonObject(with:data) as? [String:Any], let code = value["code"] as? Int else {
                throw FileDeskError.message("服务器没有确认上传成功")
            }
            if code != 200 { throw FileDeskError.message(value["message"] as? String ?? "上传出错（\(code)）") }
        }
    }
}

enum PanelTerminalTarget: Hashable {
    case host, hostDirectory(path:String), container(id:String,user:String,command:String), database(type:String,name:String)
    var title:String {
        switch self {case .host:return "主机终端";case .hostDirectory(let path):return path;case let .container(id,_,_):return id;case let .database(_,name):return name}
    }
    var routes:[String] {switch self {case .host,.hostDirectory: return ["/api/v2/hosts/terminal/local","/api/v2/hosts/terminal"];default:return ["/api/v2/hosts/terminal/container","/api/v2/containers/exec"]}}
    func query(cols:Int,rows:Int)->[String:String] {
        var q=["cols":String(max(2,cols)),"rows":String(max(2,rows)),"operateNode":"local"]
        switch self {
        case .host:q.merge(["source":"host","containerid":"","user":"root","command":"/bin/bash"]){_,n in n}
        case let .hostDirectory(path):q.merge(["source":"host","containerid":"","user":"root","command":"clear && cd "+FilePaths.shellQuote(path)]){_,n in n}
        case let .container(id,user,command):q.merge(["source":"container","containerid":id,"user":user,"command":command]){_,n in n}
        case let .database(type,name):
            if type.lowercased().contains("redis"){q.merge(["source":type,"name":name,"from":"local"]){_,n in n}}
            else {q.merge(["source":"database","databaseType":type,"database":name]){_,n in n}}
        };return q
    }
}
enum PanelPTY {
    static func command(_ input:Data)->[String:Any]{["type":"cmd","data":input.base64EncodedString()]}
    static func resize(cols:Int,rows:Int)->[String:Any] {["type":"resize","cols":max(2,cols),"rows":max(2,rows)]}
    static func output(_ data:Data)->Data? {
        // Preserve byte boundaries: a split UTF-8 glyph/ANSI sequence is reassembled by SwiftTerm.
        guard let d=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any] else{return data}
        guard d["type"] as? String == "cmd",let encoded=d["data"] as? String else{return nil};return Data(base64Encoded:encoded)
    }
    static func webSocketRequest(_ request:URLRequest)throws->URLRequest {
        guard let url=request.url,var c=URLComponents(url:url,resolvingAgainstBaseURL:false),["https","http"].contains(c.scheme) else{throw URLError(.badURL)}
        c.scheme=c.scheme == "https" ? "wss":"ws";var req=request;req.url=c.url;req.setValue("local",forHTTPHeaderField:"CurrentNode");return req
    }
}

struct RemoteProgress {
    let name:String,total:Int64,written:Int64,ratio:Double
    init(_ d:[String:Any]){
        name=d["name"] as? String ?? ""
        total=(d["total"] as? NSNumber)?.int64Value ?? 0
        written=(d["written"] as? NSNumber)?.int64Value ?? 0
        let percent=(d["percent"] as? NSNumber)?.doubleValue
        ratio=min(1,max(0,percent.map{$0/100} ?? (total>0 ? Double(written)/Double(total):0)))
    }
}
