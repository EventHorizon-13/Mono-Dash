// SPDX-License-Identifier: GPL-3.0-only
import Foundation

#if canImport(Darwin)
  import Darwin
#else
  import Glibc
#endif
typealias OpMap = [String: Any]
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
struct OpError: LocalizedError {
  let message: String
  init(_ s: String) { message = s }
  var errorDescription: String? { message }
}
func opNeed(_ condition: Bool, _ message: String) throws {
  if !condition { throw OpError(message) }
}
func opText(_ map: OpMap, _ k: String, _ fallback: String = "") -> String {
  let s = opString(map[k])
  return s.isEmpty ? fallback : s
}
func opNumber(_ map: OpMap, _ k: String) -> Int { Int(opText(map, k)) ?? 0 }
func opBool(_ map: OpMap, _ k: String) -> Bool {
  (map[k] as? Bool) ?? (["1", "true", "yes"].contains(opText(map, k).lowercased()))
}
func opLines(_ map: OpMap, _ k: String) -> [String] {
  (map[k] as? [String])
    ?? opText(map, k).components(separatedBy: .newlines).map {
      $0.trimmingCharacters(in: .whitespaces)
    }.filter { !$0.isEmpty }
}
func opBytes(_ any: Any?) -> String {
  guard let n = Int64(opString(any)) else { return opString(any) }
  return ByteCountFormatter.string(fromByteCount: n, countStyle: .binary)
}
func opTid() -> String { UUID().uuidString.lowercased() }
func opDump(_ any: Any) -> String {
  if let s = any as? String { return s }
  guard JSONSerialization.isValidJSONObject(any),
    let d = try? JSONSerialization.data(
      withJSONObject: any, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
  else { return opString(any) }
  return String(decoding: d, as: UTF8.self)
}
func opValue(_ map: OpMap, _ k: String) -> String {
  guard let v = map[k], !(v is NSNull) else { return "" }
  return v is OpMap || v is [OpMap] ? opDump(v) : opString(v)
}
func opHref(_ component: String) throws -> String {
  guard !component.isEmpty, component != ".", component != "..",
    let s = component.addingPercentEncoding(
      withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~")))
  else { throw OpError("无效的资源标识") }
  return s
}

enum OpFirewallRules {
  static func scope(_ p: String, _ f: String, _ chain: String = "1PANEL_BASIC") throws -> OpMap {
    if ["iptables", "nftables"].contains(p) {
      return ["provider": p, "family": f, "table": "filter", "chain": chain, "direction": "input"]
    }
    if p == "firewalld" {
      return ["provider": p, "family": f, "zone": "public", "direction": "input"]
    }
    if p == "ufw" {
      return ["provider": p, "family": f, "chain": "incoming", "direction": "input"]
    }
    throw OpError("不支持的防火墙后端：\(p)")
  }
  static func scopes(_ p: String) throws -> [OpMap] {
    if ["iptables", "nftables"].contains(p) {
      return try ["ipv4", "ipv6"].flatMap { f in
        try ["1PANEL_BASIC_BEFORE", "1PANEL_BASIC", "1PANEL_BASIC_AFTER"].map {
          try scope(p, f, $0)
        }
      }
    }
    return [try scope(p, "inet")]
  }
  static func ports(_ s: String) throws -> String {
    if s.isEmpty { return "" }
    let a = s.replacingOccurrences(of: ":", with: "-").components(separatedBy: "-")
    let n = a.compactMap(Int.init)
    try opNeed(
      !n.isEmpty && a.count <= 2 && n.count == a.count && n.allSatisfy { (1...65535).contains($0) }
        && n[0] <= (n.last ?? 0), "端口应为 1–65535 内的端口或范围。")
    return n.map(String.init).joined(separator: "-")
  }
  static func family(_ s: String) throws -> String {
    let a = s.components(separatedBy: "/")
    var v6addr = in6_addr()
    var v4addr = in_addr()
    let host = a[0]
    let v6 = host.withCString { inet_pton(AF_INET6, $0, &v6addr) } == 1
    let v4 = host.withCString { inet_pton(AF_INET, $0, &v4addr) } == 1
    try opNeed((v6 || v4) && a.count <= 2, "请输入有效的 IP 或 CIDR。")
    if a.count == 2 {
      guard let n = Int(a[1]), (0...(v6 ? 128 : 32)).contains(n) else {
        throw OpError("CIDR 前缀长度无效。")
      }
    }
    return v6 ? "ipv6" : "ipv4"
  }
  static func expand(_ v: OpMap, _ p: String) throws -> [OpMap] {
    let address = opText(v, "sourceAddress").trimmingCharacters(in: .whitespaces)
    let portText = opText(v, "destinationPort").trimmingCharacters(in: .whitespaces)
    try opNeed(!address.isEmpty || !portText.isEmpty, "至少指定来源地址或目标端口。")
    func split(_ s: String) throws -> [String] {
      if s.isEmpty { return [""] }
      let a = s.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
      try opNeed(a.count <= 500 && !a.contains(""), "列表存在空项或超过 500 项。")
      return a
    }
    let addresses = try split(address)
    let ports = try split(portText).map { try Self.ports($0) }
    let action = opText(v, "action", "accept")
    let proto = opText(v, "protocol", "tcp")
    try opNeed(
      ["accept", "drop", "reject"].contains(action)
        && ["tcp", "udp", "all", "tcp/udp"].contains(proto), "不支持的动作或协议")
    let protocols =
      proto == "tcp/udp"
      ? (p == "ufw" && ports.count == 1 && !ports[0].isEmpty && !ports[0].contains("-")
        ? ["all"] : ["tcp", "udp"]) : [proto]
    try opNeed(addresses.count * ports.count * protocols.count <= 500, "一次最多导入 500 条。")
    var result = [OpMap]()
    for a in addresses {
      let f = try a.isEmpty ? (p == "firewalld" ? "inet" : opText(v, "family", "ipv4")) : family(a)
      for port in ports {
        for proto in protocols {
          result.append([
            "scope": try scope(p, f), "protocol": proto, "sourceAddress": a,
            "destinationPort": port, "action": action, "description": opText(v, "description"),
          ])
        }
      }
    }
    return result
  }
}
struct OpRuleCapabilities {
  let row: OpMap
  var rule: OpMap { opMap(row["rule"]) }
  var scope: OpMap { opMap(rule["scope"]) }
  var desired: OpMap { opMap(row["desired"]) }
  var observed: OpMap { opMap(row["observed"]) }
  var uuid: String { opText(desired, "uuid") }
  var state: String { opText(row, "state") }
  var protected: Bool {
    opBool(desired, "protected") || opBool(observed, "protected") || state == "protected"
  }
  var direct: Bool { ["iptables", "nftables"].contains(opText(scope, "provider")) }
  var preset: Bool {
    direct && ["1PANEL_BASIC_BEFORE", "1PANEL_BASIC_AFTER"].contains(opText(scope, "chain"))
  }
  var managed: Bool {
    !uuid.isEmpty && ["created", "adopted"].contains(opText(desired, "origin")) && !protected
  }
  var edit: Bool { managed && !preset && !opBool(desired, "expanded") && state != "drifted" }
  var delete: Bool {
    managed && !preset
      && (state != "drifted" || opText(row, "match") == "missing" && observed.isEmpty)
  }
  var deleteBefore: Bool {
    direct && opText(scope, "chain") == "1PANEL_BASIC_BEFORE" && desired.isEmpty && !protected
      && opText(observed, "parseStatus") == "supported" && !opText(observed, "instanceKey").isEmpty
  }
  var adopt: Bool {
    state == "external" && opText(observed, "parseStatus") == "supported" && !preset && !protected
      && (opText(scope, "provider") == "nftables"
        ? !opText(observed, "instanceKey").isEmpty : !opMap(observed["rule"]).isEmpty)
  }
}

struct LegacyImportRule: Identifiable {
  enum State { case new, conflict, duplicate, invalid }
  let id: Int, body: OpMap, state: State, explanation: String
  var enabled: Bool { state == .new || state == .conflict }
  static func identity(_ r: OpMap) -> String {
    let address = opText(r, "address").trimmingCharacters(in: .whitespaces)
    return [
      ["", "Anywhere", "0.0.0.0/0", "::/0"].contains(address) ? "" : address,
      opText(r, "port").replacingOccurrences(of: ":", with: "-"),
      opText(r, "protocol").lowercased(),
    ].joined(separator: "|")
  }
  static func preview(_ records: [Any], existing: [OpMap]) throws -> [Self] {
    try opNeed((1...500).contains(records.count), "文件应包含 1–500 条规则。")
    var index = [String: Set<String>]()
    for r in existing { index[identity(r), default: []].insert(opText(r, "strategy")) }
    return records.enumerated().map { i, raw in
      do {
        guard let r = raw as? OpMap else { throw OpError("不是有效的规则对象。") }
        let proto = opText(r, "protocol").lowercased()
        let act = opText(r, "strategy")
        try opNeed(
          ["tcp", "udp", "tcp/udp"].contains(proto) && ["accept", "drop"].contains(act), "无效的协议或策略。"
        )
        let port = try OpFirewallRules.ports(opText(r, "port"))
        let address = opText(r, "address").trimmingCharacters(in: .whitespaces)
        try opNeed(!port.isEmpty, "端口不能为空。")
        let a = ["", "Anywhere", "0.0.0.0/0", "::/0"].contains(address) ? "" : address
        if !a.isEmpty { _ = try OpFirewallRules.family(a) }
        let b: OpMap = [
          "port": port, "protocol": proto, "strategy": act, "address": a, "operation": "add",
          "description": opText(r, "description"),
        ]
        let k = identity(b)
        let prior = index[k, default: []]
        index[k, default: []].insert(act)
        if prior.contains(act) {
          return Self(id: i, body: b, state: .duplicate, explanation: "重复，不会提交")
        }
        if !prior.isEmpty {
          return Self(id: i, body: b, state: .conflict, explanation: "与已有策略冲突，请核对后手动选择")
        }
        return Self(id: i, body: b, state: .new, explanation: "新增")
      } catch {
        return Self(id: i, body: [:], state: .invalid, explanation: error.localizedDescription)
      }
    }
  }
}

enum OpComposeData {
  static func counts(_ d: OpMap) -> (running: Int, total: Int) {
    let items = d["containers"] as? [OpMap] ?? []
    let total = Int(opText(d, "containerCount")) ?? Int(opText(d, "containerNumber")) ?? items.count
    let known = items.filter { opText($0, "state").lowercased() == "running" }.count
    return (opNumber(d, "runningCount") > 0 ? opNumber(d, "runningCount") : known, total)
  }
  static func env(_ value: Any?) -> [String] {
    if let rows = value as? [String] { return rows }
    if let obj = value as? OpMap { return obj.keys.sorted().map { $0 + "=" + opText(obj, $0) } }
    if let str = value as? String {
      return str.components(separatedBy: .newlines).filter { !$0.isEmpty }
    }
    return []
  }
}

// Compose's container list has no resource stats. Enrich container search rows
// without replacing authoritative pagination. Missing values remain missing.
enum OpContainerData {
  static func annotate(_ result: Any, stats: Any?, sort: String) throws -> OpMap {
    var response = opMap(result)
    let metrics = (try? opItems(stats ?? [] as [OpMap])) ?? []
    var byID: [String: OpMap] = [:]
    for metric in metrics where !opText(metric, "containerID").isEmpty {
      byID[opText(metric, "containerID")] = metric
    }
    let annotated = try opItems(result).map { value -> OpMap in
      var value = value
      if let stat = byID[opText(value, "containerID")] { value["__stats"] = stat }
      return value
    }
    if ["cpuPercent", "memoryUsage"].contains(sort) {
      response["items"] = annotated.enumerated().sorted { lhs, rhs in
        let l = Double(opText(opMap(lhs.element["__stats"]), sort)) ?? -.infinity
        let r = Double(opText(opMap(rhs.element["__stats"]), sort)) ?? -.infinity
        return l == r ? lhs.offset < rhs.offset : l > r
      }.map(\.element)
    } else { response["items"] = annotated }
    if response["total"] == nil { response["total"] = annotated.count }
    return response
  }
}

enum OpFirewallData {
  static func serviceActions(_ base: OpMap, unified: Bool) -> [(String, String)] {
    let active = opBool(base, "isActive")
    let direct = ["iptables", "nftables"].contains(opText(base, "name"))
    var options = [(String, String)]()
    if !unified || !direct {
      options.append((active ? "停止" : "启动", active ? "stop" : "start"))
      if active { options.append(("重启", "restart")) }
    }
    let ping = opText(base, "pingStatus", "None")
    if ping != "None" {
      options.append((ping == "Enable" ? "允许 Ping" : "禁用 Ping", ping == "Enable" ? "disableBanPing" : "enableBanPing"))
    }
    return options
  }
  static func noticeCodes(_ raw: Any?) -> [String] {
    if let maps = raw as? [OpMap] {
      return maps.map { opText($0, "code") }.filter { !$0.isEmpty }
    }
    return (raw as? [String] ?? []).filter { !$0.isEmpty }
  }
}


// One generation per accepted load; an older response can never affect a
// different page, filter, or offscreen view. Quiet polling never displaces
// a request already in progress for the current scope.
struct OpRecordScope: Hashable {
  let page: Int
  let query: String
  let foreground: Bool
}
struct OpRecordToken: Equatable {
  let generation: UInt64
  let scope: OpRecordScope
}
struct OpRecordRefreshGate {
  private var generation: UInt64 = 0
  private(set) var active: OpRecordToken?

  mutating func begin(_ scope: OpRecordScope, quiet: Bool) -> OpRecordToken? {
    guard scope.foreground else { return nil }
    if quiet, let active, active.scope == scope { return nil }
    generation &+= 1
    let token = OpRecordToken(generation: generation, scope: scope)
    active = token
    return token
  }
  func accepts(_ token: OpRecordToken, in scope: OpRecordScope) -> Bool {
    active == token && token.scope == scope && scope.foreground
  }
  mutating func finish(_ token: OpRecordToken) {
    if active == token { active = nil }
  }
  mutating func invalidate() {
    generation &+= 1
    active = nil
  }
}

// The shared multi-file picker uses a comma-separated binding. Keep paths
// containing commas in the manual/individual-file list rather than splitting
// them into invalid names or discarding them when the multi-picker is used.
enum OpServerPathSelection {
  static func lines(_ text: String) -> [String] {
    unique(text.components(separatedBy: .newlines).filter {
      !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    })
  }
  static func unique(_ items: [String]) -> [String] {
    var seen = Set<String>()
    return items.filter { seen.insert($0).inserted }
  }
  static func pickerValue(_ text: String) -> String {
    lines(text).filter { !$0.contains(",") }.joined(separator: ",")
  }
  static func applyingPicker(_ selected: String, to text: String) -> String {
    let choices = Set(selected.split(separator: ",").map(String.init))
    let old = lines(text)
    let kept = old.filter { $0.contains(",") || choices.contains($0) }
    return unique(kept + selected.split(separator: ",").map(String.init)).joined(separator: "\n")
  }
  static func adding(_ value: String, to text: String) -> String {
    guard !value.isEmpty, !value.contains(where: { $0.isNewline }) else { return text }
    return unique(lines(text) + [value]).joined(separator: "\n")
  }
}
