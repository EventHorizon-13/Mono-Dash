import Charts
import Foundation
// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

func opDocker(_ api: PanelAPI, _ path: String, _ body: OpMap) async throws -> Any {
  try await opPost(api, "containers/" + path, body)
}
func opJob(_ api: PanelAPI, _ path: String, _ body: OpMap) async throws -> Any {
  var b = body
  let id = opTid()
  b["taskID"] = id
  _ = try await opPost(api, path, b)
  return OpJobReceipt(api: api, id: id)
}
struct ContainersHome: View {
  let api: PanelAPI
  var body: some View {
    OpReader("容器", load: { try await opGet(api, "containers/docker/status") }) { v in
      let docker = opMap(v)
      let active = opBool(docker, "isActive")
      Section {
        NavigationLink {
          OpEngine(api: api)
        } label: {
          HStack(spacing: 12) {
            PanelSymbol(name: "shippingbox.fill", size: 46)
            VStack(alignment: .leading, spacing: 4) {
              Text("Docker").font(.title3.bold())
              PanelStatus(title: active ? "运行中" : (opBool(docker, "isExist") ? "未运行" : "未安装"),
                          active: active)
            }
            Spacer()
            Text("引擎设置").font(.subheadline).foregroundStyle(.secondary)
          }.padding(.vertical, 6)
        }
      }
      if active {
        Section("工作负载") {
          NavigationLink { OpContainerList(api: api) } label: {
            PanelDestination(title: "容器", symbol: "shippingbox")
          }
          NavigationLink { OpComposeList(api: api) } label: {
            PanelDestination(title: "编排", symbol: "square.3.layers.3d")
          }
          NavigationLink { OpTemplateList(api: api) } label: {
            PanelDestination(title: "编排模板", symbol: "list.bullet.rectangle")
          }
        }
        Section("资源") {
          NavigationLink { OpDockerOverview(api: api) } label: {
            PanelDestination(title: "运行概览", symbol: "chart.xyaxis.line")
          }
          NavigationLink { OpImages(api: api) } label: {
            PanelDestination(title: "镜像", symbol: "square.stack.3d.up")
          }
          NavigationLink { OpRepos(api: api) } label: {
            PanelDestination(title: "镜像仓库", symbol: "tray.2")
          }
          NavigationLink { OpNetworks(api: api) } label: {
            PanelDestination(title: "网络", symbol: "network")
          }
          NavigationLink { OpVolumes(api: api) } label: {
            PanelDestination(title: "存储卷", symbol: "externaldrive")
          }
          NavigationLink { OpDockerUsage(api: api) } label: {
            PanelDestination(title: "用量与回收", symbol: "chart.pie")
          }
        }
      }
    }
  }
}
struct OpContainerList: View {
  let api: PanelAPI
  @State private var state = "all"
  @State private var hideApps = false
  @State private var sort = "default"
  var body: some View {
    OpRecords(
      "容器列表",
      load: { page, q in
        async let containers = opDocker(api, "search", [
          "page": page, "pageSize": 30, "name": q, "state": state, "filters": "",
          "orderBy": "createdAt", "order": "null", "excludeAppStore": hideApps,
        ])
        async let metrics = opGet(api, "containers/list/stats")
        let result = try await containers
        // Stats can fail independently; still show real containers, never invent metrics.
        let stats = try? await metrics
        return try OpContainerData.annotate(result, stats: stats, sort: sort)
      }, label: { opText($0, "name") },
      subtitle: { r in
        let stats = opMap(r["__stats"])
        let metrics = stats.isEmpty ? "" : " · CPU " + opText(stats, "cpuPercent", "—") + "% · " + opBytes(stats["memoryUsage"])
        return opText(r, "state") + " · " + opText(r, "imageName") + metrics
      },
      refreshInterval: 5, stableIdentity: { opText($0, "containerID") },
      tools: {
        Section {
          Picker("状态", selection: $state) {
            ForEach(
              ["all", "running", "exited", "paused", "restarting", "created", "removing", "dead"], id: \.self
            ) { Text($0).tag($0) }
          }
          Toggle("隐藏应用商店容器", isOn: $hideApps)
          Picker("当前页排序", selection: $sort) {
            Text("默认").tag("default")
            Text("CPU 使用率").tag("cpuPercent")
            Text("内存用量").tag("memoryUsage")
          }
          OpAction("清理已停止的容器", "删除不再运行的容器，请先确认不需要这些容器。") {
            try await opJob(api, "containers/prune", ["pruneType": "container", "withTagAll": false])
          }
        }
      }
    ) { r in OpContainerDetail(api: api, r: r) }.id(state + String(hideApps) + sort)
  }
}
struct OpContainerDetail: View {
  let api: PanelAPI, r: OpMap
  var name: String { opText(r, "name") }
  var id: String { opText(r, "containerID") }
  var state: String { opText(r, "state") }
  var body: some View {
    List {
      Section("信息") {
        OpFacts(
          r,
          [
            ("imageName", "镜像"), ("state", "状态"), ("runTime", "运行时间"), ("ports", "端口"),
            ("network", "网络"), ("containerID", "容器 ID"), ("appName", "关联应用"), ("description", "说明"),
          ])
      }
      Section("查看") {
        NavigationLink("运行日志") { OpDockerLog(api: api, name: name, composePath: nil) }
        if !id.isEmpty {
          NavigationLink("资源监控") { OpContainerMonitor(api: api, id: id) }
          NavigationLink("终端") { OpExec(api: api, id: id) }
        }
        NavigationLink("备份和恢复") { OpContainerBackups(api: api, name: name) }
      }
      Section("管理") {
        NavigationLink("收藏与备注") {
          OpForm(
            "保存容器备注", fields: [.init("isPinned", "收藏", .toggle), .init("description", "备注")],
            initial: r.filter { ["isPinned", "description"].contains($0.key) }, summary: name
          ) { v in
            try await opPost(
              api, "settings/description/save",
              v.merging(["type": "container", "id": id, "detailType": ""]) { _, n in n })
          }
        }
        NavigationLink("编辑容器") { OpContainerEdit(api: api, name: name) }
        NavigationLink("升级镜像") {
          OpForm(
            "升级镜像",
            fields: [OpField("image", "镜像", .text, true), OpField("forcePull", "强制拉取", .toggle)],
            initial: ["image": opText(r, "imageName")], summary: name
          ) { v in
            _ = try await opDocker(api, "list/byimage", ["name": opText(v, "image")])
            return try await opJob(api, "containers/upgrade", v.merging(["names": [name]]) { _, n in n })
          }
        }
        NavigationLink("提交为镜像") {
          OpForm(
            "提交为镜像",
            fields: [
              OpField("newImageName", "新镜像名称", .text, true), OpField("comment", "提交说明"),
              OpField("author", "作者"), OpField("pause", "提交期间暂停", .toggle),
            ], initial: ["pause": true], summary: name
          ) { v in
            try await opJob(
              api, "containers/commit",
              v.merging(["containerID": id, "containerName": name]) { _, n in n })
          }
        }
        ForEach(actions, id: \.0) { entry in
          OpAction(entry.1, name) {
            try await opJob(api, "containers/operate", ["names": [name], "operation": entry.0])
          }
        }
      }
    }.navigationTitle(name)
  }
  var actions: [(String, String)] {
    switch state.lowercased() {
    case "running": return [("pause", "暂停"), ("restart", "重启"), ("stop", "停止"), ("kill", "强制停止")]
    case "paused": return [("unpause", "继续运行"), ("restart", "重启"), ("kill", "强制停止")]
    case "removing", "restarting": return []
    default: return [("start", "启动"), ("remove", "移除")]
    }
  }
}
struct OpExec: View {
  let api: PanelAPI, id: String
  @State private var user = ""
  @State private var command = "/bin/sh"
  var body: some View {
    OpReader("连接终端", load: { try await opDocker(api, "users", ["name": id]) }) { x in
      let us = x as? [String] ?? []
      Section {
        Picker("用户", selection: $user) {
          Text("容器默认用户").tag("")
          ForEach(us, id: \.self) { Text($0).tag($0) }
        }
        TextField("命令", text: $command).autocorrectionDisabled().textInputAutocapitalization(.never)
        NavigationLink("连接") {
          TerminalHome(api: api, target: .container(id: id, user: user, command: command))
        }.disabled(command.isEmpty)
      }
    }
  }
}
struct OpContainerEdit: View {
  let api: PanelAPI, name: String
  var body: some View {
    OpForm(
      "编辑容器",
      fields: [
        .init("image", "镜像", .options("__images"), true), .init("hostname", "主机名"),
        .init("domainName", "域名"), .init("user", "用户"), .init("workingDir", "工作目录"),
        .init("cmd", "命令参数（每行一项）", .lines), .init("entrypoint", "入口参数（每行一项）", .lines),
        .init("env", "环境变量 KEY=VALUE", .lines), .init("labels", "标签 KEY=VALUE", .lines),
        .init("dns", "DNS（每行一项）", .lines), .init("extraHosts", "主机映射（每行一项）", .lines),
        .init("restartPolicy", "重启策略", .pick(["no", "always", "on-failure", "unless-stopped"])),
        .init("cpuShares", "CPU 权重", .integer), .init("memMiB", "内存上限 (MiB，0 不限)", .integer),
        .init("cpu", "CPU 核心数（0 不限）"), .init("tty", "TTY", .toggle),
        .init("openStdin", "保持标准输入", .toggle), .init("publishAllPorts", "发布所有端口", .toggle),
        .init("privileged", "特权模式", .toggle), .init("autoRemove", "退出后自动移除", .toggle),
        .init(
          "exposedPorts", "端口映射",
          .objects([
            .init("hostIP", "主机地址"), .init("hostPort", "主机端口"),
            .init("containerPort", "容器端口", [], nil, true), .init("protocol", "协议", ["tcp", "udp"]),
          ])),
        .init(
          "networks", "连接的网络",
          .objects([
            .init("network", "网络", [], "__networks", true), .init("ipv4", "IPv4"),
            .init("ipv6", "IPv6"), .init("macAddr", "MAC 地址"),
          ])),
        .init(
          "volumes", "挂载",
          .objects([
            .init("type", "类型", ["bind", "volume"]), .init("sourceDir", "主机路径或卷名", [], nil, true),
            .init("containerDir", "容器路径", [], nil, true), .init("mode", "权限", ["ro", "rw"]),
            .init("shared", "传播方式"),
          ])),
      ], summary: "保存将重建 \(name)。未编辑的挂载和网络配置会保留。",
      load: {
        var b = opMap(try await opDocker(api, "info", ["name": name]))
        try opNeed(!opText(b, "name").isEmpty, "无法读取容器配置")
        async let images = opGet(api, "containers/image")
        async let nets = opGet(api, "containers/network")
        b["__images"] = try opItems(await images).map { opText($0, "option") }
        b["__networks"] = try opItems(await nets).map { opText($0, "option") }
        b["memMiB"] = opNumber(b, "memory") / 1_048_576
        b["cpu"] = String((Double(opText(b, "nanoCPUs")) ?? 0) / 1e9)
        return b
      }
    ) { d in
      var b = d
      guard let cpu = Double(opText(b, "cpu")), cpu.isFinite, cpu >= 0, cpu <= 100000,
        let mem = b["memMiB"] as? Int, (0...8_388_608).contains(mem)
      else { throw OpError("CPU 或内存超出有效范围") }
      b.removeValue(forKey: "cpu")
      b.removeValue(forKey: "memMiB")
      b["memoryItem"] = mem
      b["memoryUnit"] = "M"
      b["memory"] = mem * 1_048_576
      b["nanoCPUs"] = Int64(cpu * 1e9)
      b["imageInput"] = false
      b["forcePull"] = false
      b["cmdStr"] = opLines(b, "cmd").joined(separator: " ")
      b["entrypointStr"] = opLines(b, "entrypoint").joined(separator: " ")
      if let ports = b["exposedPorts"] as? [OpMap] {
        for r in ports {
          _ = try OpFirewallRules.ports(opText(r, "containerPort"))
          if !opText(r, "hostPort").isEmpty { _ = try OpFirewallRules.ports(opText(r, "hostPort")) }
        }
        b["exposedPorts"] = ports.map { p in
          var p = p
          let port = opText(p, "hostPort")
          p["host"] = port.isEmpty ? "" : opText(p, "hostIP") + ":" + port
          return p
        }
      }
      return try await opJob(api, "containers/update", b)
    }
  }
}
struct OpDockerLog: View {
  let api: PanelAPI, name: String, composePath: String?
  @State private var tail = "200"
  @State private var since = "all"
  @State private var stamp = false
  @State private var follow = false
  @State private var lines: [String] = []
  @State private var error = ""
  @State private var generation = 0
  var body: some View {
    List {
      Section {
        Picker("最近行数", selection: $tail) {
          Text("全部（仅显示末尾 1000 行）").tag("all")
          ForEach(["100", "200", "500", "1000"], id: \.self) { Text($0).tag($0) }
        }
        Picker("时间", selection: $since) {
          Text("全部").tag("all")
          Text("十分钟").tag("10m")
          Text("一小时").tag("1h")
          Text("四小时").tag("4h")
          Text("一天").tag("1d")
        }
        Toggle("显示时间", isOn: $stamp)
        Toggle("实时跟随", isOn: $follow)
      }
      if !error.isEmpty { Text(error).foregroundStyle(.red) }
      Section {
        Text(lines.joined(separator: "\n")).font(.system(.caption, design: .monospaced))
          .textSelection(.enabled)
        if !lines.isEmpty {
          ShareLink(item: lines.joined(separator: "\n")) {
            Label("分享当前日志", systemImage: "square.and.arrow.up")
          }
        }
      } header: {
        Text("日志 · \(name)")
      }
      OpAction("清空日志", name) {
        if let composePath {
          return try await api.request(
            "POST", "/api/v2/containers/compose/clean/log",
            body: ["name": name, "path": composePath], query: ["operateNode": "local"])
        }
        return try await api.request(
          "POST", "/api/v2/containers/clean/log", body: ["name": name],
          query: ["operateNode": "local"])
      }
    }.navigationTitle("运行日志").toolbar {
      Button("刷新", systemImage: "arrow.clockwise") { generation += 1 }
    }
    .task(id: "\(tail),\(since),\(stamp),\(follow),\(generation)") { await run() }
  }
  @MainActor private func run() async {
    lines = []
    error = ""
    do {
      var q = [
        "tail": tail, "since": since, "timestamp": String(stamp), "follow": String(follow),
        "operateNode": "local",
      ]
      q[composePath == nil ? "container" : "compose"] = composePath ?? name
      var req = try api.signedRequest("GET", "/api/v2/containers/search/log", query: q)
      req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
      let (bytes, response) = try await api.session.bytes(for: req)
      guard let h = response as? HTTPURLResponse, (200..<300).contains(h.statusCode) else {
        throw OpError("面板拒绝读取日志。")
      }
      var buf = [String]()
      for try await line in bytes.lines {
        try Task.checkCancellation()
        if line.hasPrefix("event:") || line.hasPrefix("id:") || line.hasPrefix("retry:")
          || line.hasPrefix(":") || line.isEmpty
        {
          continue
        }
        buf.append(
          line.hasPrefix("data:")
            ? String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces) : line)
        if buf.count > 1000 { buf.removeFirst() }
        if follow || buf.count % 40 == 0 { lines = buf }
      }
      lines = buf
    } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
  }
}
// Keep the chart builder, section builder, and async sampler in distinct
// concrete views. Deeply nested Chart/ForEach builders otherwise exhaust the
// Xcode type solver even though the marks and axes individually typecheck.
private struct OpContainerSample: Identifiable {
  let id = UUID()
  let time: Date
  let values: [String: Double]
}
private struct OpContainerSeries: Identifiable {
  var id: String { key }
  let key: String
  let title: String
}
private struct OpContainerMetric: Identifiable {
  var id: String { title }
  let title: String
  let unit: String
  let series: [OpContainerSeries]
}
private struct OpContainerChartPoint: Identifiable {
  struct PointID: Hashable {
    let sample: UUID
    let series: String
  }
  let id: PointID
  let time: Date
  let value: Double
  let label: String
}
private struct OpContainerMetricGraph: View {
  let points: [OpContainerChartPoint]

