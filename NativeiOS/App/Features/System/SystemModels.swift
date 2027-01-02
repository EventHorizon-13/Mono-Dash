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
    static func validateSave(_ type:String,_ fields:[String:String])throws{
        let get:(String)->String={fields[$0,default:""].trimmingCharacters(in:.whitespacesAndNewlines)}
        guard !get("name").isEmpty else{throw SysError.invalid("请填写备份账号名称。")}
        if ["OneDrive","GoogleDrive","ALIYUN"].contains(type){
            guard !get("refresh_token").isEmpty else{throw SysError.invalid("请填写刷新令牌。")}
        }else if type != "LOCAL"{
            guard !get("accessKey").isEmpty,!(fields["credential"] ?? "").isEmpty else{throw SysError.invalid("请填写访问账号和凭据。")}
        }
    }
    static func payload(_ type:String,_ fields:[String:String],_ original:SysObject)throws->SysObject{
        func get(_ k:String)->String{fields[k,default:""]}
        var vars=object(original["varsJson"] ?? original["vars"])
        switch type {
        case "SFTP":
            guard let p=Int(get("port")),(1...65535).contains(p) else{throw SysError.invalid("SFTP 端口应为 1–65535。")};vars["address"]=get("address").trimmingCharacters(in:.whitespacesAndNewlines);vars["port"]=p;vars["authMode"]=get("authMode")
            if get("authMode")=="key"{vars["passPhrase"]=get("passPhrase")}else{vars.removeValue(forKey:"passPhrase")}
        case "WebDAV":vars["address"]=get("address").trimmingCharacters(in:.whitespacesAndNewlines)
        case "KODO":vars["domain"]=get("domain").trimmingCharacters(in:.whitespacesAndNewlines)
        case "GoogleDrive","OneDrive":vars["refresh_token"]=get("refresh_token").trimmingCharacters(in:.whitespacesAndNewlines);vars["isCN"]=get("isCN")
        case "ALIYUN":vars["refresh_token"]=get("refresh_token").trimmingCharacters(in:.whitespacesAndNewlines);vars["drive_id"]=get("drive_id").trimmingCharacters(in:.whitespacesAndNewlines)
        case "UPYUN","LOCAL":break
        default:vars["endpoint"]=get("endpoint").trimmingCharacters(in:.whitespacesAndNewlines);if get("region").isEmpty{vars.removeValue(forKey:"region")}else{vars["region"]=get("region")}
        }
        guard let json=String(data:try JSONSerialization.data(withJSONObject:vars),encoding:.utf8) else{throw SysError.shape}
        var result:SysObject=["name":get("name").trimmingCharacters(in:.whitespacesAndNewlines),"type":type,"bucket":get("bucket").trimmingCharacters(in:.whitespacesAndNewlines),"backupPath":get("backupPath").trimmingCharacters(in:.whitespacesAndNewlines),"accessKey":encode(get("accessKey").trimmingCharacters(in:.whitespacesAndNewlines)),"credential":encode(get("credential")),"vars":json]
        if let id=sysInt(original["id"]){result["id"]=id}
        return result
    }
}
struct SysTreeLeaf:Identifiable{
    var id:String;var label:String;var depth:Int;var disabled:Bool;var selected:Bool; var size:Any?
}
enum SysTree {
    static func toggle(_ id:String,on:Bool,in roots:[SysObject],checked:Set<String>)->Set<String>{
        var result=checked
        func visit(_ list:[SysObject],_ inherited:Bool,_ depth:Int){
            guard depth<40 else{return}
            for node in list {let key=sysText(node["id"],"");let affected=inherited || key==id
                if affected,!key.isEmpty,node["isDisable"] as? Bool != true{if on{result.insert(key)}else{result.remove(key)}}
                visit(node["children"] as? [SysObject] ?? [],affected,depth+1)
            }
        }
        visit(roots,false,0);return result
    }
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

enum SysPanelSettings {
    static func validEntrance(_ value:String)->Bool{
        (5...116).contains(value.count) && value.utf8.allSatisfy{(48...57).contains($0)||(65...90).contains($0)||(97...122).contains($0)}
    }
}

enum SysSchedule {
    static let modes=["自定义","每天","每周","每月","每小时","每隔 N 天","每隔 N 小时","每隔 N 分钟"]
    static func expression(_ mode:String,_ d:[String:String])throws->String{
        func number(_ key:String,_ range:ClosedRange<Int>)throws->Int {
            guard let n=Int(d[key,default:""]),range.contains(n) else{throw SysError.invalid("计划时间设置无效。")};return n
        }
        if mode=="自定义"{let x=d["spec",default:""].trimmingCharacters(in:.whitespacesAndNewlines);guard !x.isEmpty else{throw SysError.invalid("计划表达式不能为空。")};return x}
        if mode=="每隔 N 分钟"{return "@every \(try number("interval",1...60))m"}
        let m=try number("minute",0...59)
        if mode=="每小时"{return "\(m) * * * *"}
        if mode=="每隔 N 小时"{return "\(m) */\(try number("interval",1...24)) * * *"}
        let h=try number("hour",0...23)
        switch mode{
        case "每天":return "\(m) \(h) * * *"
        case "每周":return "\(m) \(h) * * \(try number("weekday",0...6))"
        case "每月":return "\(m) \(h) \(try number("day",1...31)) * *"
        case "每隔 N 天":return "\(m) \(h) */\(try number("day",1...31)) * *"
        default:throw SysError.invalid("计划周期未知。")
        }
    }
    static func read(_ expression:String,custom:Bool)->(String,[String:String]){
        var d=["spec":expression,"hour":"2","minute":"0","day":"1","weekday":"1","interval":"1"]
        guard !custom else{return ("自定义",d)}
        let p=expression.split(separator:" ").map(String.init)
        if p.count==2,p[0]=="@every",p[1].hasSuffix("m"),let n=Int(p[1].dropLast()),(1...60).contains(n){d["interval"]=String(n);return ("每隔 N 分钟",d)}
        guard p.count==5,p[3]=="*",let m=Int(p[0]),(0...59).contains(m) else{return ("自定义",d)}
        d["minute"]=String(m)
        if p[2]=="*",p[4]=="*" {
            if p[1]=="*"{return ("每小时",d)}
            if p[1].hasPrefix("*/"),let h=Int(p[1].dropFirst(2)),(1...24).contains(h){d["interval"]=String(h);return ("每隔 N 小时",d)}
        }
        guard let h=Int(p[1]),(0...23).contains(h) else{return ("自定义",d)}
        d["hour"]=String(h)
        if p[2]=="*",p[4]=="*"{return ("每天",d)}
        if p[2]=="*",let w=Int(p[4]),(0...6).contains(w){d["weekday"]=String(w);return ("每周",d)}
        if p[4]=="*",let day=Int(p[2]),(1...31).contains(day){d["day"]=String(day);return ("每月",d)}
        if p[4]=="*",p[2].hasPrefix("*/"),let day=Int(p[2].dropFirst(2)),(1...31).contains(day){d["day"]=String(day);return ("每隔 N 天",d)}
        return ("自定义",d)
    }
}

/// Some panels put a serialized host record in virtualizationSystem.
/// Read the two presentation fields only. Never stringify a whole host object.
enum PanelHostFields {
    static func virtualization(_ base: SysObject) -> String? {
        func scalar(_ text: String) -> String? {
            let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.utf8.count <= 64,
                  !["none","null","n/a","unknown","-","—"].contains(name.lowercased()),
                  UUID(uuidString: name) == nil,
                  name.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics
                      .union(CharacterSet(charactersIn: " ._()/+-")).contains($0) }) else { return nil }
            switch name.lowercased() {
            case "kvm","lxc","qemu","wsl","xen": return name.uppercased()
            case "vmware": return "VMware"
            case "docker": return "Docker"
            default: return name
            }
        }
        var raw: Any? = base["virtualizationSystem"]
        var role = base["virtualizationRole"] as? String
        var kind: String?
        for _ in 0..<4 {
            if let object = raw as? SysObject {
                raw = object["virtualizationSystem"]
                if let value = object["virtualizationRole"] as? String, !value.isEmpty { role = value }
                continue
            }
            guard let text = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty, text.utf8.count <= 65_536 else { break }
            if text.hasPrefix("{") || text.hasPrefix("\"") {
                raw = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)
                continue
            }
            kind = scalar(text)
            break
        }
        let roleText: String?
        switch role?.lowercased() {
        case "host": roleText = NSLocalizedString("宿主机", comment: "")
        case "guest": roleText = NSLocalizedString("客户机", comment: "")
        default: roleText = nil
        }
        let result = [kind, roleText].compactMap { $0 }.joined(separator: " · ")
        return result.isEmpty ? nil : result
    }

    static func normalized(_ base: SysObject) -> SysObject {
        var copy = base
        if base["virtualizationSystem"] != nil || base["virtualizationRole"] != nil {
            copy["virtualizationSystem"] = virtualization(base) ?? "—"
        }
        if let proxy = base["systemProxy"] as? String, proxy.lowercased() == "noproxy" {
            copy["systemProxy"] = NSLocalizedString("未使用代理", comment: "")
        }
        return copy
    }
}

enum MonitorValues {
    static func ratio(_ raw: Any?, used: Any?, total: Any?) -> Double? {
        if let count = sysNum(total), count <= 0 { return nil }
        if let value = sysNum(raw), value >= 0 { return value }
        guard let a = sysNum(used), let b = sysNum(total), a >= 0, b > 0 else { return nil }
        let value = a / b * 100
        return value.isFinite ? value : nil
    }
    static func memory(_ obj: SysObject, swap: Bool = false) -> Double? {
        let name = swap ? "swapMemory" : "memory"
        return ratio(obj[name + "UsedPercent"], used: obj[name + "Used"], total: obj[name + "Total"])
    }
    static func disk(_ item: SysObject?) -> Double? {
        ratio(item?["usedPercent"], used: item?["used"], total: item?["total"])
    }
}
