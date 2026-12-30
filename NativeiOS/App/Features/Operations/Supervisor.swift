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
      let needsInit = opBool(s, "init")
      Section("服务") {
        LabeledContent("已安装", value: installed ? "是" : "否")
        OpFacts(
          s,
          [
            ("version", "版本"), ("status", "状态"), ("serviceName", "服务名称"), ("configPath", "配置路径"),
            ("includeDir", "导入目录"), ("logPath", "日志路径"), ("msg", "状态消息"),
          ])
      }
      if installed && ctl && needsInit {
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
      if installed && ctl && !needsInit {
        Section("管理") {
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
            NavigationLink(file) {
              OpReader(file, load: { try await sup.file(name, file, "get") }) { x in
                Text(opString(x)).font(.system(.footnote, design: .monospaced)).textSelection(
                  .enabled)
                OpAction("清空日志", name + " · " + file) { try await sup.file(name, file, "clear") }
              }
            }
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
