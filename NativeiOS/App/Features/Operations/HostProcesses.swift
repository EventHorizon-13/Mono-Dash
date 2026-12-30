// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SwiftUI

struct ProcessHome: View {
  let api: PanelAPI
  var body: some View { OpStream(api: api, sessions: false) }
}
struct OpStream: View {
  let api: PanelAPI, sessions: Bool
  @State private var mode = "ps"
  @State private var q = ""
  @State private var sort = "cpuValue"
  @State private var items = [OpMap]()
  @State private var failure = ""
  @State private var waiting = true
  @State private var reconnect = 0
  @Environment(\.scenePhase) private var scene
  var kind: String { sessions ? "ssh" : mode }
  var filtered: [OpMap] {
    let filtered = items.filter { r in
      q.isEmpty
        || ["name", "Name", "username", "host", "PID", "terminal", "localaddr", "remoteaddr"].map {
          opValue(r, $0)
        }.joined(separator: " ").localizedCaseInsensitiveContains(q)
    }
    if kind == "ps" {
      return filtered.sorted { (Double(opText($0, sort)) ?? 0) > (Double(opText($1, sort)) ?? 0) }
    }
    return filtered
  }
  var body: some View {
    List {
      if !sessions {
        Picker("查看", selection: $mode) {
          Text("进程").tag("ps")
          Text("网络连接").tag("net")
          Text("监听端口").tag("listening")
        }.pickerStyle(.segmented)
        if kind == "ps" {
          Picker("排序", selection: $sort) {
            Text("CPU").tag("cpuValue")
            Text("内存").tag("rssValue")
            Text("PID").tag("PID")
            Text("连接数").tag("numConnections")
          }
        }
      }
      if waiting { ProgressView("正在连接面板…") }
      if !failure.isEmpty {
        Text(failure).foregroundStyle(.red)
        Button("重新连接") { reconnect += 1 }
      }
      let list = filtered
      if !waiting && failure.isEmpty && list.isEmpty {
        ContentUnavailableView(
          "没有匹配项目", systemImage: sessions ? "person.crop.circle" : "list.bullet")
      }
      ForEach(list.indices, id: \.self) { i in
        let r = list[i]
        let pid = opNumber(r, "PID") != 0 ? opNumber(r, "PID") : opNumber(r, "pid")
        NavigationLink {
          if sessions {
            List {
              OpFacts(
                r,
                [
                  ("username", "用户"), ("terminal", "终端"), ("host", "来源"), ("PID", "PID"),
                  ("loginTime", "登录时间"),
                ])
              if pid > 1 {
                OpAction("断开这个会话", "用户 \(opText(r,"username"))，PID \(pid)") {
                  try await opPost(api, "process/stop", ["PID": pid])
                }
              }
            }.navigationTitle("SSH 会话")
          } else if pid > 0 {
            OpProcessDetail(api: api, pid: pid)
          } else {
            List {
              OpFacts(
                r,
                [
                  ("name", "进程"), ("Port", "端口"), ("Protocol", "协议"), ("status", "状态"),
                  ("localaddr", "本地地址"), ("remoteaddr", "远端地址"),
                ])
            }.navigationTitle("连接详情")
          }
        } label: {
          VStack(alignment: .leading, spacing: 3) {
            Text(
              sessions
                ? opText(r, "username", "SSH")
                : opText(r, "name", opText(r, "Name", opText(r, "processName", "连接"))))
            Text(subtitle(r, pid)).foregroundStyle(.secondary).font(.caption)
          }
        }
      }
    }.navigationTitle(sessions ? "SSH 会话" : "进程管理").searchable(text: $q, prompt: "按名称、PID 或地址筛选")
      .task(id: "\(kind):\(reconnect):\(scene == .active)") { if scene == .active { await run() } }
  }
  private func subtitle(_ r: OpMap, _ pid: Int) -> String {
    if sessions { return opText(r, "host") + " · " + opText(r, "terminal") }
    if kind == "ps" {
      return "PID \(pid) · CPU \(opText(r,"cpuPercent","—")) · \(opText(r,"rss","—"))"
    }
    if kind == "listening" {
      return opText(r, "Protocol", opText(r, "protocol")) + " : "
        + opText(r, "Port", opText(r, "port"))
    }
    let a = opMap(r["localaddr"])
    let b = opMap(r["remoteaddr"])
    return opText(a, "ip") + ":" + opText(a, "port") + " → " + opText(b, "ip") + ":"
      + opText(b, "port")
  }
  @MainActor private func run() async {
    waiting = true
    failure = ""
    items = []
    let k = kind
    do {
      if k == "listening" {
        items = try opItems(await opPost(api, "process/listening", [:]))
        waiting = false
        return
      }
      var req = try api.signedRequest(
        "GET", "/api/v2/process/ws", query: sessions ? [:] : ["operateNode": "local"])
      guard let raw = req.url, var c = URLComponents(url: raw, resolvingAgainstBaseURL: false)
      else { throw OpError("无效的 WebSocket 地址") }
      c.scheme = c.scheme == "https" ? "wss" : "ws"
      req.url = c.url
      let socket = api.session.webSocketTask(with: req)
      socket.maximumMessageSize = 8 * 1024 * 1024
      socket.resume()
      defer { socket.cancel(with: .goingAway, reason: nil) }
      try await withTaskCancellationHandler(
        operation: {
          while !Task.isCancelled {
            let body: OpMap =
              k == "ps"
              ? ["type": "ps", "pid": NSNull(), "username": "", "name": ""]
              : (k == "net"
                ? ["type": "net", "processID": NSNull(), "processName": "", "port": NSNull()]
                : ["type": "ssh", "loginUser": ""])
            let bytes = try JSONSerialization.data(withJSONObject: body)
            try await socket.send(.string(String(decoding: bytes, as: UTF8.self)))
            let frame = try await socket.receive()
            let bytesOut: Data
            switch frame {
            case .data(let d): bytesOut = d
            case .string(let s): bytesOut = Data(s.utf8)
            @unknown default: throw OpError("未知的数据帧")
            }
            let value = try JSONSerialization.jsonObject(with: bytesOut)
            let next = try opItems(value)
            try Task.checkCancellation()
            items = next
            waiting = false
            try await Task.sleep(for: .seconds(3))
          }
        }, onCancel: { socket.cancel(with: .goingAway, reason: nil) })
    } catch {
      if !Task.isCancelled {
        waiting = false
        failure = error.localizedDescription
      }
    }
  }
}
private func opProcessAddress(_ raw: Any?) -> String {
  if let value = raw as? OpMap {
    let ip = opText(value, "ip"), port = opText(value, "port")
    if !ip.isEmpty || !port.isEmpty { return ip + ":" + port }
  }
  let text = opString(raw)
  return text.isEmpty ? "—" : text
}
struct OpProcessDetail: View {
  let api: PanelAPI, pid: Int
  var body: some View {
    OpReader("PID \(pid)", load: { try await opGet(api, "process/\(pid)") }) { x in
      let d = opMap(x)
      Section("进程") {
        OpFacts(
          d,
          [
            ("name", "名称"), ("PPID", "父进程"), ("username", "用户"), ("startTime", "启动时间"),
            ("status", "状态"), ("numThreads", "线程"), ("numConnections", "连接"), ("cmdLine", "命令行"),
          ])
      }
      Section("使用情况") {
        OpFacts(
          d,
          [
            ("cpuPercent", "CPU"), ("rss", "物理内存"), ("vms", "虚拟内存"), ("pss", "比例内存"),
            ("uss", "独占内存"), ("shared", "共享内存"), ("swap", "交换空间"), ("diskRead", "磁盘读取"),
            ("diskWrite", "磁盘写入"), ("hwm", "物理内存高水位"), ("dirty", "脏页"),
          ])
      }
      let files = d["openFiles"] as? [OpMap] ?? []
      if !files.isEmpty {
        Section("打开文件") {
          ForEach(files.indices, id: \.self) { i in
            LabeledContent("fd " + opText(files[i], "fd"), value: opText(files[i], "path"))
          }
        }
      }
      if let sockets = d["connects"] as? [OpMap], !sockets.isEmpty {
        Section("网络连接") {
          ForEach(sockets.indices, id: \.self) { i in
            let item = sockets[i]
            VStack(alignment: .leading, spacing: 4) {
              Text(opText(item, "type", opText(item, "protocol")) + " · " + opText(item, "status"))
              Text(opProcessAddress(item["localaddr"]) + " → " + opProcessAddress(item["remoteaddr"]))
                .font(.caption.monospaced()).foregroundStyle(.secondary)
            }.textSelection(.enabled)
          }
        }
      }
      if let e = d["envs"] as? [String], !e.isEmpty {
        DisclosureGroup("环境变量") {
          ForEach(e.indices, id: \.self) { i in Text(e[i]).textSelection(.enabled) }
        }
      }
      if pid > 1 {
        OpAction("结束进程", "将终止 \(opText(d,"name"))（PID \(pid)）。") {
          let current = opMap(try await opGet(api, "process/\(pid)"))
          try opNeed(
            !current.isEmpty && opText(current, "name") == opText(d, "name")
              && opText(current, "startTime") == opText(d, "startTime"), "此 PID 已被重新使用，取消终止。")
          return try await opPost(api, "process/stop", ["PID": pid])
        }
      }
    }
  }
}
struct SSHHome: View {
  let api: PanelAPI
  var body: some View {
    OpReader("SSH 管理", load: { try await opPost(api, "hosts/ssh/search", [:]) }) { x in
      let r = opMap(x)
      Section("服务") {
        LabeledContent(
          "状态", value: opBool(r, "isActive") ? "运行中" : (opBool(r, "isExist") ? "未启动" : "未安装"))
        OpFacts(
          r,
          [("port", "监听端口"), ("listenAddress", "监听地址"), ("currentUser", "用户"), ("message", "消息")])
      }
      if opBool(r, "isExist") {
        Section("连接") {
          NavigationLink("当前会话") { OpStream(api: api, sessions: true) }
          NavigationLink("登录日志") { OpSSHHistory(api: api) }
          NavigationLink("密钥管理") { OpSSHKeys(api: api) }
        }
        Section("配置") {
          ForEach(
            [
              ("端口", "port", "Port"), ("监听地址", "listenAddress", "ListenAddress"),
              ("密码验证", "passwordAuthentication", "PasswordAuthentication"),
              ("公钥验证", "pubkeyAuthentication", "PubkeyAuthentication"),
              ("允许 root 登录", "permitRootLogin", "PermitRootLogin"), ("反查 DNS", "useDNS", "UseDNS"),
            ], id: \.0
          ) { s in
            NavigationLink {
              OpForm(
                "修改" + s.0,
                fields: [
                  .init(
                    "value", s.0,
                    s.2 == "Port" || s.2 == "ListenAddress"
                      ? .text
                      : .pick(
                        s.2 == "PermitRootLogin"
                          ? ["yes", "no", "prohibit-password", "forced-commands-only"]
                          : ["yes", "no"]), true)
                ], initial: ["value": opText(r, s.1)], summary: "确保保留其他登录方式，避免被锁在服务器之外。"
              ) { v in
                let value = opText(v, "value")
                if s.2 == "Port" {
                  guard let n = Int(value), (1...65535).contains(n) else {
                    throw OpError("端口必须在 1–65535 之间。")
                  }
                }
                return try await opPost(api, "hosts/ssh/update", ["key": s.2, "newValue": value])
              }
            } label: {
              LabeledContent(s.0, value: opText(r, s.1))
            }
          }
          NavigationLink("sshd 配置文件") { OpSSHFiles(api: api) }
          NavigationLink("authorized_keys") { OpSSHFile(api: api, path: nil) }
        }
        Section("服务操作") {
          let opts = [
            (opBool(r, "isActive") ? "停止服务" : "启动服务", opBool(r, "isActive") ? "stop" : "start"),
            ("重启服务", "restart"),
            (
              opBool(r, "autoStart") ? "停用开机启动" : "开机启动",
              opBool(r, "autoStart") ? "disable" : "enable"
            ),
          ]
          ForEach(opts, id: \.0) { o in
            OpAction(o.0, "更改 SSH 状态可能中断已有连接。") {
              try await opPost(api, "hosts/ssh/operate", ["operation": o.1])
            }
          }
        }
      }
    }
  }
}
struct OpSSHFiles: View {
  let api: PanelAPI
  var body: some View {
    OpReader(
      "配置文件",
      load: {
        let raw = try await opPost(api, "hosts/ssh/file", ["name": "sshdConfOptions"])
        if let s = raw as? String { return try JSONSerialization.jsonObject(with: Data(s.utf8)) }
        return raw
      }
    ) { x in
      let rows = x as? [OpMap] ?? []
      if rows.isEmpty { Text("此端点未返回配置文件") }
      ForEach(rows.indices, id: \.self) { i in
        let file = opText(rows[i], "path")
        NavigationLink(file) { OpSSHFile(api: api, path: file) }
      }
    }
  }
}
struct OpSSHFile: View {
  let api: PanelAPI, path: String?
  var body: some View {
    OpForm(
      "保存 SSH 配置", fields: [.init("value", path ?? "authorized_keys", .multiline)],
      summary: "修改 SSH 配置可能使远程登录失效。",
      load: {
        let res = try await opPost(
          api, "hosts/ssh/file", ["name": path.map { "sshdConfPath:" + $0 } ?? "authKeys"])
        guard let s = res as? String else { throw OpError("读取配置失败。") }
        return ["value": s]
      }
    ) { v in
      try await opPost(
        api, "hosts/ssh/file/update",
        [
          "key": path == nil ? "authKeys" : "sshdConfPath", "path": path ?? "",
          "value": opText(v, "value"),
        ])
    }
  }
}
struct OpSSHHistory: View {
  let api: PanelAPI
  @State private var status = "All"
  var body: some View {
    OpRecords(
      "SSH 登录日志",
      load: { p, q in
        var b = opPage(p, q)
        b["Status"] = status
        return try await opPost(api, "hosts/ssh/log", b)
      }, label: { opText($0, "user") + " @ " + opText($0, "address") },
      subtitle: { opText($0, "status") + " · " + opText($0, "dateStr", opText($0, "date")) },
      tools: {
        Picker("登录结果", selection: $status) {
          Text("全部").tag("All")
          Text("成功").tag("Success")
          Text("失败").tag("Failed")
        }
        NavigationLink("导出登录日志") { OpSSHExportLogs(api: api, initialStatus: status) }
      }
    ) { r in
      List {
        OpFacts(
          r,
          [
            ("date", "时间"), ("dateStr", "记录"), ("user", "用户"), ("address", "地址"), ("area", "地区"),
            ("port", "端口"), ("authMode", "验证方式"), ("status", "状态"), ("message", "详情"),
          ])
      }.navigationTitle("登录记录")
    }.id(status)
  }
}
struct OpSSHKeys: View {
  let api: PanelAPI
  var body: some View {
    OpRecords(
      "SSH 密钥",
      load: { p, q in
        let x = try await opPost(api, "hosts/ssh/cert/search", ["page": p, "pageSize": 30])
        if q.isEmpty { return x }
        var d = opMap(x)
        d["items"] = try opItems(x).filter {
          opText($0, "name").localizedCaseInsensitiveContains(q)
        }
        return d
      }, label: { opText($0, "name") },
      subtitle: { opText($0, "encryptionMode") + " · " + opText($0, "description") },
      tools: {
        Section {
          NavigationLink("添加密钥") { keyForm(nil) }
          OpAction("从磁盘同步密钥") { try await opPost(api, "hosts/ssh/cert/sync", [:]) }
        }
      }
    ) { r in
      List {
        OpFacts(r, [("name", "名称"), ("encryptionMode", "类型"), ("description", "说明")])
        if let k = Data(base64Encoded: opText(r, "publicKey")), !k.isEmpty {
          Section("公钥") {
            Text(String(decoding: k, as: UTF8.self)).font(.system(.footnote, design: .monospaced))
              .textSelection(.enabled)
          }
        }
        if !opText(r, "privateKey").isEmpty || !opText(r, "passPhrase").isEmpty {
          NavigationLink("查看密钥详情（敏感信息）") { OpSSHSecretDetails(r: r) }
        }
        NavigationLink("编辑密钥") { keyForm(r) }
        OpAction("删除密钥", opText(r, "name")) {
          try await opPost(
            api, "hosts/ssh/cert/delete", ["ids": [opNumber(r, "id")], "forceDelete": false])
        }
      }.navigationTitle(opText(r, "name"))
    }
  }
  func keyForm(_ r: OpMap?) -> some View {
    OpForm(
      r == nil ? "添加密钥" : "编辑密钥",
      fields: [
        .init("name", "名称", .text, true),
        .init("encryptionMode", "算法", .pick(["ed25519", "ecdsa", "rsa"])),
      ] + (r == nil ? [.init("mode", "来源", .pick(["generate", "input"]))] : []) + [
        .init("description", "说明"),
        .init("passPhrase", "口令", .secret, false, r == nil ? "" : "留空保留当前值。"),
        .init("publicKey", "公钥", .multiline, false, r == nil ? "手动添加时填写。" : "留空保留当前值。"),
        .init("privateKey", "私钥", .multiline, false, r == nil ? "手动添加时填写，勿在公共场合输入。" : "留空保留当前值。"),
      ], initial: r?.filter { ["name", "encryptionMode", "description"].contains($0.key) } ?? [:]
    ) { v in
      var d = v
      for k in ["passPhrase", "publicKey", "privateKey"] {
        let value = opText(v, k)
        if value.isEmpty {
          if let original = r?[k] as? String, original != "<UN-SET>" { d[k] = original } else { d.removeValue(forKey: k) }
        } else {
          d[k] = Data(value.utf8).base64EncodedString()
        }
      }
      if let r {
        d["id"] = opNumber(r, "id")
      } else if opText(v, "mode") == "input" {
        try opNeed(!opText(v, "publicKey").isEmpty, "请填写公钥。")
      }
      return try await opPost(api, r == nil ? "hosts/ssh/cert" : "hosts/ssh/cert/update", d)
    }
  }
}

