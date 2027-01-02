// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct SysRemotePathPicker:View{
    let api:PanelAPI;let foldersOnly:Bool,multi:Bool
    @Binding var value:String
    @State private var path="/"
    @State private var page=1
    @State private var total=0
    @State private var revision=0
    @State private var files:[PanelFile]=[]
    @State private var err:String?
    @State private var busy=false
    @State private var hidden=false
    @Environment(\.dismiss) private var dismiss
    private var chosen:[String]{multi ? value.split(separator:",").map(String.init):(value.isEmpty ? []:[value])}
    var body:some View{List{
        Section("当前位置"){Text(path).font(.footnote.monospaced()).textSelection(.enabled)
            if path != "/" {Button{navigate(FilePaths.parent(path))}label:{Label("上级目录",image: MonoIcon.up.asset)}}
            if foldersOnly {Button("选取此目录"){value=path;dismiss()}}
        }
        if let err{SysNotice(message:err){revision+=1}};if busy{ProgressView()}
        ForEach(files){file in
            if file.directory{Button{navigate(file.path)}label:{Label(file.name,image: MonoIcon.folder.asset).foregroundStyle(.primary)}}
            else if !foldersOnly{Button{choose(file.path)}label:{HStack{Label(file.name,image: MonoIcon.file.asset).foregroundStyle(.primary);Spacer();if chosen.contains(file.path){MonoGlyph(.check, size: 16)}}}.disabled(multi && file.path.contains(","))}
        }
        if files.isEmpty && !busy && err==nil{Text("目录为空").foregroundStyle(.secondary)}
        if files.count < total {Button("载入下一页"){page+=1}.disabled(busy)}
    }.navigationTitle(foldersOnly ? "选择服务器目录":"选择服务器文件").toolbar{Menu{
        Toggle("显示隐藏项目",isOn:$hidden)
        if multi{Button("完成（\(chosen.count)）"){dismiss()}}
    }label:{MonoGlyph(.more, size: 21)}.accessibilityLabel("文件选项")}
    .onChange(of:hidden){_,_ in page=1;files=[]}.task(id:"\(path)-\(page)-\(hidden)-\(revision)"){await load()}}
    func choose(_ path:String){if multi{var next=chosen;if next.contains(path){next.removeAll{$0==path}}else{next.append(path)};value=next.joined(separator:",")}else{value=path;dismiss()}}
    func navigate(_ next:String){path=next;page=1;files=[];total=0}
    @MainActor func load()async{let p=page,dir=path;busy=true;err=nil
        do{let (items,count)=try await FileDesk(api:api).items(FileSearchSpec(path:dir,hidden:hidden),page:p);try Task.checkCancellation()
            guard dir==path,p==page else{return};var seen=Set<String>();files=((p==1 ? []:files)+items).filter{seen.insert($0.path).inserted};total=count
        }catch{if !Task.isCancelled{err=error.localizedDescription}}
        if !Task.isCancelled && p==page && dir==path{busy=false}
    }
}
