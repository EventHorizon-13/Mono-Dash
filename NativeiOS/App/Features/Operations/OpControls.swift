import Foundation
// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

typealias OpLoad = () async throws -> Any
struct OpJobReceipt {
  let api: PanelAPI, id: String
  var unifiedFirewall = false
}
typealias OpSend = (OpMap) async throws -> Any
struct OpPart: Identifiable {
  let id: String, title: String, choices: [String], optionsKey: String?, required: Bool
  init(
    _ id: String, _ title: String, _ choices: [String] = [], _ optionsKey: String? = nil,
    _ required: Bool = false
  ) {
    self.id = id
    self.title = title
    self.choices = choices
    self.optionsKey = optionsKey
    self.required = required
  }
}
enum OpKind {
  case text, multiline, secret, integer, toggle, lines
  case pick([String])
  case options(String)
  case objects([OpPart])
  case serverPath(PanelAPI, folders: Bool)
  case serverPaths(PanelAPI)
  case dockerfile(PanelAPI, sourceKey: String)
}
struct OpField: Identifiable {
  let id: String, title: String, kind: OpKind, required: Bool, note: String
  init(
    _ key: String, _ title: String, _ kind: OpKind = .text, _ required: Bool = false,
    _ note: String = ""
  ) {
    self.id = key
    self.title = title
    self.kind = kind
    self.required = required
    self.note = note
  }
}
struct OpForm: View {
  let title: String, fields: [OpField], summary: String
  let load: (() async throws -> OpMap)?
  let send: OpSend
  @State private var values: OpMap
  @State private var busy = false
  @State private var ready = false
  @State private var ask = false
  @State private var submitted = false
  @State private var error = ""
  @State private var result = ""
  @State private var receipt: OpJobReceipt?
  init(
    _ title: String, fields: [OpField] = [], initial: OpMap = [:], summary: String = "",
    load: (() async throws -> OpMap)? = nil, send: @escaping OpSend
  ) {
    self.title = title
    self.fields = fields
    self.summary = summary
    self.load = load
    self.send = send
    _values = State(initialValue: initial)
  }
  var body: some View {
    Form {
      if !summary.isEmpty { Section { Text(summary).foregroundStyle(.secondary) } }
      if !ready && !busy && error.isEmpty || busy { ProgressView() }
      if !error.isEmpty {
        Section("未完成") {
          Text(error).foregroundStyle(.red).textSelection(.enabled)
          if !ready { Button("重新读取") { Task { await prepare() } } }
        }
      }
      if ready {
        ForEach(fields) { f in
          Section {
            field(f).disabled(busy || submitted)
          } footer: {
            if !f.note.isEmpty { Text(f.note) }
          }
        }
      }
      if submitted {
        Section {
          Label("请求已被面板接受", systemImage: "checkmark.circle")
          if !result.isEmpty { Text(result).textSelection(.enabled) }
          if let receipt {
            NavigationLink("查看任务进度和日志") {
              OpTaskLog(api: receipt.api, id: receipt.id, unifiedFirewall: receipt.unifiedFirewall)
            }
          }
        }
      }
      if ready && !submitted {
        Button("确认\(title)") {
          do {
            _ = try payload()
            ask = true
          } catch { self.error = error.localizedDescription }
        }.disabled(busy)
      }
    }.navigationTitle(title).navigationBarTitleDisplayMode(.inline).task {
      if !ready { await prepare() }
    }
    .confirmationDialog("确认\(title)？", isPresented: $ask, titleVisibility: .visible) {
      Button("提交到服务器", role: .destructive) { Task { await submit() } }
      Button("取消", role: .cancel) {}
    } message: {
      Text(summary.isEmpty ? "操作将作用于当前选中的服务器。" : summary)
    }
  }
  private func fieldKey(_ f: OpField) -> String {
    if case .dockerfile(_, let sourceKey) = f.kind, opText(values, sourceKey) == "path" {
      return "__" + f.id + "ServerFile"
    }
    return f.id
  }
  private func bind(_ f: OpField) -> Binding<String> {
    Binding(
      get: {
        let key = fieldKey(f)
        switch f.kind {
        case .lines, .serverPaths:
          if let a = values[key] as? [String] { return a.joined(separator: "\n") }
        default: break
        }
        return opString(values[key])
      }, set: { values[fieldKey(f)] = $0 })
  }
  @ViewBuilder private func remoteField(_ title: String, value: Binding<String>, api: PanelAPI, folders: Bool) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      TextField(title, text: value).textInputAutocapitalization(.never).autocorrectionDisabled()
      NavigationLink {
        if folders { OpDirectoryBrowser(api: api, value: value) }
        else { SysRemotePathPicker(api: api, foldersOnly: false, multi: false, value: value) }
      } label: {
        Label(folders ? "浏览服务器目录" : "浏览服务器文件", systemImage: "folder")
      }
    }
  }
  @ViewBuilder private func multiRemoteField(_ title: String, value: Binding<String>, api: PanelAPI) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(title).font(.subheadline)
      TextEditor(text: value).font(.system(.body, design: .monospaced)).frame(minHeight: 90)
        .autocorrectionDisabled().textInputAutocapitalization(.never)
      NavigationLink {
        SysRemotePathPicker(api: api, foldersOnly: false, multi: true, value: Binding(
          get: { OpServerPathSelection.pickerValue(value.wrappedValue) },
          set: { value.wrappedValue = OpServerPathSelection.applyingPicker($0, to: value.wrappedValue) }
        ))
      } label: { Label("批量选择服务器文件", systemImage: "checklist") }
      NavigationLink {
        SysRemotePathPicker(api: api, foldersOnly: false, multi: false, value: Binding(
          get: { "" },
          set: { value.wrappedValue = OpServerPathSelection.adding($0, to: value.wrappedValue) }
        ))
      } label: { Label("追加单个服务器文件", systemImage: "doc.badge.plus") }
      Text("也可手动输入完整路径，每行一项。文件名中有逗号时用“追加单个文件”。").font(.caption).foregroundStyle(.secondary)
    }
  }
  @ViewBuilder private func field(_ f: OpField) -> some View {
    switch f.kind {
    case .objects(let parts):
      VStack(alignment: .leading, spacing: 12) {
        Text(f.title).font(.headline)
        let rows = values[f.id] as? [OpMap] ?? []
        ForEach(rows.indices, id: \.self) { idx in
          DisclosureGroup(f.title + " " + String(idx + 1)) {
            ForEach(parts) { p in
              let choices = (p.optionsKey.flatMap { values[$0] as? [String] }) ?? p.choices
              let b = Binding<String>(
                get: {
                  guard let a = values[f.id] as? [OpMap], a.indices.contains(idx) else { return "" }
                  return opText(a[idx], p.id)
                },
                set: { v in
                  guard var a = values[f.id] as? [OpMap], a.indices.contains(idx) else { return }
                  a[idx][p.id] = v
                  values[f.id] = a
                })
              if choices.isEmpty {
                TextField(p.title, text: b).textInputAutocapitalization(.never)
                  .autocorrectionDisabled()
              } else {
                Picker(p.title, selection: b) {
                  ForEach(Array(Set(choices + [b.wrappedValue])).sorted(), id: \.self) {
                    Text($0.isEmpty ? "未指定" : $0).tag($0)
                  }
                }
              }
            }
            Button("删除此项", role: .destructive) {
              var a = rows
              a.remove(at: idx)
              values[f.id] = a
            }
          }
        }
        Button("添加" + f.title, systemImage: "plus") {
          var a = rows
          var row: OpMap = [:]
          for p in parts { row[p.id] = p.choices.first ?? "" }
          a.append(row)
          values[f.id] = a
        }
      }
    case .options(let key):
      Picker(f.title, selection: bind(f)) {
        let choices = Array(Set((values[key] as? [String] ?? []) + [bind(f).wrappedValue])).sorted()
        ForEach(choices, id: \.self) { Text($0).tag($0) }
      }
    case .toggle:
      Toggle(f.title, isOn: Binding(get: { opBool(values, f.id) }, set: { values[f.id] = $0 }))
    case .pick(let choices):
      Picker(f.title, selection: bind(f)) { ForEach(choices, id: \.self) { Text($0).tag($0) } }
    case .secret:
      SecureField(f.title, text: bind(f)).textInputAutocapitalization(.never)
        .autocorrectionDisabled()
    case .integer: TextField(f.title, text: bind(f)).keyboardType(.numberPad)
    case .multiline, .lines:
      VStack(alignment: .leading) {
        Text(f.title).font(.subheadline)
        TextEditor(text: bind(f)).font(.system(.body, design: .monospaced)).frame(minHeight: 90)
          .autocorrectionDisabled().textInputAutocapitalization(.never)
      }
    case .text:
      TextField(f.title, text: bind(f)).autocorrectionDisabled().textInputAutocapitalization(.never)
    case .serverPath(let api, let folders):
      remoteField(f.title, value: bind(f), api: api, folders: folders)
    case .serverPaths(let api):
      multiRemoteField(f.title, value: bind(f), api: api)
    case .dockerfile(let api, let sourceKey):
      if opText(values, sourceKey) == "path" {
        remoteField("Dockerfile 服务器路径", value: bind(f), api: api, folders: false)
      } else {
        VStack(alignment: .leading) {
          Text("Dockerfile 内容").font(.subheadline)
          TextEditor(text: bind(f)).font(.system(.body, design: .monospaced)).frame(minHeight: 160)
            .autocorrectionDisabled().textInputAutocapitalization(.never)
        }
      }
    }
  }
  private func payload() throws -> OpMap {
    var d = values
    for f in fields {
      let s = bind(f).wrappedValue
      if f.required && s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        throw OpError("请填写「\(f.title)」。")
      }
      switch f.kind {
      case .integer:
        guard let n = Int(s.isEmpty ? "0" : s) else { throw OpError("「\(f.title)」必须是整数。") }
        d[f.id] = n
      case .objects(let parts):
        let rows = values[f.id] as? [OpMap] ?? []
        for row in rows {
          for p in parts where p.required {
            try opNeed(!opText(row, p.id).isEmpty, "请填写「" + p.title + "」。")
          }
        }
        d[f.id] = rows
      case .lines:
        d[f.id] = s.components(separatedBy: .newlines).map {
          $0.trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
      case .serverPath:
        d[f.id] = try FilePaths.absolute(s)
      case .serverPaths:
        let paths = try OpServerPathSelection.lines(s).map { try FilePaths.absolute($0) }
        try opNeed(!paths.isEmpty, "请选择至少一个服务器文件。")
        d[f.id] = OpServerPathSelection.unique(paths)
      case .dockerfile(_, let sourceKey):
        if opText(values, sourceKey) == "path" { d[f.id] = try FilePaths.absolute(s) }
        else { d[f.id] = s }
      case .toggle: d[f.id] = opBool(values, f.id)
      case .pick(let choices): d[f.id] = s.isEmpty ? choices.first ?? "" : s
      default: d[f.id] = s
      }
    }
    return d.filter { !$0.key.hasPrefix("__") }
  }
  @MainActor private func prepare() async {
    busy = true
    error = ""
    defer { busy = false }
    do {
      if let load {
        let d = try await load()
        values.merge(d) { _, new in new }
      }
      for f in fields {
        if case .pick(let c) = f.kind, opText(values, f.id).isEmpty { values[f.id] = c.first }
      }
      ready = true
    } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
  }
  @MainActor private func submit() async {
    guard !busy, !submitted else { return }
    busy = true
    error = ""
    defer { busy = false }
    do {
      let r = try await send(try payload())
      receipt = r as? OpJobReceipt
      result = receipt?.id ?? opText(opMap(r), "taskID")
      if !result.isEmpty { result = "任务 ID：" + result }
      submitted = true
    } catch { self.error = error.localizedDescription }
  }
}
private struct OpDirectoryBrowser: View {
  let api: PanelAPI
  @Binding var value: String
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    NativeDirectoryPicker(desk: FileDesk(api: api), initial: value.isEmpty ? "/" : value) { path in
      value = path
      dismiss()
    }
  }
}