struct OpSSHSecretDetails: View {
  let r: OpMap
  @State private var revealed = false
  @Environment(\.scenePhase) private var scene
  var body: some View {
    List {
      Section { Text("私钥和口令属于敏感信息，仅在确认周围环境安全时查看。") }
      if !revealed {
        Button("显示私钥与口令") { revealed = true }
      } else {
        ForEach([("私钥", "privateKey"), ("口令", "passPhrase")], id: \.1) { label, key in
          if let data = Data(base64Encoded: opText(r, key)), !data.isEmpty {
            Section(label) {
              Text(String(decoding: data, as: UTF8.self)).font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled).privacySensitive()
            }
          }
        }
        Button("隐藏", role: .cancel) { revealed = false }
      }
    }.navigationTitle("密钥详情").onChange(of: scene) { _, phase in
      if phase != .active { revealed = false }
    }.onDisappear { revealed = false }
  }
}

struct OpSSHExportLogs: View {
  let api: PanelAPI
  @State private var status: String
  @State private var search = ""
  @State private var busy = false
  @State private var progress = 0.0
  @State private var error = ""
  @State private var saved: URL?
  init(api: PanelAPI, initialStatus: String = "All") {
    self.api = api
    _status = State(initialValue: initialStatus)
  }
  var body: some View {
    Form {
      Section { Text("包含登录账户、来源 IP 和时间。生成 CSV 只会下载到此设备，分享前请核对收件人。") }
      Section {
        Picker("登录结果", selection: $status) {
          Text("全部").tag("All")
          Text("成功").tag("Success")
          Text("失败").tag("Failed")
        }
        TextField("筛选账户或地址（可选）", text: $search).autocorrectionDisabled()
      }.disabled(busy || saved != nil)
      if busy {
        ProgressView("正在导出", value: progress)
      } else if let saved {
        ShareLink(item: saved) { Label("保存或分享 CSV", systemImage: "square.and.arrow.up") }
      } else {
        Button("生成并下载 CSV") { Task { await run() } }
      }
      if !error.isEmpty { Text(error).foregroundStyle(.red) }
    }.navigationTitle("导出登录日志")
  }
  @MainActor private func run() async {
    guard !busy else { return }
    busy = true
    error = ""
    progress = 0
    defer { busy = false }
    do {
      guard let path = try await opPost(api, "hosts/ssh/log/export", ["Status": status, "info": search]) as? String,
        path.hasPrefix("/"), (path as NSString).pathExtension.lowercased() == "csv"
      else { throw OpError("面板未返回 CSV 路径。") }
      let file = try PanelFile(["path": path, "name": "ssh_logs.csv"])
      let shelf = FileDesk(api: api)
      let url = try await shelf.download(file) { p in Task { @MainActor in progress = p } }
      let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
      try opNeed(bytes > 0, "下载文件为空。")
      saved = url
    } catch { self.error = error.localizedDescription }
  }
}
