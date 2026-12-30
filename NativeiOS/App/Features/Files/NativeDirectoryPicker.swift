// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct NativeDirectoryPicker:View {
    let desk:FileDesk,initial:String,onSelect:(String)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var path=""
    @State private var page=1
    @State private var total=0
    @State private var rows=[PanelFile]()
    @State private var loading=false
    @State private var error:String?
    @State private var loadedPath:String?
    var body:some View {
        List {
            Section{Text(path).font(.subheadline.monospaced());if path != "/" {Button("上一级",systemImage:"arrow.up"){go(FilePaths.parent(path))}}}
            Section("目录"){
                ForEach(rows.filter(\.directory)){f in Button{go(f.path)}label:{HStack{Label(f.name,systemImage:"folder");Spacer();Image(systemName:"chevron.right").font(.caption).foregroundStyle(.tertiary)}}}
                if rows.count<total {Button("载入更多"){Task{await load(next:true)}}.disabled(loading)}
                if loading {ProgressView()}
            }
        }.navigationTitle("选择目录").navigationBarTitleDisplayMode(.inline).toolbar {
            ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}
            ToolbarItem(placement:.confirmationAction){Button("选中此目录"){onSelect(path)}.disabled(path.isEmpty || loading || error != nil || loadedPath != path)}
        }.task{path=(try? FilePaths.absolute(initial)) ?? "/"}
        .task(id:path){if !path.isEmpty{await load()}}
        .alert("无法读取目录",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("重新加载"){Task{await load()}};Button("取消",role:.cancel){dismiss()}}message:{Text(error ?? "")}
    }
    private func go(_ target:String){path=target}
    private func load(next:Bool=false) async {
        var spec=FileSearchSpec();spec.path=path;let p=next ? page+1:1
        loading=true;defer{if path==spec.path{loading=false}}
        do {let (fresh,n)=try await desk.items(spec,page:p);guard !Task.isCancelled,path==spec.path else{return}
            if !next{rows=[]};var seen=Set(rows.map(\.id));rows += fresh.filter{seen.insert($0.id).inserted};page=p;total=fresh.isEmpty ? rows.count:n;loadedPath=path
        }catch {if !Task.isCancelled,path==spec.path{self.error=error.localizedDescription}}
    }
}