struct OpAction: View {
  let title: String, summary: String
  let send: OpLoad
  init(_ title: String, _ summary: String = "", _ send: @escaping OpLoad) {
    self.title = title
    self.summary = summary
    self.send = send
  }
  var body: some View {
    NavigationLink(title) { OpForm(title, summary: summary) { _ in try await send() } }
  }
}
struct OpReader<Content: View>: View {
  let title: String, load: OpLoad
  let display: (Any) -> Content
  @State private var data: Any?
  @State private var error: String?
  init(_ title: String, load: @escaping OpLoad, @ViewBuilder display: @escaping (Any) -> Content) {
    self.title = title
    self.load = load
    self.display = display
  }
  var body: some View {
    List {
      if let error {
        Text(error).foregroundStyle(.red)
        Button("重试") { Task { await refresh() } }
      }
      if let data { display(data) } else if error == nil { ProgressView() }
    }.navigationTitle(title).refreshable { await refresh() }.task { await refresh() }
  }
  @MainActor private func refresh() async {
    do {
      let d = try await load()
      try Task.checkCancellation()
      data = d
      error = nil
    } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
  }
}
private struct OpRecordEntry: Identifiable {
  let id: String
  let index: Int
  let row: OpMap
}
struct OpRecords<Detail: View, Tools: View>: View {
  let batch: (([OpMap]) -> AnyView)?
  let refreshInterval: Int?
  let stableIdentity: ((OpMap) -> String)?
  @Environment(\.scenePhase) private var scenePhase
  @State private var selecting = false
  @State private var selected = Set<Int>()
  @State private var visible = false
  @State private var gate = OpRecordRefreshGate()
  @State private var activeFetch: Task<Any, Error>?
  @State private var pollNotice = ""
  let title: String, load: (Int, String) async throws -> Any, label: (OpMap) -> String,
    subtitle: (OpMap) -> String, detail: (OpMap) -> Detail, tools: () -> Tools
  @State private var page = 1
  @State private var search = ""
  @State private var applied = ""
  @State private var rows: [OpMap] = []
  @State private var total = 0
  @State private var err = ""
  @State private var busy = true
  @State private var notices: [String] = []
  init(
    _ title: String, load: @escaping (Int, String) async throws -> Any,
    label: @escaping (OpMap) -> String, subtitle: @escaping (OpMap) -> String = { _ in "" },
    batch: (([OpMap]) -> AnyView)? = nil, refreshInterval: Int? = nil,
    stableIdentity: ((OpMap) -> String)? = nil,
    @ViewBuilder tools: @escaping () -> Tools,
    @ViewBuilder detail: @escaping (OpMap) -> Detail
  ) {
    self.title = title
    self.load = load
    self.label = label
    self.subtitle = subtitle
    self.batch = batch
    self.refreshInterval = refreshInterval
    self.stableIdentity = stableIdentity
    self.tools = tools
    self.detail = detail
  }
  var body: some View {
    List {
      tools()
      if !notices.isEmpty {
        Section("面板提示") {
          ForEach(notices, id: \.self) { notice in
            Label(notice, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.secondary)
          }
        }
      }
      Section {
        if busy { ProgressView() }
        if !pollNotice.isEmpty {
          Label(pollNotice, systemImage: "exclamationmark.triangle")
            .font(.caption).foregroundStyle(.secondary)
        }
        if !err.isEmpty {
          Text(err).foregroundStyle(.red)
          Button("重试") { Task { await refresh() } }
        }
        if !busy && rows.isEmpty && err.isEmpty { ContentUnavailableView.search(text: applied) }
        ForEach(entries) { item in
          let i = item.index
          let row = item.row
          if selecting {
            Button {
              if !selected.insert(i).inserted { selected.remove(i) }
            } label: {
              HStack {
                Image(systemName: selected.contains(i) ? "checkmark.circle.fill" : "circle")
                rowLabel(row)
              }
            }
          } else {
            NavigationLink {
              detail(row)
            } label: {
              rowLabel(row)
            }
          }
        }
        if selecting, let batch, !selected.isEmpty {
          NavigationLink("管理选中的 " + String(selected.count) + " 项") {
            batch(selected.sorted().compactMap { rows.indices.contains($0) ? rows[$0] : nil })
          }
        }
      } footer: {
        if total > 0 { Text("共 \(total) 项") }
      }
      if page > 1 || page * 30 < total {
        Section {
          HStack {
            Button("上一页") { page -= 1 }.disabled(page == 1)
            Spacer()
            Text("\(page)").monospacedDigit()
            Spacer()
            Button("下一页") { page += 1 }.disabled(page * 30 >= total)
          }.buttonStyle(.borderless)
        }
      }
    }.navigationTitle(title).searchable(text: $search, prompt: "搜索\(title)").onSubmit(of: .search) {
      page = 1
      applied = search
    }.onChange(of: search) { _, s in
      if s.isEmpty {
        page = 1
        applied = ""
      }
    }
    .toolbar {
      if batch != nil && !rows.isEmpty {
        Button(selecting ? "完成" : "选择") {
          selecting.toggle()
          selected = []
        }
      }
    }
    .onAppear { visible = true }
    .onDisappear {
      visible = false
      stopFetch()
    }
    .onChange(of: scenePhase) { _, phase in
      if phase != .active { stopFetch() }
    }
    .task(id: scope) { await watch() }
    .refreshable { await refresh() }
  }
  private var entries: [OpRecordEntry] {
    var seen = Set<String>()
    return rows.enumerated().map { index, row in
      let key = stableIdentity?(row) ?? ""
      let rawID = "row:" + key
      let id = key.isEmpty || !seen.insert(rawID).inserted ? "index:" + String(index) : rawID
      return OpRecordEntry(id: id, index: index, row: row)
    }
  }
  @ViewBuilder private func rowLabel(_ row: OpMap) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(label(row))
      let s = subtitle(row)
      if !s.isEmpty { Text(s).font(.caption).foregroundStyle(.secondary) }
    }
  }
  private var scope: OpRecordScope {
    OpRecordScope(page: page, query: applied, foreground: visible && scenePhase == .active)
  }
  @MainActor private func stopFetch() {
    activeFetch?.cancel()
    activeFetch = nil
    gate.invalidate()
    busy = false
  }
  @MainActor private func watch() async {
    guard scope.foreground, !Task.isCancelled else { return }
    await refresh()
    guard let refreshInterval, refreshInterval > 0 else { return }
    while !Task.isCancelled {
      do { try await Task.sleep(for: .seconds(refreshInterval)) } catch { break }
      guard scope.foreground, !Task.isCancelled else { break }
      if !selecting { await refresh(quiet: true) }
    }
  }
  @MainActor private func refresh(quiet: Bool = false) async {
    let captured = scope
    guard !Task.isCancelled, let token = gate.begin(captured, quiet: quiet) else { return }
    // An explicit user load replaces a quiet poll. Cancelling the Task also
    // cancels URLSession's async request; the token guards late responses.
    activeFetch?.cancel()
    if !quiet {
      selected = []
      selecting = false
      busy = true
      err = ""
      pollNotice = ""
    }
    let request = Task { try await load(captured.page, captured.query) }
    activeFetch = request
    defer {
      if gate.active == token {
        gate.finish(token)
        activeFetch = nil
        busy = false
      }
    }
    do {
      let x = try await withTaskCancellationHandler {
        try await request.value
      } onCancel: { request.cancel() }
      let items = try opItems(x)
      try Task.checkCancellation()
      guard gate.accepts(token, in: scope), !(quiet && selecting) else { return }
      err = ""
      pollNotice = ""
      notices = OpFirewallData.noticeCodes(opMap(x)["notices"]).map { notice in
        [
          "family_unavailable": "部分协议族不可用",
          "default_scope_mismatch": "默认规则范围不匹配",
          "managed_scope_inactive": "托管规则范围未激活",
          "unmanaged_active_scopes": "存在未托管且已激活的规则范围",
          "runtime_permanent_mismatch": "运行规则与永久规则不一致",
          "default_policy": "检测到默认策略，请确认服务器当前策略",
          "managed_scope_missing": "缺少托管规则范围"
        ][notice] ?? notice
      }
      if x is [OpMap] {
        rows = items.filter {
          applied.isEmpty
            || (label($0) + " " + subtitle($0)).localizedCaseInsensitiveContains(applied)
        }
        total = 0
      } else {
        rows = items
        total = opNumber(opMap(x), "total")
      }
    } catch {
      if !Task.isCancelled, gate.accepts(token, in: scope) {
        if quiet {
          pollNotice = "自动刷新暂时失败，保留上次结果：" + error.localizedDescription
        } else {
          rows = []
          total = 0
          err = error.localizedDescription
        }
      }
    }
  }
}
struct OpFacts: View {
  let d: OpMap, keys: [(String, String)]
  init(_ d: OpMap, _ keys: [(String, String)]) {
    self.d = d
    self.keys = keys
  }
  var body: some View {
    ForEach(keys.indices, id: \.self) { i in
      let k = keys[i]
      let s = opValue(d, k.0)
      if !s.isEmpty {
        LabeledContent(k.1) { Text(s).textSelection(.enabled).multilineTextAlignment(.trailing) }
      }
    }
  }
}
func opPost(_ api: PanelAPI, _ path: String, _ data: OpMap) async throws -> Any {
  try await api.request("POST", "/api/v2/" + path, body: data)
}
func opGet(_ api: PanelAPI, _ path: String) async throws -> Any {
  try await api.request("GET", "/api/v2/" + path)
}
func opPage(_ page: Int, _ text: String, _ key: String = "info") -> OpMap {
  ["page": page, "pageSize": 30, key: text]
}
