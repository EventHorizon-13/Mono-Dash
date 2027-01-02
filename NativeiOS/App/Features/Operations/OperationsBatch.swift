// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers

struct OpJSONDocument: FileDocument {
  static var readableContentTypes: [UTType] { [.json] }
  var data: Data
  init(data: Data) { self.data = data }
  init(configuration: ReadConfiguration) throws {
    guard let d = configuration.file.regularFileContents else { throw OpError("无法打开文件。") }
    data = d
  }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: data)
  }
}
struct OpJSONExport: View {
  let title: String, filename: String, read: () async throws -> [OpMap]
  @State private var exporting = false
  @State private var busy = false
  @State private var doc: OpJSONDocument?
  @State private var notice = ""
  var body: some View {
    Section {
      Button {
        Task { await prepare() }
      } label: {
        Label(title, image: MonoIcon.save.asset)
      }.disabled(busy)
      if busy { ProgressView() }
      if !notice.isEmpty { Text(notice).font(.caption).foregroundStyle(.secondary) }
    }.fileExporter(
      isPresented: $exporting, document: doc, contentType: .json, defaultFilename: filename
    ) { result in
      switch result {
      case .success: notice = "已保存文件。"
      case .failure(let e): notice = e.localizedDescription
      }
    }
  }
  @MainActor private func prepare() async {
    guard !busy else { return }
    busy = true
    defer { busy = false }
    do {
      let rows = try await read()
      try opNeed(!rows.isEmpty, "没有可导出的项目。")
      doc = OpJSONDocument(
        data: try JSONSerialization.data(
          withJSONObject: rows, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]))
      exporting = true
      notice = "共 \(rows.count) 项"
    } catch { notice = error.localizedDescription }
  }
}
struct OpBatchFirewall: View {
  let api: PanelAPI, u: Bool, p: String, type: String
  let rows: [OpMap]
  var body: some View {
    List {
      Section("已选 \(rows.count) 条") {
        ForEach(rows.indices, id: \.self) { i in
          let d = u ? opMap(rows[i]["rule"]) : rows[i]
          Text(
            opText(d, u ? "sourceAddress" : "address", "所有地址") + " → "
              + opText(d, u ? "destinationPort" : "port", "任意端口") + " · "
              + opText(d, u ? "action" : "strategy"))
        }
      }
      OpJSONExport(title: "导出选中规则", filename: "1panel-firewall-rules.json") {
        rows.map { r in
          let d = u ? opMap(r["rule"]) : r
          return [
            "family": u ? opText(opMap(d["scope"]), "family") : opText(d, "family"),
            "address": opText(d, u ? "sourceAddress" : "address"),
            "port": opText(d, u ? "destinationPort" : "port"), "protocol": opText(d, "protocol"),
            "strategy": opText(d, u ? "action" : "strategy"),
            "description": opText(d, "description"),
          ]
        }
      }
      let allowed =
        u
        ? rows.filter {
          let c = OpRuleCapabilities(row: $0)
          return c.delete || c.deleteBefore
        } : rows
      if allowed.count == rows.count && !allowed.isEmpty {
        OpAction("删除选中规则", "将从 \(p) 删除选中的 \(allowed.count) 条规则。") {
          let fw = OpFirewall(api: api)
          if !u {
            return try await fw.verified(
              false, "batch", ["type": type, "rules": allowed.map { opLegacy($0, type, "remove") }])
          }
          let caps = allowed.map { OpRuleCapabilities(row: $0) }
          return try await fw.verified(
            true, "rules/delete",
            [
              "uuids": Array(Set(caps.filter { $0.delete }.map { $0.uuid })),
              "beforeRules": caps.filter { $0.deleteBefore }.map {
                ["scope": $0.scope, "instanceKey": opText($0.observed, "instanceKey")] as OpMap
              },
            ])
        }
      } else if !rows.isEmpty {
        Label("选择中有受保护或只读的规则，不能批量删除。", image: MonoIcon.lock.asset)
      }
    }.navigationTitle("批量管理")
  }
}
struct OpTemplateExport: View {
  let api: PanelAPI
  var body: some View {
    OpJSONExport(title: "导出全部模板", filename: "1panel-compose-templates.json") {
      var result = [OpMap]()
      var page = 1
      var seen = Set<Int>()
      while true {
        try Task.checkCancellation()
        let x = try await opDocker(
          api, "template/search", ["page": page, "pageSize": 100, "info": ""])
        let rows = try opItems(x)
        let total = opNumber(opMap(x), "total")
        let count = result.count
        for r in rows where seen.insert(opNumber(r, "id")).inserted {
          result.append(r.filter { ["name", "description", "content"].contains($0.key) })
        }
        if result.count >= total || rows.count < 100 { break }
        try opNeed(result.count > count && result.count < 10000, "分页未前进或模板超过安全上限，未导出不完整文件。")
        page += 1
      }
      return result
    }
  }
}
struct OpDockerOverview: View {
  let api: PanelAPI
  var body: some View {
    OpReader(
      "运行概览",
      load: {
        async let status = opGet(api, "containers/status")
        async let limit = opGet(api, "containers/limit")
        async let metrics = opGet(api, "containers/list/stats")
        return try await ["status": status, "limit": limit, "stats": metrics] as OpMap
      }
    ) { x in
      let d = opMap(x)
      let s = opMap(d["status"])
      let l = opMap(d["limit"])
      Section("资源") {
        OpFacts(l, [("cpu", "CPU 核心")])
        LabeledContent("总内存", value: opBytes(l["memory"]))
      }
      Section("容器") {
        OpFacts(
          s,
          [
            ("containerCount", "总计"), ("running", "运行中"), ("exited", "已退出"), ("paused", "已暂停"),
            ("restarting", "重启中"), ("created", "已创建"), ("dead", "异常"),
          ])
      }
      Section("资源数量") {
        OpFacts(
          s,
          [
            ("composeCount", "编排"), ("composeTemplateCount", "模板"), ("imageCount", "镜像"),
            ("networkCount", "网络"), ("volumeCount", "卷"), ("repoCount", "仓库"),
          ])
      }
      let a = d["stats"] as? [OpMap] ?? []
      if !a.isEmpty {
        Section("资源使用") {
          ForEach(a.indices, id: \.self) { i in
            let r = a[i]
            NavigationLink {
              OpContainerMonitor(api: api, id: opText(r, "containerID"))
            } label: {
              VStack(alignment: .leading) {
                Text(opText(r, "containerID")).lineLimit(1).truncationMode(.middle)
                Text("CPU " + opText(r, "cpuPercent") + "% · 内存 " + opBytes(r["memoryUsage"])).font(
                  .caption
                ).foregroundStyle(.secondary)
              }
            }
          }
        }
      }
    }
  }
}

