// SPDX-License-Identifier: GPL-3.0-only
import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
typealias OpMap = [String:Any]
func opString(_ any: Any?) -> String {
    switch any {
    case let string as String: return string
    case let number as NSNumber: return number.stringValue
    case let strings as [String]: return strings.joined(separator: ", ")
    default: return ""
    }
}
func opMap(_ x: Any?) -> OpMap { x as? OpMap ?? [:] }
func opItems(_ x: Any) throws -> [OpMap] {
    if let list = x as? [OpMap] { return list }
    if let map = x as? OpMap {
        if let list = map["items"] as? [OpMap] { return list }
        if map["items"] is NSNull, (map["total"] as? Int ?? 0) == 0 { return [] }
    }
    throw OpError("面板返回了无法识别的列表。")
}
struct OpError: LocalizedError { let message: String; init(_ s: String){ message=s }; var errorDescription: String? { message } }
func opNeed(_ condition: Bool, _ message: String) throws { if !condition { throw OpError(message) } }
func opText(_ map: OpMap,_ k:String,_ fallback:String = "") -> String { let s = opString(map[k]); return s.isEmpty ? fallback : s }
func opNumber(_ map:OpMap,_ k:String)->Int { Int(opText(map,k)) ?? 0 }
func opBool(_ map:OpMap,_ k:String)->Bool { (map[k] as? Bool) ?? (["1","true","yes"].contains(opText(map,k).lowercased())) }
func opLines(_ map:OpMap,_ k:String)->[String] { (map[k] as? [String]) ?? opText(map,k).components(separatedBy:.newlines).map{$0.trimmingCharacters(in:.whitespaces)}.filter{!$0.isEmpty} }
func opBytes(_ any:Any?)->String { guard let n = Int64(opString(any)) else { return opString(any) };return ByteCountFormatter.string(fromByteCount:n,countStyle:.binary) }
func opTid()->String {UUID().uuidString.lowercased()}
func opDump(_ any:Any)->String {if let s=any as? String{return s};guard JSONSerialization.isValidJSONObject(any),let d=try? JSONSerialization.data(withJSONObject:any,options:[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]) else{return opString(any)};return String(decoding:d,as:UTF8.self)}
func opValue(_ map:OpMap,_ k:String) -> String { guard let v=map[k], !(v is NSNull) else{return ""};return v is OpMap || v is [OpMap] ? opDump(v) : opString(v) }
func opHref(_ component:String)throws->String {guard !component.isEmpty,component != ".",component != "..",let s=component.addingPercentEncoding(withAllowedCharacters:.alphanumerics.union(CharacterSet(charactersIn:"-._~"))) else{throw OpError("无效的资源标识")};return s}

