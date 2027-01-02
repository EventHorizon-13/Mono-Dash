// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers

struct OpFirewall {
  let api: PanelAPI
  func post(_ endpoint: String, _ body: OpMap) async throws -> Any {
    try await opPost(api, "hosts/firewall/" + endpoint, body)
  }
  func unified() async throws -> Bool {
    do {
      let s = try await opGet(api, "hosts/firewall/settings")
      try opNeed(s is OpMap, "无法识别防火墙版本。")
      return true
    } catch let e as PanelAPIError where e.status == 404 || e.status == 405 { return false }
  }
  func base() async throws -> Any {
    do { return try await post("base", ["name": "base"]) } catch let e as PanelAPIError
      where e.status == 404 || e.status == 405
    { return try await opGet(api, "hosts/firewall/base") }
  }
  func verified(_ u: Bool, _ ep: String, _ b: OpMap) async throws -> Any {
    let v = try await unified()
    try opNeed(v == u, "面板接口版本已改变，请重新打开防火墙。")
    let response = try await post(ep, b)
    let d = opMap(response)
    if u && ["rules", "rules/delete"].contains(ep) {
      try opNeed(opBool(d, "queued") && !opText(d, "taskID").isEmpty, "面板未确认规则任务已排队，请刷新并核对。")
    }
    if opBool(d, "queued") {
      let tid = opText(d, "taskID")
      try opNeed(!tid.isEmpty, "已排队但面板未返回任务标识，请刷新状态。")
      return OpJobReceipt(api: api, id: tid, unifiedFirewall: true)
    }
    return response
  }
}
struct FirewallHome: View {
  let api: PanelAPI
  var fw: OpFirewall { OpFirewall(api: api) }
  var body: some View {
    OpReader(
      "防火墙",
      load: {
        let u = try await fw.unified()
        var d = opMap(try await fw.base())
        d["unified"] = u
        return d
      }
    ) { x in
      let d = opMap(x)
      let u = opBool(d, "unified")
      let p = opText(d, "name")
      Section("状态") {
        OpFacts(
          d,
          [
            ("name", "防火墙"), ("version", "版本"), ("backend", "后端"), ("reason", "消息"),
            ("syncError", "同步异常"),
          ])
        LabeledContent("服务", value: opBool(d, "isActive") ? "已启动" : "未启动")
        LabeledContent("规则接口", value: u ? "统一规则" : "经典规则")
      }
      if opBool(d, "isExist") {
        let needsChain = ["iptables", "nftables"].contains(p)
        let ready = needsChain ? opBool(d, "isInit") && opBool(d, "isBind") : opBool(d, "isActive")
        let pending = !opText(d, "lifecycleTaskID").isEmpty
        Section("访问规则") {
          if u && !ready {
            Label("防火墙未就绪，先完成服务或规则链设置后刷新", image: MonoIcon.untrusted.asset).foregroundStyle(.secondary)
          } else if u {
            NavigationLink("规则列表") { OpRules(api: api, u: true, p: p, type: "port") }.disabled(pending)
          } else {
            NavigationLink("端口规则") { OpRules(api: api, u: false, p: p, type: "port") }.disabled(pending)
            NavigationLink("IP 规则") { OpRules(api: api, u: false, p: p, type: "address") }.disabled(pending)
          }
        }
        Section("服务管理") {
          let options = OpFirewallData.serviceActions(d, unified: u)
          ForEach(options, id: \.0) { a in
            OpAction(a.0, "更改网络规则可能影响远程连接，请保留控制台访问途径。") {
              try await fw.verified(u, "operate", ["operation": a.1, "withDockerRestart": false])
            }.disabled(pending)
          }
          if pending { Label("已有服务操作任务，请查看日志并刷新", image: MonoIcon.clock.asset) }
        }
        if ["iptables", "nftables"].contains(p) {
          Section("1PANEL_BASIC 规则链") {
            let a =
              opBool(d, "isInit")
              ? (opBool(d, "isBind") ? "unbind-base" : "bind-base") : "init-base"
            OpAction(
              a == "init-base" ? "初始化规则链" : (a == "bind-base" ? "绑定规则链" : "解绑规则链"),
              "更改 \(p) 规则链可能中断连接。"
            ) {
              try await fw.verified(u, "filter/operate", ["name": "1PANEL_BASIC", "operate": a])
            }.disabled(pending)
          }
        }
        if let tid = d["lifecycleTaskID"] as? String, !tid.isEmpty {
          NavigationLink("服务操作日志") { OpTaskLog(api: api, id: tid, unifiedFirewall: true) }
        }
      }
    }
  }
}
func opReadJob(_ api: PanelAPI, id: String, unifiedFirewall: Bool) async throws -> Any {
  let payload: OpMap = ["taskID": id, "page": 1, "pageSize": 500, "latest": true]
  if unifiedFirewall { return try await opPost(api, "logs/tasks/read", payload) }
  let b = payload.merging(["type": "task"]) { _, v in v }
  let q = ["operateNode": "local"]
  do {
    return try await api.request("POST", "/api/v2/files/read/task", body: b, query: q)
  } catch let e as PanelAPIError where e.status == 404 || e.status == 405 {
    return try await api.request("POST", "/api/v2/files/read", body: b, query: q)
  }
}
struct OpTaskLog: View {
  let api: PanelAPI, id: String
  var unifiedFirewall = false
  @State private var data: OpMap?
  @State private var error = ""
  @State private var generation = 0
  @State private var legacy = false
  @State private var tracking = false
  var body: some View {
    List {
      if let data {
        LabeledContent("状态", value: opText(data, "taskStatus", legacy ? "旧版面板未提供本任务状态" : "未知"))
        if tracking { ProgressView("正在跟踪日志") }
        if legacy {
          Text("此面板只返回服务器的运行任务总数，不能据此确认单项任务成功。").font(.caption).foregroundStyle(.secondary)
        }
        Text(opLines(data, "lines").joined(separator: "\n")).font(
          .system(.footnote, design: .monospaced)
        ).textSelection(.enabled)
      } else if error.isEmpty {
        ProgressView()
      }
      if !error.isEmpty { Text(error).foregroundStyle(.red) }
    }.navigationTitle("任务日志").toolbar {
      Button("刷新", image: MonoIcon.refresh.resource) { generation += 1 }
    }
    .task(id: generation) { await follow() }
  }
  @MainActor private func follow() async {
    error = ""
    tracking = false
    legacy = false
    do {
      while !Task.isCancelled {
        let raw = try await opReadJob(api, id: id, unifiedFirewall: unifiedFirewall)
        guard let d = raw as? OpMap else { throw OpError("无法识别任务日志。") }
        try Task.checkCancellation()
        data = d
        let status = opText(d, "taskStatus").lowercased()
        if status.isEmpty {
          legacy = true
          let x = try await opGet(api, "logs/tasks/executing/count")
          tracking = ((x as? NSNumber)?.intValue ?? 0) > 0
        } else {
          legacy = false
          tracking = ["executing", "pending", "queued", "running"].contains(status)
        }
        guard tracking else { return }
        try await Task.sleep(nanoseconds: 2_000_000_000)
      }
    } catch {
      if !Task.isCancelled {
        self.error = error.localizedDescription
        tracking = false
      }
    }
  }
}
struct OpRules: View {
  let api: PanelAPI, u: Bool, p: String, type: String
  var fw: OpFirewall { .init(api: api) }
  @State private var state = ""
  @State private var action = ""
  @State private var family = ""
  var body: some View {
    OpRecords(
      "防火墙规则",
      load: { page, q in
        var b = opPage(page, q)
        if u {
          let stillUnified = try await fw.unified()
          try opNeed(stillUnified, "防火墙接口已改变，请重新打开。")
          b["scopes"] = try OpFirewallRules.scopes(p)
          b["families"] = family.isEmpty ? [] : [family]
          b["actions"] = action.isEmpty ? [] : [action]
          b["states"] = state.isEmpty ? [] : [state]
          b["excludeChains"] =
            ["iptables", "nftables"].contains(p)
            ? ["1PANEL_BASIC_BEFORE", "1PANEL_BASIC_AFTER"] : []
          b["refresh"] = true
          return try await fw.post("rules/search", b)
        }
        b["type"] = type
        b["strategy"] = action
        return try await fw.post("search", b)
      },
      label: { r in
        let d = u ? opMap(r["rule"]) : r
        return opText(d, u ? "sourceAddress" : "address", "所有地址") + " → "
          + opText(d, u ? "destinationPort" : "port", "所有端口")
      },
      subtitle: { r in
        let d = u ? opMap(r["rule"]) : r
        return opText(d, "protocol") + " · " + opText(d, u ? "action" : "strategy") + " · "
          + opText(d, "description")
      }, batch: { rows in AnyView(OpBatchFirewall(api: api, u: u, p: p, type: type, rows: rows)) },
      tools: {
        Section {
          Picker("策略", selection: $action) {
            Text("全部").tag("")
            Text("允许").tag("accept")
            Text("阻止").tag(u ? "deny" : "drop")
          }
          if u {
            Picker("协议族", selection: $family) {
              Text("全部").tag("")
              Text("IPv4").tag("ipv4")
              Text("IPv6").tag("ipv6")
            }
            Picker("状态", selection: $state) {
              Text("全部").tag("")
              ForEach(["managed", "adopted", "external", "drifted", "protected"], id: \.self) {
                Text($0).tag($0)
              }
            }
          }
          NavigationLink("新增规则") { OpRuleEdit(api: api, u: u, p: p, type: type, row: nil) }
          if u {
            NavigationLink("导入规则文件") { OpRuleImport(api: api, p: p) }
          } else if type == "port" {
            NavigationLink("导入端口规则") { OpLegacyImport(api: api) }
          }
        }
      }
    ) { r in OpRuleDetail(api: api, u: u, p: p, type: type, r: r) }.id(state + action + family)
  }
}
func opLegacy(_ r: OpMap, _ type: String, _ op: String) -> OpMap {
  var d: OpMap = [
    "operation": op, "address": opText(r, "address"), "strategy": opText(r, "strategy", "accept"),
    "description": opText(r, "description"),
  ]
  if ["Anywhere", "0.0.0.0/0", "::/0"].contains(opText(d, "address")) { d["address"] = "" }
  if type == "port" { for k in ["chain", "family", "port", "protocol"] { d[k] = opText(r, k) } }
  return d
}
struct OpRuleDetail: View {
  let api: PanelAPI, u: Bool, p: String, type: String, r: OpMap
  var fw: OpFirewall { .init(api: api) }
  var cap: OpRuleCapabilities { .init(row: r) }
  var body: some View {
    List {
      let rule = u ? cap.rule : r
      Section("规则") {
        OpFacts(
          rule,
          [
            ("sourceAddress", "来源"), ("address", "来源"), ("destinationPort", "目标端口"), ("port", "端口"),
            ("protocol", "协议"), ("action", "策略"), ("strategy", "策略"), ("description", "备注"),
          ])
        if u {
          OpFacts(cap.scope, [("provider", "后端"), ("family", "协议族"), ("chain", "规则链")])
          Text(cap.state)
        }
      }
      if !u || cap.edit {
        NavigationLink("编辑规则") { OpRuleEdit(api: api, u: u, p: p, type: type, row: r) }
      }
      if u && cap.managed {
        NavigationLink("修改备注") {
          OpForm(
            "修改备注", fields: [.init("description", "备注")],
            initial: ["description": opText(cap.rule, "description")]
          ) { v in
            try await fw.verified(
              true, "rules/update", ["uuid": cap.uuid, "description": opText(v, "description")])
          }
        }
      }
      if u && cap.adopt {
        OpAction("纳管外部规则", "将此规则交由面板管理。") {
          var rr = opMap(cap.observed["rule"])
          if let n = opMap(cap.observed["locator"])["position"] { rr["orderIndex"] = n }
          var b: OpMap = ["scope": cap.scope]
          if !rr.isEmpty { b["rule"] = rr }
          for k in ["instanceKey", "marker"] where !opText(cap.observed, k).isEmpty {
            b[k] = cap.observed[k]
          }
          return try await fw.verified(true, "rules/adopt", b)
        }
      }
      if !u || cap.delete || cap.deleteBefore {
        OpAction("删除规则", "删除访问规则可能导致连接中断。") {
          if !u {
            return try await fw.verified(
              false, "batch", ["type": type, "rules": [opLegacy(r, type, "remove")]])
          }
          return try await fw.verified(
            true, "rules/delete",
            [
              "uuids": cap.delete ? [cap.uuid] : [],
              "beforeRules": cap.deleteBefore
                ? [["scope": cap.scope, "instanceKey": opText(cap.observed, "instanceKey")]] : [],
            ])
        }
      }
      if u && !cap.edit && !cap.adopt && !cap.managed && !cap.deleteBefore {
        Label("此规则只读", image: MonoIcon.lock.asset)
      }
    }.navigationTitle("规则详情")
  }
}
struct OpRuleEdit: View {
  let api: PanelAPI, u: Bool, p: String, type: String, row: OpMap?
  var body: some View {
    let cur = row ?? [:]
    let r = u ? opMap(cur["rule"]) : cur
    let showPorts = u || type == "port"
    let addr = u ? "sourceAddress" : "address"
    let port = u ? "destinationPort" : "port"
    let act = u ? "action" : "strategy"
    return OpForm(
      row == nil ? "添加规则" : "更新规则",
      fields: [.init(addr, "来源 IP 或 CIDR", .text, !showPorts)]
        + (showPorts
          ? [
            .init(port, "目标端口", .text, !u),
            .init("protocol", "协议", .pick(["tcp", "udp", "tcp/udp", "all"])),
          ] : []) + (u ? [.init("family", "无来源时的协议族", .pick(["ipv4", "ipv6"]))] : []) + [
          .init(act, "策略", .pick(["accept", "drop", "reject"])), .init("description", "备注"),
        ],
      initial: [
        addr: opText(r, addr), port: opText(r, port), "protocol": opText(r, "protocol", "tcp"),
        "family": opText(opMap(r["scope"]), "family", "ipv4"), act: opText(r, act, "accept"),
        "description": opText(r, "description"),
      ], summary: "规则将作用于 \(p)。改动可能切断远程访问。"
    ) { v in
      let fw = OpFirewall(api: api)
      if u {
        let rules = try OpFirewallRules.expand(v, p)
        if let row {
          let c = OpRuleCapabilities(row: row)
          try opNeed(c.edit && rules.count == 1, "只能编辑一条可管理规则。")
          var d = c.rule
          let n = rules[0]
          if !opText(n, "sourceAddress").isEmpty {
            try opNeed(
              opText(opMap(n["scope"]), "family") == opText(c.scope, "family"), "不能改变原规则的协议族。")
          }
          for k in ["sourceAddress", "destinationPort", "action", "protocol", "description"] {
            d[k] = n[k]
          }
          return try await fw.verified(true, "rules/update", ["uuid": c.uuid, "rule": d])
        }
        return try await fw.verified(
          true, "rules", ["items": rules.map { ["rule": $0, "sourceKind": "user"] as OpMap }])
      }
      var d = v
      if !opText(d, addr).isEmpty { _ = try OpFirewallRules.family(opText(d, addr)) }
      if showPorts {
        d[port] = try OpFirewallRules.ports(opText(v, port))
      } else {
        d.removeValue(forKey: "protocol")
        d.removeValue(forKey: port)
      }
      d.removeValue(forKey: "family")
      d["operation"] = "add"
      if let row {
        if showPorts { d["chain"] = opText(row, "chain") }
        return try await fw.verified(
          false, type == "port" ? "update/port" : "update/addr",
          ["oldRule": opLegacy(row, type, "remove"), "newRule": d])
      }
      return try await fw.verified(false, type == "port" ? "port" : "ip", d)
    }
  }
}
struct OpRuleImport: View {
  let api: PanelAPI, p: String
  @State private var pick = false
  @State private var rules = [OpMap]()
  @State private var error = ""
  var body: some View {
    List {
      Button("选择规则 JSON 文件") { pick = true }
      if !error.isEmpty { Text(error).foregroundStyle(.red) }
      ForEach(rules.indices, id: \.self) { i in
        let row = rules[i]
        Text(
          opText(row, "sourceAddress", "任何地址") + " → " + opText(row, "destinationPort", "所有端口")
            + " · " + opText(row, "action"))
      }
      if !rules.isEmpty {
        OpAction("导入 \(rules.count) 条规则", "请先核对来源、端口和策略。") {
          try await OpFirewall(api: api).verified(
            true, "rules", ["items": rules.map { ["rule": $0, "sourceKind": "imported"] as OpMap }])
        }
      }
    }.navigationTitle("导入规则").fileImporter(isPresented: $pick, allowedContentTypes: [.json]) {
      res in
      do {
        let url = try res.get()
        let a = url.startAccessingSecurityScopedResource()
        defer { if a { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        try opNeed(size <= 1024 * 1024, "文件超过 1 MB。")
        guard let rows = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [OpMap],
          (1...500).contains(rows.count)
        else { throw OpError("请提供包含规则的 JSON 列表（最多 500 条）。") }
        var output = [OpMap]()
        for r in rows {
          var v = r
          v["sourceAddress"] = r["address"] ?? r["sourceAddress"]
          v["destinationPort"] = r["port"] ?? r["destinationPort"]
          v["action"] = r["strategy"] ?? r["action"]
          try opNeed(!opText(v, "action").isEmpty, "缺少策略，未导入。")
          output += try OpFirewallRules.expand(v, p)
          try opNeed(output.count <= 500, "超过 500 条规则。")
        }
        rules = output
        error = ""
      } catch {
        rules = []
        self.error = error.localizedDescription
      }
    }
  }
}
