// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers

struct OpComposeList: View {
  let api: PanelAPI
  var body: some View {
    OpRecords(
      "编排", load: { p, q in try await opDocker(api, "compose/search", opPage(p, q)) },
      label: { opText($0, "name") },
      subtitle: { r in
        let count = OpComposeData.counts(r)
        return String(count.running) + " / " + String(count.total) + " 运行中"
      },
      tools: { NavigationLink("新建编排") { OpComposeCreate(api: api, initial: [:]) } }
    ) { r in OpComposeDetail(api: api, r: r) }
  }
}
struct OpComposeCreate: View {
  let api: PanelAPI, initial: OpMap
  var body: some View {
    OpForm(
      "创建编排",
      fields: [
        .init("name", "名称", .text, true), .init("file", "Compose YAML", .multiline, true),
        .init("env", "环境变量（每行 KEY=VALUE）", .lines), .init("forcePull", "强制拉取镜像", .toggle),
      ], initial: initial, summary: "面板先验证 YAML，再创建并启动服务。"
    ) { v in
      var b = v
      let env = opLines(b, "env").joined(separator: "\n")
      let task = opTid()
      b["from"] = "edit"
      b["path"] = ""
      b["template"] = NSNull()
      b["env"] = env
      b["envStr"] = env
      b["envFileContent"] = "env_file:\n  - 1panel.env"
      b["taskID"] = task
      do {
        let valid = try await opDocker(api, "compose/test", b)
        try opNeed((valid as? Bool) == true, "Compose 校验失败，未启动。")
      } catch let PanelAPIError.business(code, msg)
        where (code == 400 || code == 500) && msg.contains("cannot unmarshal string")
        && msg.contains("ComposeCreate.env") && msg.contains("[]string")
      {
        b["env"] = opLines(v, "env")
        let valid = try await opDocker(api, "compose/test", b)
        try opNeed((valid as? Bool) == true, "Compose 校验失败，未启动。")
      }
      _ = try await opDocker(api, "compose", b)
      return OpJobReceipt(api: api, id: task)
    }
  }
}
struct OpComposeDetail: View {
  let api: PanelAPI, r: OpMap
  var name: String { opText(r, "name") }
  var path: String { opText(r, "path") }
  var body: some View {
    List {
      Section("编排") {
        OpFacts(
          r,
          [
            ("createdBy", "创建者"), ("createdAt", "创建时间"), ("path", "路径"), ("configFile", "配置文件"),
            ("workdir", "工作目录"),
          ])
      }
      Section("服务") {
        ForEach((r["containers"] as? [OpMap] ?? []).indices, id: \.self) { i in
          let s = (r["containers"] as? [OpMap] ?? [])[i]
          NavigationLink(opText(s, "name")) {
            OpContainerDetail(api: api, r: s.merging(["isFromCompose": true]) { _, n in n })
          }
        }
      }
      Section("终端") {
        let containers = r["containers"] as? [OpMap] ?? []
        if containers.isEmpty { Text("没有可连接的容器").foregroundStyle(.secondary) }
        ForEach(containers.indices, id: \.self) { i in
          let c = containers[i]
          NavigationLink(opText(c, "name", "连接终端")) {
            OpExec(api: api, id: opText(c, "containerID"))
          }.disabled(opText(c, "containerID").isEmpty)
        }
      }
      Section("管理") {
        NavigationLink("日志") { OpDockerLog(api: api, name: name, composePath: path) }
        NavigationLink("编辑 YAML") {
          OpForm(
            "更新编排",
            fields: [
              .init("content", "Compose YAML", .multiline, true), .init("env", "环境变量", .lines),
              .init("forcePull", "强制拉取", .toggle),
            ], summary: name,
            load: {
              let content = try await opDocker(
                api, "inspect", ["type": "compose", "id": name, "detail": path])
              return ["content": opString(content), "env": OpComposeData.env(r["env"])]
            }
          ) { v in
            var body = v
            let envs = opLines(v, "env")
            body["env"] = envs.isEmpty ? [""] : envs
            return try await opJob(
              api, "containers/compose/update",
              body.merging([
                "name": name, "path": path, "detailPath": path, "createdBy": opText(r, "createdBy"),
              ]) { _, n in n })
          }
        }
        ForEach([("启动", "up"), ("停止", "stop"), ("重启", "restart")], id: \.0) { a in
          OpAction(a.0, name) {
            try await opDocker(
              api, "compose/operate",
              ["name": name, "path": path, "operation": a.1, "force": false, "withFile": false])
          }
        }
        NavigationLink("移除编排") {
          OpForm(
            "移除编排",
            fields: [.init("withFile", "同时删除服务器上的编排文件", .toggle), .init("force", "强制删除", .toggle)],
            summary: "将删除 " + name + "。默认不删除源文件。"
          ) { v in
            try await opDocker(
              api, "compose/operate",
              v.merging(["name": name, "path": path, "operation": "delete"]) { _, b in b })
          }
        }
      }
    }.navigationTitle(name)
  }
}
struct OpTemplateList: View {
  let api: PanelAPI
  var body: some View {
    OpRecords(
      "编排模板", load: { p, q in try await opDocker(api, "template/search", opPage(p, q)) },
      label: { opText($0, "name") }, subtitle: { opText($0, "description") },
      tools: {
        Section {
          NavigationLink("新建模板") { templateForm(nil) }
          NavigationLink("从文件导入") { OpTemplateImport(api: api) }
          OpTemplateExport(api: api)
        }
      }
    ) { r in
      List {
        Section("YAML") {
          Text(opText(r, "content")).font(.system(.footnote, design: .monospaced)).textSelection(
            .enabled)
        }
        NavigationLink("以此模板创建编排") {
          OpComposeCreate(api: api, initial: ["file": opText(r, "content")])
        }
        NavigationLink("编辑模板") { templateForm(r) }
        OpAction("删除模板", opText(r, "name")) {
          try await opDocker(api, "template/del", ["ids": [opNumber(r, "id")]])
        }
      }.navigationTitle(opText(r, "name"))
    }
  }
  func templateForm(_ r: OpMap?) -> some View {
    OpForm(
      r == nil ? "新建模板" : "编辑模板",
      fields: (r == nil ? [OpField("name", "名称", .text, true)] : []) + [
        .init("description", "说明"), .init("content", "Compose YAML", .multiline, true),
      ], initial: r?.filter { ["description", "content"].contains($0.key) } ?? [:]
    ) { v in
      var b = v
      if let r { b["id"] = opNumber(r, "id") }
      return try await opDocker(api, r == nil ? "template" : "template/update", b)
    }
  }
}
struct OpTemplateImport: View {
  let api: PanelAPI
  @State private var pick = false
  @State private var templates = [OpMap]()
  @State private var err = ""
  var body: some View {
    List {
      Button("选择 JSON 文件") { pick = true }
      if !err.isEmpty { Text(err).foregroundStyle(.red) }
      ForEach(templates.indices, id: \.self) { i in Text(opText(templates[i], "name")) }
      if !templates.isEmpty {
        OpAction("导入 \(templates.count) 个模板", "仅保存模板，不会启动其中服务。") {
          try await opDocker(api, "template/batch", ["templates": templates])
        }
      }
    }.navigationTitle("导入模板").fileImporter(isPresented: $pick, allowedContentTypes: [.json]) { r in
      do {
        let url = try r.get()
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        try opNeed(size <= 4 * 1024 * 1024, "文件超过 4 MB。")
        let rows = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [OpMap] ?? []
        try opNeed(
          !rows.isEmpty
            && rows.allSatisfy { !opText($0, "name").isEmpty && !opText($0, "content").isEmpty },
          "每个模板必须有名称和内容。")
        templates = rows.map { r in
          [
            "name": opText(r, "name"), "description": opText(r, "description"),
            "content": opText(r, "content"),
          ]
        }
        err = ""
      } catch {
        err = error.localizedDescription
        templates = []
      }
    }
  }
}
struct OpImages: View {
  let api: PanelAPI
  var body: some View {
    OpRecords(
      "镜像",
      load: { p, q in
        var b = opPage(p, q, "name")
        b["order"] = "descending"
        b["orderBy"] = "createdAt"
        return try await opDocker(api, "image/search", b)
      }, label: { opText($0, "tags", opText($0, "id")) },
      subtitle: { opBytes($0["size"]) + " · " + (opBool($0, "isUsed") ? "使用中" : "未使用") },
      tools: {
        Section {
          NavigationLink("拉取镜像") { OpImageTransfer(api: api, push: nil) }
          NavigationLink("构建镜像") {
            OpForm(
              "构建镜像",
              fields: [
                .init("name", "镜像名", .text, true),
                .init("from", "Dockerfile 来源", .pick(["edit", "path"])),
                .init("dockerfile", "Dockerfile 内容或服务器路径", .dockerfile(api, sourceKey: "from"), true),
                .init("tags", "其他标签（每行一项）", .lines), .init("args", "构建参数（每行一项）", .lines),
              ]
            ) { d in try await opJob(api, "containers/image/build", d) }
          }
          OpAction("清理构建缓存", "清理全部未使用的构建缓存。") {
            try await opJob(api, "containers/prune", ["pruneType": "buildcache", "withTagAll": true])
          }
          NavigationLink("清理镜像") {
            OpForm("清理镜像", fields: [.init("withTagAll", "包括有标签但未被容器使用的镜像", .toggle)],
              summary: "默认仅清理悬空镜像。打开上方开关会扩大清理范围，请确认不需要这些镜像。"
            ) { v in
              try await opJob(api, "containers/prune", ["pruneType": "image", "withTagAll": opBool(v, "withTagAll")])
            }
          }
          NavigationLink("导入归档") {
            OpForm("导入归档", fields: [.init("paths", "服务器上的归档路径（每行一项）", .serverPaths(api), true)]) { d in
              try await opJob(api, "containers/image/load", d)
            }
          }
        }
      }
    ) { r in OpImageDetail(api: api, r: r) }
  }
}
struct OpImageDetail: View {
  let api: PanelAPI, r: OpMap
  var id: String { opText(r, "id") }
  var tags: [String] { opLines(r, "tags") }
  var name: String { tags.first ?? id }
  var body: some View {
    List {
      OpFacts(r, [("id", "ID"), ("tags", "标签"), ("createdAt", "创建时间"), ("description", "说明")])
      LabeledContent("大小", value: opBytes(r["size"]))
      NavigationLink("使用此镜像的容器") {
        OpReader("关联容器", load: { try await opDocker(api, "list/byimage", ["name": name]) }) { x in
          let a = x as? [OpMap] ?? []
          if a.isEmpty { Text("没有关联容器") }
          ForEach(a.indices, id: \.self) { i in OpFacts(a[i], [("name", "容器"), ("state", "状态")]) }
        }
      }
      if !tags.filter({ !$0.isEmpty && $0 != "<none>" }).isEmpty {
        OpAction("更新镜像标签", tags.joined(separator: ", ")) {
          try await opPullImages(api, repo: 0, names: tags.filter { !$0.isEmpty && $0 != "<none>" })
        }
      }
      NavigationLink("推送到仓库") { OpImageTransfer(api: api, push: name) }
      NavigationLink("编辑标签") {
        OpForm(
          "设置标签", fields: [.init("tags", "标签（每行一项）", .lines, true)], initial: ["tags": tags],
          summary: name
        ) { v in try await opDocker(api, "image/tag", ["sourceID": id, "tags": opLines(v, "tags")])
        }
      }
      NavigationLink("导出归档") {
        OpForm(
          "导出镜像",
          fields: [
            .init("tagName", "镜像标签", .text, true), .init("path", "服务器上的目录", .serverPath(api, folders: true), true),
            .init("name", "归档文件名", .text, true),
          ], initial: ["tagName": name]
        ) { v in
          _ = try FilePaths.leaf(opText(v, "name"))
          return try await opJob(api, "containers/image/save", v)
        }
      }
      if !opBool(r, "isUsed") {
        OpAction("移除镜像", name) {
          try await opJob(api, "containers/image/remove", ["names": [id], "force": false])
        }
      }
    }.navigationTitle(name)
  }
}
private func opPullImages(_ api: PanelAPI, repo: Int, names: [String]) async throws -> Any {
  try opNeed((1...100).contains(names.count), "请填写 1–100 个镜像名称。")
  let id = opTid()
  var request: OpMap = ["repoID": repo, "imageName": names, "taskID": id]
  do { _ = try await opDocker(api, "image/pull", request) }
  catch let PanelAPIError.business(code, msg)
    where code == 400 && msg.contains("unmarshal array into Go struct field ImagePull.imageName of type string")
  {
    // Older server rejects arrays before any pull. Never silently drop requested names.
    try opNeed(names.count == 1, "旧版面板仅支持单个镜像拉取，请逐项提交。")
    request["imageName"] = names[0]
    _ = try await opDocker(api, "image/pull", request)
  }
  return OpJobReceipt(api: api, id: id)
}
struct OpImageTransfer: View {
  let api: PanelAPI, push: String?
  @State private var repo = 0
  var body: some View {
    OpReader(push == nil ? "拉取镜像" : "推送镜像", load: { try await opGet(api, "containers/repo") }) {
      x in
      let a = x as? [OpMap] ?? []
      Picker("仓库", selection: $repo) {
        if push == nil { Text("默认").tag(0) }
        ForEach(a.indices, id: \.self) { i in Text(opText(a[i], "name")).tag(opNumber(a[i], "id")) }
      }
      NavigationLink("填写镜像名称") {
        if let push {
          OpForm("推送镜像", fields: [.init("name", "目标镜像名", .text, true)], summary: push) { v in
            try await opJob(
              api, "containers/image/push",
              ["repoID": repo, "tagName": push, "name": opText(v, "name")])
          }
        } else {
          OpForm("拉取镜像", fields: [.init("images", "镜像名称及标签（每行一项）", .lines, true)]) { v in
            try await opPullImages(api, repo: repo, names: opLines(v, "images"))
          }
        }
      }.disabled(push != nil && repo == 0)
    }
  }
}
struct OpRepos: View {
  let api: PanelAPI
  var body: some View {
    OpRecords(
      "镜像仓库", load: { p, q in try await opDocker(api, "repo/search", opPage(p, q)) },
      label: { opText($0, "name") }, subtitle: { opText($0, "downloadUrl") },
      tools: { NavigationLink("添加仓库") { edit(nil) } }
    ) { r in
      List {
        OpFacts(
          r,
          [
            ("name", "名称"), ("downloadUrl", "地址"), ("protocol", "协议"), ("status", "状态"),
            ("message", "说明"),
          ])
        if opNumber(r, "id") != 1 {
          NavigationLink("编辑仓库") { edit(r) }
          OpAction("检查连接", opText(r, "name")) {
            try await opDocker(api, "repo/status", ["id": opNumber(r, "id")])
          }

          OpAction("删除仓库", opText(r, "name")) {
            try await opDocker(api, "repo/del", ["id": opNumber(r, "id")])
          }
        }
      }.navigationTitle(opText(r, "name"))
    }
  }
  func edit(_ r: OpMap?) -> some View {
    OpForm(
      r == nil ? "添加仓库" : "编辑仓库",
      fields: (r == nil ? [OpField("name", "名称", .text, true)] : []) + [
        .init("downloadUrl", "仓库地址", .text, true),
        .init("protocol", "协议", .pick(["https", "http"])), .init("auth", "需要验证", .toggle),
        .init("username", "用户名"), .init("password", "密码", .secret),
      ],
      initial: r?.filter { ["downloadUrl", "username", "auth", "protocol"].contains($0.key) } ?? [:]
    ) { v in
      var d = v
      if opBool(d, "auth") {
        let previous = opText(r ?? [:], "password")
        if opText(d, "password").isEmpty && !previous.isEmpty && previous != "<UN-SET>" {
          d["password"] = previous
        }
        try opNeed(
          !opText(d, "username").isEmpty && !opText(d, "password").isEmpty, "请输入仓库的用户名和密码。")
      }
      if let r { d["id"] = opNumber(r, "id") }
      return try await opDocker(api, r == nil ? "repo" : "repo/update", d)
    }
  }
}
struct OpNetworks: View {
  let api: PanelAPI
  var body: some View {
    OpRecords(
      "网络", load: { p, q in try await opDocker(api, "network/search", opPage(p, q)) },
      label: { opText($0, "name") },
      subtitle: { opText($0, "driver") + " · " + opText($0, "subnet") },
      tools: {
        Section {
          NavigationLink("新建网络") {
            OpForm(
              "创建网络",
              fields: [
                .init("name", "名称", .text, true),
                .init("driver", "驱动", .pick(["bridge", "macvlan", "ipvlan", "overlay"])),
                .init("options", "驱动选项 KEY=VALUE", .lines), .init("labels", "标签 KEY=VALUE", .lines),
                .init("ipv4", "IPv4", .toggle), .init("subnet", "IPv4 子网"),
                .init("gateway", "IPv4 网关"), .init("ipRange", "IPv4 地址范围"),
                .init("ipv6", "IPv6", .toggle), .init("subnetV6", "IPv6 子网"),
                .init("gatewayV6", "IPv6 网关"), .init("ipRangeV6", "IPv6 地址范围"),
                .init(
                  "auxAddress", "保留 IPv4 地址",
                  .objects([
                    .init("key", "主机名", [], nil, true), .init("value", "IPv4 地址", [], nil, true),
                  ])),
                .init(
                  "auxAddressV6", "保留 IPv6 地址",
                  .objects([
                    .init("key", "主机名", [], nil, true), .init("value", "IPv6 地址", [], nil, true),
                  ])),
              ], initial: ["ipv4": true]
            ) { v in try await opDocker(api, "network", v) }
          }
          OpAction("清理未使用的网络") {
            try await opJob(api, "containers/prune", ["pruneType": "network", "withTagAll": false])
          }
        }
      }
    ) { r in
      List {
        OpFacts(
          r,
          [
            ("name", "名称"), ("driver", "驱动"), ("subnet", "子网"), ("gateway", "网关"), ("id", "ID"),
            ("createdAt", "创建时间"), ("labels", "标签"),
          ])
        NavigationLink("检查网络配置") {
          OpReader(
            "Docker Inspect",
            load: {
              try await opDocker(
                api, "inspect", ["id": opText(r, "name"), "type": "network", "detail": ""])
            }
          ) { x in
            Text(opDump(x)).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
          }
        }
        if !["bridge", "host", "none"].contains(opText(r, "name")) {
          OpAction("删除网络", opText(r, "name")) {
            try await opDocker(api, "network/del", ["names": [opText(r, "name")]])
          }
        }
      }.navigationTitle(opText(r, "name"))
    }
  }
}
struct OpVolumes: View {
  let api: PanelAPI
  var body: some View {
    OpReader("存储卷", load: { try await opGet(api, "containers/volume") }) { x in
      let rows = x as? [OpMap] ?? []
      if rows.isEmpty { ContentUnavailableView("没有存储卷", systemImage: "externaldrive") }
      ForEach(rows.indices, id: \.self) { i in
        Label(opText(rows[i], "option"), systemImage: "externaldrive").textSelection(.enabled)
      }
    }
  }
}
struct OpEngine: View {
  let api: PanelAPI
  var body: some View {
    List {
      Section("服务") {
        ForEach([("启动", "start"), ("停止", "stop"), ("重启", "restart")], id: \.0) { a in
          OpAction(a.0 + " Docker", "可能影响此服务器上所有容器。") {
            try await opDocker(api, "docker/operate", ["operation": a.1])
          }
        }
      }
      NavigationLink("引擎配置") {
        OpReader("引擎配置", load: { try await opGet(api, "containers/daemonjson") }) { x in
          let d = opMap(x)
          OpFacts(
            d,
            [
              ("version", "版本"), ("isSwarm", "Swarm"), ("registryMirrors", "加速器"),
              ("insecureRegistries", "非安全仓库"), ("ipv6", "IPv6"), ("iptables", "iptables"),
              ("liveRestore", "Live Restore"), ("cgroupDriver", "Cgroup"),
            ])
          ForEach(
            [
              ("加速器", "registryMirrors", "registry-mirrors"),
              ("非安全仓库", "insecureRegistries", "insecure-registries"),
            ], id: \.0
          ) { a in
            NavigationLink(a.0) {
              OpForm(
                "修改" + a.0, fields: [.init("values", a.0 + "（每行一项）", .lines)],
                initial: ["values": opLines(d, a.1)]
              ) { v in
                try await opDocker(
                  api, "daemonjson/update",
                  ["key": a.2, "value": opLines(v, "values").joined(separator: ",")])
              }
            }
          }
          NavigationLink("Cgroup 驱动") {
            OpForm(
              "修改 Cgroup 驱动", fields: [.init("value", "驱动", .pick(["cgroupfs", "systemd"]))],
              initial: ["value": opText(d, "cgroupDriver")]
            ) { v in
              try await opDocker(
                api, "daemonjson/update", ["key": "cgroup-driver", "value": opText(v, "value")])
            }
          }
          ForEach(
            [("iptables", "iptables", "iptables"), ("实时恢复", "liveRestore", "LiveRestore")], id: \.0
          ) { a in
            if a.2 == "LiveRestore" && opBool(d, "isSwarm") {
              LabeledContent(a.0, value: "Swarm 模式不可用")
            } else {
            OpAction((opBool(d, a.1) ? "禁用" : "启用") + a.0, "Docker 引擎配置将被更新。") {
              let on = !opBool(d, a.1)
              return try await opDocker(
                api, "daemonjson/update",
                [
                  "key": a.2,
                  "value": a.2 == "LiveRestore" ? (on ? "enable" : "disable") : String(on),
                ])
            }
            }
          }
          NavigationLink("日志轮换") {
            OpForm(
              "配置日志轮换",
              fields: [
                .init("logMaxSize", "每份大小", .text, true), .init("logMaxFile", "保留份数", .text, true),
              ], initial: d.filter { ["logMaxSize", "logMaxFile"].contains($0.key) }
            ) { v in try await opDocker(api, "logoption/update", v) }
          }
          NavigationLink("IPv6 选项") {
            OpForm(
              "更新 IPv6",
              fields: [
                .init("fixedCidrV6", "固定 IPv6 CIDR"), .init("ip6Tables", "ip6tables", .toggle),
                .init("experimental", "实验功能", .toggle),
              ],
              initial: d.filter { ["fixedCidrV6", "ip6Tables", "experimental"].contains($0.key) }
            ) { v in try await opDocker(api, "ipv6option/update", v) }
          }
        }
      }
      NavigationLink("Docker Sock 路径") {
        OpForm("修改 Docker Sock 路径", fields: [.init("value", "Socket 路径", .text, true)],
          summary: "填入此服务器上实际存在的 Docker Socket 路径。",
          load: {
            let settings = opMap(try await opPost(api, "settings/search", [:]))
            try opNeed(settings["dockerSockPath"] != nil, "面板未返回 Docker Socket 路径。")
            return ["value": opText(settings, "dockerSockPath")]
          }) { v in
            try await opPost(api, "settings/update", ["key": "DockerSockPath", "value": opText(v, "value")])
          }
      }
      NavigationLink("编辑 daemon.json") {
        OpForm(
          "保存 daemon.json", fields: [.init("file", "daemon.json", .multiline, true)],
          summary: "可能重启 Docker 服务。",
          load: { ["file": opString(try await opGet(api, "containers/daemonjson/file"))] }
        ) { v in
          try opNeed(
            (try? JSONSerialization.jsonObject(with: Data(opText(v, "file").utf8))) is OpMap,
            "必须是有效的 JSON 对象。")
          return try await opDocker(api, "daemonjson/update/byfile", v)
        }
      }
    }.navigationTitle("Docker 引擎")
  }
}