  var body: some View {
    Chart(points) { point in
      LineMark(
        x: .value("时间", point.time),
        y: .value("读数", point.value),
        series: .value("指标", point.label)
      ).foregroundStyle(by: .value("指标", point.label))
    }
    .chartLegend(.hidden)
    .frame(height: 104)
  }
}
private struct OpContainerMetricSection: View {
  let metric: OpContainerMetric
  let samples: [OpContainerSample]

  private func latestValue(_ series: OpContainerSeries) -> String {
    guard let sample = samples.last, let value = sample.values[series.key] else { return "—" }
    return String(format: "%.2f", value) + " " + metric.unit
  }
  private var points: [OpContainerChartPoint] {
    var result: [OpContainerChartPoint] = []
    for series in metric.series {
      for sample in samples {
        guard let value = sample.values[series.key] else { continue }
        let id = OpContainerChartPoint.PointID(sample: sample.id, series: series.key)
        result.append(OpContainerChartPoint(id: id, time: sample.time, value: value, label: series.title))
      }
    }
    return result
  }
  var body: some View {
    Section(metric.title + " (" + metric.unit + ")") {
      ForEach(metric.series) { series in
        LabeledContent(series.title, value: latestValue(series))
      }
      if !samples.isEmpty {
        OpContainerMetricGraph(points: points)
      }
    }
  }
}
struct OpContainerMonitor: View {
  let api: PanelAPI
  let id: String
  private static let metrics: [OpContainerMetric] = [
    OpContainerMetric(title: "CPU", unit: "%", series: [.init(key: "cpuPercent", title: "CPU")]),
    OpContainerMetric(title: "内存", unit: "MB", series: [.init(key: "memory", title: "内存")]),
    OpContainerMetric(title: "网络", unit: "KB", series: [
      .init(key: "networkRX", title: "接收"), .init(key: "networkTX", title: "发送"),
    ]),
    OpContainerMetric(title: "磁盘 I/O", unit: "MB", series: [
      .init(key: "ioRead", title: "读取"), .init(key: "ioWrite", title: "写入"),
    ]),
  ]
  @State private var samples: [OpContainerSample] = []
  @State private var err = ""
  @State private var interval = 2
  @Environment(\.scenePhase) private var scene

