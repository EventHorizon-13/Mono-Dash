import Foundation
// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct OpSup {
  let api: PanelAPI
  func post(_ path: String, _ v: OpMap) async throws -> Any {
    try await opPost(api, "hosts/tool/" + path, v)
  }
  func status() async throws -> Any {
    do { return try await post("status", ["type": "supervisord"]) } catch let e as PanelAPIError
      where e.status == 404 || e.status == 405
    { return try await opPost(api, "hosts/tool", ["type": "supervisord", "operate": "status"]) }
  }
  func config(_ content: String?) async throws -> Any {
    var d: OpMap = ["type": "supervisord"]
    if let content { d["content"] = content }
    let op = content == nil ? "get" : "set"
    do { return try await post("config/" + op, d) } catch let e as PanelAPIError
      where e.status == 404 || e.status == 405
    {
      d["operate"] = op
      return try await post("config", d)
    }
  }
  func file(_ name: String, _ file: String, _ action: String, _ content: String = "") async throws
    -> Any
  {
    var d: OpMap = ["name": name, "file": file]
    if action == "get" {
      do { return try await post("supervisor/process/file/get", d) } catch let e as PanelAPIError
        where e.status == 404 || e.status == 405
      { /* legacy route */  }
    }
    d["operate"] = action
    if action == "update" { d["content"] = content }
    return try await post("supervisor/process/file", d)
  }
}
struct SupervisorHome: View {
  let api: PanelAPI
  var sup: OpSup { .init(api: api) }
  var body: some View {
    OpReader("Supervisor", load: { try await sup.status() }) { x in
      let rr = opMap(x)
      let s = rr["config"] as? OpMap ?? rr
      let installed = opBool(s, "isExist")
      let ctl = opBool(s, "ctlExist")
      let needsInit = s["init"] == nil || opBool(s, "init")
      Section("服务") {
        LabeledContent("已安装", value: installed ? "是" : "否")
        OpFacts(
          s,
          [
            ("version", "版本"), ("status", "状态"), ("serviceName", "服务名称"), ("configPath", "配置路径"),
            ("includeDir", "导入目录"), ("logPath", "日志路径"), ("msg", "状态消息"),
          ])
      }
      if installed && ctl {
        NavigationLink("初始化") {
          OpForm(
            "初始化 Supervisor",
            fields: [
              .init("configPath", "配置文件路径", .text, true), .init("serviceName", "服务名", .text, true),
            ],
            initial: [
              "configPath": opText(s, "configPath"), "serviceName": opText(s, "serviceName"),
            ]
          ) { v in try await sup.post("init", v.merging(["type": "supervisord"]) { _, n in n }) }
        }
      }
      if installed && !ctl {
        Text("未找到 supervisorctl，请先完成服务器安装与配置。").foregroundStyle(.secondary)
      }
      if installed && ctl && !needsInit {
        Section("管理") {
          NavigationLink("主日志") { OpSupervisorLog(api: api, name: "supervisor", file: nil) }
          NavigationLink("托管进程") { OpSupervisorProcesses(api: api) }
          NavigationLink("主配置文件") {
            OpForm(
              "保存主配置", fields: [.init("content", "Supervisor 配置文件", .multiline, true)],
              load: {
                let x = try await sup.config(nil)
                guard let c = opMap(x)["content"] as? String else { throw OpError("配置读取失败") }
                return ["content": c]
              }
            ) { v in try await sup.config(opText(v, "content")) }
          }
          let options = [
            (
              opText(s, "status").lowercased() == "running" ? "停止" : "启动",
              opText(s, "status").lowercased() == "running" ? "stop" : "start"
            ), ("重启", "restart"),
          ]
          ForEach(options, id: \.0) { a in
            OpAction(a.0 + "服务", opText(s, "serviceName")) {
              try await sup.post("operate", ["type": "supervisord", "operate": a.1])
            }
          }
        }
      }
    }
  }
}
struct OpSupervisorProcesses: View {
  let api: PanelAPI
  var sup: OpSup { .init(api: api) }
  var body: some View {
    OpRecords(
      "托管进程", load: { _, _ in try await opGet(api, "hosts/tool/supervisor/process") },
      label: { opText($0, "name") },
      subtitle: { d in
        let a = d["status"] as? [OpMap] ?? []
        return a.map { opText($0, "status") }.joined(separator: " · ")
      }, tools: { NavigationLink("添加进程") { OpProcessForm(api: api, r: nil) } }
    ) { r in
      let name = opText(r, "name")
      List {
        Section("配置") {
          OpFacts(
            r,
            [
              ("name", "名称"), ("command", "命令"), ("dir", "目录"), ("user", "运行用户"),
              ("numprocs", "实例数"), ("autoStart", "自动启动"), ("autoRestart", "自动重启"), ("msg", "状态消息"),
            ])
        }
        if let a = r["status"] as? [OpMap] {
          Section("实例") {
            ForEach(a.indices, id: \.self) { i in
              let d = a[i]
              OpFacts(
                d,
                [
                  ("name", "名称"), ("status", "状态"), ("PID", "PID"), ("pid", "PID"),
                  ("uptime", "运行时长"),
                ])
            }
          }
        }
        Section("文件") {
          ForEach(["out.log", "err.log"], id: \.self) { file in
            NavigationLink(file) { OpSupervisorLog(api: api, name: name, file: file) }
          }
          NavigationLink("编辑配置文件") {
            OpForm(
              "保存配置", fields: [.init("content", "进程配置", .multiline, true)], summary: name,
              load: {
                let x = try await sup.file(name, "config", "get")
                guard let s = x as? String else { throw OpError("配置读取失败") }
                return ["content": s]
              }
            ) { d in try await sup.file(name, "config", "update", opText(d, "content")) }
          }
        }
        Section("操作") {
          let directory = opText(r, "dir")
          if directory.hasPrefix("/") {
            NavigationLink("工作目录") { FilesHome(api: api, initialPath: directory) }
          }
          NavigationLink("编辑进程") { OpProcessForm(api: api, r: r) }
          ForEach([("启动", "start"), ("停止", "stop"), ("重启", "restart"), ("删除", "delete")], id: \.0) {
            a in
            OpAction(a.0, name) {
              try await sup.post("supervisor/process", ["name": name, "operate": a.1])
            }
          }
        }
      }.navigationTitle(name)
    }
  }
}
struct OpProcessForm: View {
  let api: PanelAPI, r: OpMap?
  var body: some View {
    let fields: [OpField] =
      (r == nil ? [.init("name", "名称", .text, true)] : []) + [
        .init("command", "启动命令", .text, true), .init("dir", "工作目录"), .init("user", "运行用户"),
        .init("numprocs", "实例数", .integer, true),
        .init("autoStart", "自动启动", .pick(["true", "false"])),
        .init("autoRestart", "自动重启", .pick(["true", "false", "unexpected"])),
        .init("environment", "环境变量", .multiline),
      ]
    return OpForm(
      r == nil ? "创建托管进程" : "更新托管进程", fields: fields,
      initial: r?.filter {
        ["name", "command", "dir", "user", "numprocs", "autoStart", "autoRestart", "environment"]
          .contains($0.key)
      } ?? ["numprocs": 1], summary: r.map { opText($0, "name") } ?? ""
    ) { v in
      var d = v
      let n = opNumber(v, "numprocs")
      try opNeed(n > 0 && n <= 1024, "实例数应在 1–1024 之间。")
      d["numprocs"] = String(n)
      d["operate"] = r == nil ? "create" : "update"
      return try await OpSup(api: api).post("supervisor/process", d)
    }
  }
}