enum OpFirewallRules {
 static func scope(_ p:String,_ f:String,_ chain:String="1PANEL_BASIC")throws->OpMap{if ["iptables","nftables"].contains(p){return ["provider":p,"family":f,"table":"filter","chain":chain,"direction":"input"]};if p=="firewalld"{return ["provider":p,"family":f,"zone":"public","direction":"input"]};if p=="ufw"{return ["provider":p,"family":f,"chain":"incoming","direction":"input"]};throw OpError("不支持的防火墙后端：\(p)")}
 static func scopes(_ p:String)throws->[OpMap]{if ["iptables","nftables"].contains(p){return try ["ipv4","ipv6"].flatMap{f in try ["1PANEL_BASIC_BEFORE","1PANEL_BASIC","1PANEL_BASIC_AFTER"].map{try scope(p,f,$0)}}};return [try scope(p,"inet")]}
 static func ports(_ s:String)throws->String{if s.isEmpty{return ""};let a=s.replacingOccurrences(of:":",with:"-").components(separatedBy:"-");let n=a.compactMap(Int.init);try opNeed(!n.isEmpty && a.count<=2 && n.count==a.count && n.allSatisfy{(1...65535).contains($0)} && n[0]<=(n.last ?? 0),"端口应为 1–65535 内的端口或范围。");return n.map(String.init).joined(separator:"-")}
 static func family(_ s:String)throws->String{let a=s.components(separatedBy:"/");var v6addr=in6_addr(),v4addr=in_addr();let host=a[0];let v6=host.withCString{inet_pton(AF_INET6,$0,&v6addr)}==1;let v4=host.withCString{inet_pton(AF_INET,$0,&v4addr)}==1;try opNeed((v6 || v4) && a.count<=2,"请输入有效的 IP 或 CIDR。");if a.count==2{guard let n=Int(a[1]),(0...(v6 ? 128:32)).contains(n) else{throw OpError("CIDR 前缀长度无效。")}};return v6 ? "ipv6":"ipv4"}
 static func expand(_ v:OpMap,_ p:String)throws->[OpMap] {
   let address=opText(v,"sourceAddress").trimmingCharacters(in:.whitespaces),portText=opText(v,"destinationPort").trimmingCharacters(in:.whitespaces)
   try opNeed(!address.isEmpty || !portText.isEmpty,"至少指定来源地址或目标端口。")
   func split(_ s:String)throws->[String]{if s.isEmpty{return [""]};let a=s.components(separatedBy:",").map{$0.trimmingCharacters(in:.whitespaces)};try opNeed(a.count<=500 && !a.contains(""),"列表存在空项或超过 500 项。");return a}
   let addresses=try split(address),ports=try split(portText).map{try Self.ports($0)}
   let action=opText(v,"action","accept"),proto=opText(v,"protocol","tcp");try opNeed(["accept","drop","reject"].contains(action) && ["tcp","udp","all","tcp/udp"].contains(proto),"不支持的动作或协议")
   let protocols=proto=="tcp/udp" ? (p=="ufw" && ports.count==1 && !ports[0].isEmpty && !ports[0].contains("-") ? ["all"]:["tcp","udp"]) : [proto];try opNeed(addresses.count * ports.count * protocols.count <= 500,"一次最多导入 500 条。")
   var result=[OpMap]();for a in addresses{let f = try a.isEmpty ? (p=="firewalld" ? "inet":opText(v,"family","ipv4")) : family(a);for port in ports{for proto in protocols{result.append(["scope":try scope(p,f),"protocol":proto,"sourceAddress":a,"destinationPort":port,"action":action,"description":opText(v,"description")])}}};return result
 }
}
struct OpRuleCapabilities {
 let row:OpMap
 var rule:OpMap{opMap(row["rule"])};var scope:OpMap{opMap(rule["scope"])};var desired:OpMap{opMap(row["desired"])};var observed:OpMap{opMap(row["observed"])}
 var uuid:String{opText(desired,"uuid")};var state:String{opText(row,"state")}
 var protected:Bool{opBool(desired,"protected") || opBool(observed,"protected") || state=="protected"}
 var direct:Bool{["iptables","nftables"].contains(opText(scope,"provider"))}
 var preset:Bool{direct && ["1PANEL_BASIC_BEFORE","1PANEL_BASIC_AFTER"].contains(opText(scope,"chain"))}
 var managed:Bool{!uuid.isEmpty && ["created","adopted"].contains(opText(desired,"origin")) && !protected}
 var edit:Bool{managed && !preset && !opBool(desired,"expanded") && state != "drifted"}
 var delete:Bool{managed && !preset && (state != "drifted" || opText(row,"match")=="missing" && observed.isEmpty)}
 var deleteBefore:Bool{direct && opText(scope,"chain")=="1PANEL_BASIC_BEFORE" && desired.isEmpty && !protected && opText(observed,"parseStatus")=="supported" && !opText(observed,"instanceKey").isEmpty}
 var adopt:Bool{state=="external" && opText(observed,"parseStatus")=="supported" && !preset && !protected && (opText(scope,"provider")=="nftables" ? !opText(observed,"instanceKey").isEmpty : !opMap(observed["rule"]).isEmpty)}
}
