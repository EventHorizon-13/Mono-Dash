// SPDX-License-Identifier: GPL-3.0-only
import Foundation

typealias SysObject = [String:Any]
func sysText(_ v: Any?, _ fallback: String = "—") -> String {
    guard let v, !(v is NSNull) else { return fallback }
    if let s = v as? String { return s.isEmpty ? fallback : s }
    if let n = v as? NSNumber { return n.stringValue }
    if let a = v as? [String] { return a.isEmpty ? fallback : a.joined(separator: ", ") }
    return fallback
}
func sysNum(_ v: Any?) -> Double? {
    if let n = v as? NSNumber, n.doubleValue.isFinite { return n.doubleValue }
    guard let s = v as? String, let n = Double(s.trimmingCharacters(in: CharacterSet(charactersIn:" %"))), n.isFinite else { return nil }
    return n
}
func sysInt(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue ?? (v as? String).flatMap(Int.init) }
func sysBytes(_ v: Any?) -> String {
    guard let n = sysNum(v), n >= 0, n < Double(Int64.max) else { return sysText(v) }
    return ByteCountFormatter.string(fromByteCount: Int64(n), countStyle:.binary)
}
func sysObj(_ v:Any) throws -> SysObject {
    guard let o = v as? SysObject else { throw SysError.shape }; return o
}
enum SysError: LocalizedError {
    case shape, invalid(String)
    var errorDescription:String? { switch self { case .shape: return "服务器返回的数据格式不符合当前面板接口"; case .invalid(let s): return s } }
}
func sysRows(_ v:Any) throws -> [SysObject] {
    if let a = v as? [SysObject] { return a }
    let d = try sysObj(v)
    if let a = d["items"] as? [SysObject] { return a }; if d["items"] is NSNull || sysInt(d["total"]) == 0 { return [] }
    throw SysError.shape
}
enum SysAccount {
    static let types=["SFTP","OSS","COS","S3","MINIO","KODO","UPYUN","WebDAV","OneDrive","GoogleDrive","ALIYUN","LOCAL"]
    static func object(_ value:Any?)->SysObject {
        if let v=value as? SysObject{return v};if let s=value as? String, let o=(try? JSONSerialization.jsonObject(with:Data(s.utf8))) as? SysObject{return o};return [:]
    }
    static func encode(_ v:String)->String {Data(v.utf8).base64EncodedString()}
    static func payload(_ type:String,_ fields:[String:String],_ original:SysObject)throws->SysObject{
        func get(_ k:String)->String{fields[k,default:""]}
        var vars=object(original["vars"])
        switch type {
        case "SFTP":
            guard let p=Int(get("port")),(1...65535).contains(p) else{throw SysError.invalid("SFTP 端口应为 1–65535。")};vars["address"]=get("address");vars["port"]=p;vars["authMode"]=get("authMode")
            if get("authMode")=="key"{vars["passPhrase"]=get("passPhrase")}else{vars.removeValue(forKey:"passPhrase")}
        case "WebDAV":vars["address"]=get("address")
        case "KODO":vars["domain"]=get("domain")
        case "GoogleDrive","OneDrive":vars["refresh_token"]=get("refresh_token");vars["isCN"]=get("isCN")
        case "ALIYUN":vars["refresh_token"]=get("refresh_token");vars["drive_id"]=get("drive_id")
        case "UPYUN","LOCAL":break
        default:vars["endpoint"]=get("endpoint");vars["region"]=get("region")
        }
        guard let json=String(data:try JSONSerialization.data(withJSONObject:vars),encoding:.utf8) else{throw SysError.shape}
        var result:SysObject=["name":get("name").trimmingCharacters(in:.whitespacesAndNewlines),"type":type,"bucket":get("bucket"),"backupPath":get("backupPath"),"accessKey":encode(get("accessKey")),"credential":encode(get("credential")),"vars":json]
        if let id=sysInt(original["id"]){result["id"]=id}
        return result
    }
}
struct SysTreeLeaf:Identifiable{
    var id:String;var label:String;var depth:Int;var disabled:Bool;var selected:Bool; var size:Any?
}
enum SysTree {
    static func flatten(_ roots:[SysObject],depth:Int=0)->[SysTreeLeaf]{
        guard depth<40 else{return []}
        return roots.flatMap{ item->[SysTreeLeaf] in
            let id=sysText(item["id"],""); let children=flatten(item["children"] as? [SysObject] ?? [],depth:depth+1)
            guard !id.isEmpty else{return children}
            return [SysTreeLeaf(id:id,label:sysText(item["label"],sysText(item["name"],id)),depth:depth,disabled:item["isDisable"] as? Bool == true,selected:item["isCheck"] as? Bool == true,size:item["size"])]+children
        }
    }
    static func apply(_ roots:[SysObject],_ checked:Set<String>,depth:Int=0)->[SysObject]{
        guard depth<40 else{return roots}
        return roots.map{ item in var out=item
            if item["isDisable"] as? Bool != true,let id=item["id"] as? String {out["isCheck"]=checked.contains(id)}
            if let children=item["children"] as? [SysObject]{out["children"]=apply(children,checked,depth:depth+1)}
            return out
        }
    }
}
enum SysJob {
    static let types=["app","website","database","directory","log","cutWebsiteLog","snapshot","ntp","clean","syncIpGroup","cleanLog","shell","curl"]
    static let titles=["app":"应用备份","website":"网站备份","database":"数据库备份","directory":"目录或文件备份","log":"日志备份","cutWebsiteLog":"轮转网站日志","snapshot":"快照","ntp":"同步时间","clean":"清理缓存","syncIpGroup":"同步 IP 组","cleanLog":"清理日志","shell":"主机脚本","curl":"访问 URL"]
    static let backup=["app","website","database","directory","log","snapshot"]
    static let fields=["groupID","executor","scriptMode","script","command","containerName","user","scriptID","appID","website","exclusionRules","dbType","dbName","url","isDir","sourceDir","sourceAccountIDs","downloadAccountID","retainCopies","retryTimes","timeout","ignoreErr","secret","args","snapshotRule","scopes"]
    static func parseIDs(_ s:String)->[Int]{s.split(separator:",").compactMap{Int($0.trimmingCharacters(in:.whitespacesAndNewlines))}.filter{$0>0}}
}

enum SysCounters {
    static func rate(previous:Any?,current:Any?,seconds:Double)->Double?{
        guard seconds.isFinite,seconds>0,let a=sysNum(previous),let b=sysNum(current),a>=0,b>=a else{return nil}
        return (b-a)/seconds
    }
}