struct OpLegacyImport: View {
  let api: PanelAPI
  @State private var pick = false
  @State private var ask = false
  @State private var busy = false
  @State private var entries = [LegacyImportRule]()
  @State private var selection = Set<Int>()
  @State private var notice = ""
  var body: some View {
    List {
      Button("选择端口规则文件", image: MonoIcon.file.resource) { pick = true }.disabled(busy)
      if busy { ProgressView() }
      if !notice.isEmpty { Text(notice).font(.callout).textSelection(.enabled) }
      ForEach(entries) { entry in
        let b = entry.body
        Toggle(
          isOn: Binding(
            get: { selection.contains(entry.id) },
            set: { value in
              if value { selection.insert(entry.id) } else { selection.remove(entry.id) }
            })
        ) {
          VStack(alignment: .leading) {
            Text(
              b.isEmpty
                ? "第 " + String(entry.id + 1) + " 项"
                : opText(b, "port") + "/" + opText(b, "protocol") + " · " + opText(b, "strategy"))
            Text(opText(b, "address", "任意地址") + " · " + entry.explanation).font(.caption)
              .foregroundStyle(.secondary)
          }
        }.disabled(!entry.enabled || busy)
      }
      if !selection.isEmpty {
        Button("提交选中的 " + String(selection.count) + " 条规则") { ask = true }.disabled(busy)
      }
    }.navigationTitle("导入端口规则").confirmationDialog(
      "确认导入？更改可能影响远程连接。", isPresented: $ask, titleVisibility: .visible
    ) {
      Button("提交到服务器", role: .destructive) { Task { await run() } }
      Button("取消", role: .cancel) {}
    }.fileImporter(isPresented: $pick, allowedContentTypes: [.json]) { res in
      guard case .success(let url) = res else { return }
      Task { await prepare(url) }
    }
  }
  @MainActor private func prepare(_ url: URL) async {
    guard !busy else { return }
    busy = true
    defer { busy = false }
    selection = []
    entries = []
    notice = ""
    do {
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
      try opNeed(bytes <= 1024 * 1024, "文件超过 1 MB。")
      guard let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [Any] else {
        throw OpError("文件内容不是规则数组。")
      }
      let fw = OpFirewall(api: api)
      try opNeed(!(try await fw.unified()), "防火墙已升级；请重新进入。")
      let x = try await fw.post(
        "search", ["type": "port", "page": 1, "pageSize": 10000, "strategy": "", "info": ""])
      let existing = try opItems(x)
      try opNeed(opNumber(opMap(x), "total") <= existing.count, "未能读取全部现有规则，无法安全判断冲突。")
      entries = try LegacyImportRule.preview(raw, existing: existing)
      selection = Set(entries.filter { $0.state == .new }.map(\.id))
      notice = "重复项不会导入。冲突项默认不选，不会替换现有规则。"
    } catch { notice = error.localizedDescription }
  }
  @MainActor private func run() async {
    guard !busy, !selection.isEmpty else { return }
    busy = true
    defer { busy = false }
    let fw = OpFirewall(api: api)
    let chosen = entries.filter { selection.contains($0.id) && $0.enabled }
    var done = 0
    do {
      // Never resubmit a possibly applied request after a transport failure.
      for e in chosen {
        try Task.checkCancellation()
        _ = try await fw.verified(false, "port", e.body)
        done += 1
        selection.remove(e.id)
        entries.removeAll { $0.id == e.id }
      }
      notice = "成功导入 " + String(done) + " 条规则。"
    } catch {
      selection = []
      entries = []
      notice = "已确认导入 " + String(done) + " 条，后续已停止。请重新读取文件与服务器状态后核对：" + error.localizedDescription
    }
  }
}