struct OpSupervisorLog: View {
  let api: PanelAPI, name: String, file: String?
  @State private var tail = 500
  @State private var follow = false
  @State private var error = ""
  @State private var lines = ""
  @State private var busy = true
  @State private var generation = 0
  @Environment(\.scenePhase) private var scene

  var body: some View {
    List {
      Picker("最近行数", selection: $tail) {
        ForEach([100, 500, 1000], id: \.self) { Text(String($0)).tag($0) }
      }
      Toggle("自动刷新", isOn: $follow)
      if busy { ProgressView() }
      if !error.isEmpty { Text(error).foregroundStyle(.red) }
      if !lines.isEmpty {
        Text(lines).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
        ShareLink(item: lines) { Label("分享这段日志", systemImage: "square.and.arrow.up") }
      }
      if let file {
        OpAction("清空日志", name + " · " + file) {
          try await OpSup(api: api).file(name, file, "clear")
        }
      }
    }.navigationTitle(file ?? "Supervisor 主日志").toolbar {
      Button("刷新", systemImage: "arrow.clockwise") { generation += 1 }
    }.task(id: "\(tail):\(follow):\(generation):\(scene == .active)") {
      guard scene == .active else { return }
      await run()
    }
  }
  @MainActor private func run() async {
    busy = true
    repeat {
      do {
        let type = file == nil ? "supervisord" : "supervisor"
        let readName = file.map { name + "." + $0 } ?? "supervisor"
        let payload: OpMap = ["type": type, "name": readName, "page": 1, "pageSize": tail, "latest": true, "taskID": ""]
        let query = ["operateNode": "local"]
        let value: Any
        do { value = try await api.request("POST", "/api/v2/files/read/" + type, body: payload, query: query) }
        catch let e as PanelAPIError where e.status == 404 || e.status == 405 {
          value = try await api.request("POST", "/api/v2/files/read", body: payload, query: query)
        }
        try Task.checkCancellation()
        guard let log = value as? OpMap, log["lines"] != nil else { throw OpError("无法识别日志格式。") }
        lines = opLines(log, "lines").joined(separator: "\n")
        error = ""
      } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
      busy = false
      if !follow { break }
      do { try await Task.sleep(for: .seconds(3)) } catch { break }
    } while !Task.isCancelled
  }
}