  var body: some View {
    List {
      Picker("采样间隔", selection: $interval) {
        ForEach([1, 2, 5, 10], id: \.self) { seconds in
          Text(String(seconds) + " 秒").tag(seconds)
        }
      }
      if !err.isEmpty { Text(err).foregroundStyle(.red) }
      if samples.isEmpty && err.isEmpty { ProgressView("等待服务器采样") }
      ForEach(Self.metrics) { metric in
        OpContainerMetricSection(metric: metric, samples: samples)
      }
    }
    .navigationTitle("资源监控")
    .task(id: "\(interval):\(scene == .active)") { await collect() }
  }
  @MainActor private func collect() async {
    guard scene == .active else { return }
    while !Task.isCancelled {
      do {
        let path = "containers/stats/" + (try opHref(id))
        let raw = try await opGet(api, path)
        let values = opMap(raw).compactMapValues { (any: Any) -> Double? in
          guard let number = Double(opString(any)), number.isFinite else { return nil }
          return number
        }
        try opNeed(!values.isEmpty, "面板没有返回数值指标。")
        try Task.checkCancellation()
        samples.append(OpContainerSample(time: Date(), values: values))
        if samples.count > 60 { samples.removeFirst() }
        err = ""
      } catch { if !Task.isCancelled { err = error.localizedDescription } }
      do { try await Task.sleep(for: .seconds(interval)) } catch { break }
    }
  }
}
struct OpContainerBackups: View {
  let api: PanelAPI, name: String
  var body: some View {
    OpRecords(
      "容器备份",
      load: { p, _ in
        try await opPost(
          api, "backups/record/search",
          ["page": p, "pageSize": 30, "name": name, "type": "container", "detailName": ""])
      }, label: { opText($0, "fileName") },
      subtitle: { opText($0, "status") + " · " + opText($0, "createdAt") },
      tools: {
        NavigationLink("创建备份") {
          OpForm(
            "创建备份",
            fields: [
              .init("description", "说明"), .init("secret", "备份密码", .secret),
              .init("stopBefore", "备份前停止容器", .toggle),
            ], summary: name
          ) { d in
            try await opJob(
              api, "backups/backup",
              d.merging([
                "type": "container", "name": name, "detailName": "", "args": [] as [String],
              ]) { _, n in n })
          }
        }
      }
    ) { r in
      List {
        OpFacts(
          r,
          [
            ("fileDir", "目录"), ("fileName", "文件"), ("createdAt", "时间"), ("accountName", "账户"),
            ("status", "状态"), ("description", "说明"), ("message", "消息"),
          ])
        NavigationLink("恢复此备份") {
          OpForm(
            "恢复容器",
            fields: [.init("secret", "密码", .secret), .init("timeout", "超时（秒）", .integer, true)],
            initial: ["timeout": 300], summary: "将从 \(opText(r,"fileName")) 恢复 \(name)。"
          ) { d in
            try await opJob(
              api, "backups/recover",
              d.merging([
                "type": "container", "name": name, "detailName": "",
                "file": (opText(r, "fileDir") as NSString).appendingPathComponent(
                  opText(r, "fileName")), "downloadAccountID": opNumber(r, "downloadAccountID"),
                "backupRecordID": opNumber(r, "id"),
              ]) { _, n in n })
          }
        }
        OpAction("删除此备份", opText(r, "fileName")) {
          try await opPost(
            api, "backups/record/del", ["ids": [opNumber(r, "id")], "node": "local"])
        }
      }.navigationTitle("备份详情")
    }
  }
}
struct OpDockerUsage: View {
  let api: PanelAPI
  var body: some View {
    OpReader("用量与回收", load: { try await opDocker(api, "item/stats", ["name": "system"]) }) { v in
      let d = opMap(v)
      ForEach(
        [
          ["容器", "container", "container"], ["镜像", "image", "image"], ["卷", "volume", "volume"],
          ["构建缓存", "buildCache", "buildcache"],
        ], id: \.first
      ) { s in
        Section(s[0]) {
          LabeledContent("占用", value: opBytes(d[s[1] + "Usage"]))
          LabeledContent("可回收", value: opBytes(d[s[1] + "Reclaimable"]))
          OpAction("清理未使用的" + s[0], "仅在确定这些资源无需保留后继续。") {
            try await opJob(api, "containers/prune", ["pruneType": s[2], "withTagAll": false])
          }
        }
      }
    }
  }
}
