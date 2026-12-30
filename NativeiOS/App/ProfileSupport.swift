// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

extension ProfileShortcut {
    var title: LocalizedStringKey {
        switch self { case .websites: "网站"; case .databases: "数据库"; case .apps: "应用"; case .tasks: "计划任务" }
    }
    var symbol: String {
        switch self { case .websites: "globe"; case .databases: "cylinder"; case .apps: "square.grid.2x2"; case .tasks: "calendar" }
    }
}

struct ProfileShortcuts: View {
    let snapshot: ProfileSnapshot
    let open: (ProfileShortcut) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicType
    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing:4), count:dynamicType.isAccessibilitySize ? 2 : 4)
        LazyVGrid(columns:columns, alignment:.leading, spacing:4) {
            ForEach(ProfileShortcut.allCases) { item in
                Button { open(item) } label: {
                    VStack(spacing:2) {
                        HStack(spacing:4) {
                            Image(systemName:item.symbol)
                            Text(snapshot.counts[item].map(String.init) ?? "—").monospacedDigit()
                        }
                        Text(item.title).font(.caption2)
                    }
                    .font(.subheadline).frame(maxWidth:.infinity, minHeight:44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .accessibilityLabel(item.title)
                .accessibilityValue(snapshot.counts[item].map(String.init) ?? "—")
                .accessibilityIdentifier("shortcut.\(item.rawValue)")
            }
        }
    }
}

enum ProfileMemoTransport {
    static let path = "/api/v2/core/settings/memo"

    // Only an older server lacking this resource may use a local-only note.
    // An unreachable server or denied credential must never be reported as a successful save.
    static func load(_ api: PanelAPI, fallback: () -> String) async throws -> (text:String, local:Bool) {
        do {
            let data = try await api.request("GET",path)
            guard let text = data as? String else { throw PanelAPIError.invalidResponse }
            return (text,false)
        } catch let error as PanelAPIError where error.status == 404 {
            return (fallback(),true)
        }
    }

    static func save(_ text:String, api:PanelAPI, local:Bool, fallback:(String)->Void) async throws -> Bool {
        if !local {
            do { _ = try await api.request("POST",path,body:["content":text]); return false }
            catch let error as PanelAPIError where error.status == 404 { }
        }
        fallback(text)
        return true
    }
}

@MainActor struct ServerMemo: View {
    let entry: PanelServer
    @ObservedObject var store: ServerStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var original: String?
    @State private var local = false
    @State private var error: String?
    @State private var busy = false
    private var localKey: String { "memo.\(entry.id.uuidString)" }
    private func api() throws -> PanelAPI { PanelAPI(server:entry, key:try store.key(for:entry.id)) }

    var body: some View {
        Form {
            if let error { Section { Text(error).foregroundStyle(.secondary)
                if original == nil { Button("重试") { Task { await load() } } }
            } }
            if original != nil {
                Section {
                    TextEditor(text:$draft).frame(minHeight:180).accessibilityLabel("面板备忘录")
                } footer: { Text(local ? "此面板版本不支持远程备忘录，内容仅保存在本机。" : "保存后会同步到此服务器的 1Panel 备忘录。") }
            } else if error == nil { ProgressView() }
        }
        .navigationTitle("备忘录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement:.cancellationAction) { Button("关闭") { dismiss() } }
            ToolbarItem(placement:.confirmationAction) { Button("保存"){Task{await save()}}.disabled(original == nil || busy || draft == original) }
        }
        .interactiveDismissDisabled(original != nil && draft != original)
        .task { if original == nil { await load() } }
    }
    private func load() async {
        guard !busy else { return }
        busy=true; error=nil; defer { busy=false }
        do {
            let result = try await ProfileMemoTransport.load(api()) { UserDefaults.standard.string(forKey:localKey) ?? "" }
            try Task.checkCancellation()
            local=result.local; original=result.text; draft=result.text
        } catch { if !Task.isCancelled { self.error=error.localizedDescription } }
    }
    private func save() async {
        guard !busy, original != nil else { return }
        busy=true; error=nil; defer { busy=false }
        do {
            local = try await ProfileMemoTransport.save(draft,api:api(),local:local) { UserDefaults.standard.set($0,forKey:localKey) }
            original=draft; dismiss()
        } catch { if !Task.isCancelled { self.error=error.localizedDescription } }
    }
}
