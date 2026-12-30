// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct SnapshotHome:View {
    let api:PanelAPI;@State private var gen=0
    @State private var mode:SysSnapshotMode?
    var body:some View{SysPage(api:api,title:"系统快照",route:"settings/snapshot/search",filters:["info":"","orderBy":"createdAt","order":"null"],searchKey:"info",generation:gen){r in NavigationLink {SysSnapshotDetail(api:api,row:r,changed:{gen+=1})}label:{SysListLabel(title:sysText(r["name"]),detail:"\(sysText(r["status"])) · \(sysText(r["createdAt"]))",symbol:"clock.arrow.circlepath")}}
    .toolbar{Menu{Button("创建快照"){mode = .create};Button("同步已有快照"){mode = .sync}}label:{Image(systemName:"plus")}.accessibilityLabel("快照选项")}
    .sheet(item:$mode){m in NavigationStack{SysSnapshotForm(api:api,mode:m,changed:{gen+=1}).toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){mode=nil}}}}}}
}
enum SysSnapshotMode:String,Identifiable{case create,sync;var id:String{rawValue}}
private struct SysSnapshotForm:View{
    let api:PanelAPI;let mode:SysSnapshotMode;let changed:()->Void
    @Environment(\.dismiss) var dismiss
    @State var accounts:[SysObject]=[]
    @State var chosen=Set<Int>()
    @State var download=0
    @State var tree:SysObject?
    @State var checks=[String:Set<String>]()
    @State var flags=[String:Bool]()
    @State var secret=""
    @State var desc=""
    @State var timeout="3600"
    @State var err:String?
    @State var gen=0
    @State var ready=false
    @State var pending:SysConfirmation?
    let groups=[("appData","应用"),("panelData","面板"),("backupData","备份")]
    let flagsSpec=[("withDockerConf","Docker 配置"),("withMonitorData","监控历史"),("withLoginLog","登录日志"),("withOperationLog","操作日志"),("withSystemLog","系统日志"),("withTaskLog","任务日志")]
    var body:some View {Form{
        if let err{SysNotice(message:err){gen+=1}};if !ready && err==nil{ProgressView()}
        if ready{
            accountsSection
            if mode == .create{ configurationSections }
            Button(mode == .create ? "开始创建":"同步快照"){
                pending=SysConfirmation(title:mode == .create ? "创建服务器快照？":"从所选账号同步快照？",details:"任务由服务器执行，可在日志中查看结果。",destructive:false){try await submit();changed();dismiss()}
            }.disabled(chosen.isEmpty)
        }
    }.navigationTitle(mode == .create ? "创建快照":"同步快照").sysActions($pending).task(id:gen){await load()}}
    @ViewBuilder private var accountsSection:some View {
        Section("备份位置"){
            if accounts.isEmpty{Text("请先添加备份账号。").foregroundStyle(.secondary)}
            ForEach(accounts.indices,id:\.self){i in let a=accounts[i]; if let id=sysInt(a["id"]){
                Toggle(sysText(a["name"],sysText(a["type"])),isOn:Binding(get:{chosen.contains(id)},set:{on in
                    if on{if mode == .sync{chosen=[id]}else{chosen.insert(id)}}else{chosen.remove(id)}
                    if !chosen.contains(download){download=chosen.sorted().first ?? 0}
                }))
            }}
            if mode == .create && chosen.count>1 {Picker("还原下载来源",selection:$download){ForEach(accounts.indices,id:\.self){i in let a=accounts[i];if let id=sysInt(a["id"]),chosen.contains(id){Text(sysText(a["name"])).tag(id)}}}}
        }
    }
    @ViewBuilder private var configurationSections:some View {
        treeSections
        Section("附加内容"){ForEach(0..<2,id:\.self){i in let f=flagsSpec[i]; Toggle(f.1,isOn:Binding(get:{flags[f.0,default:false]},set:{flags[f.0]=$0}))}}
        Section("日志"){Toggle("包含所有日志",isOn:Binding(get:{flagsSpec.dropFirst(2).allSatisfy{flags[$0.0,default:false]}},set:{new in for f in flagsSpec.dropFirst(2){flags[f.0]=new}}))
            ForEach(2..<flagsSpec.count,id:\.self){i in let f=flagsSpec[i]; Toggle(f.1,isOn:Binding(get:{flags[f.0,default:false]},set:{flags[f.0]=$0}))}
        }
        Section("选项"){TextField("描述（可选）",text:$desc);SecureField("快照密码（可选）",text:$secret);LabeledContent("超时（秒）"){TextField("秒数",text:$timeout).keyboardType(.numberPad).multilineTextAlignment(.trailing)}}
    }
    @ViewBuilder private var treeSections:some View {
        ForEach(groups.indices,id:\.self){i in
            let group=groups[i]
            let nodes=SysTree.flatten(tree?[group.0] as? [SysObject] ?? [])
            if !nodes.isEmpty {
                Section(group.1){
                    ForEach(nodes.indices,id:\.self){j in nodeToggle(nodes[j],groupKey:group.0)}
                }
            }
        }
    }
    private func nodeToggle(_ node:SysTreeLeaf,groupKey:String)->some View {
        let binding=Binding<Bool>(get:{checks[groupKey,default:[]].contains(node.id)},set:{on in
            checks[groupKey]=SysTree.toggle(node.id,on:on,in:tree?[groupKey] as? [SysObject] ?? [],checked:checks[groupKey,default:[]])
        })
        return Toggle(isOn:binding){
            SysListLabel(title:node.label,detail:sysNum(node.size).map{sysBytes($0)} ?? "")
        }.disabled(node.disabled).padding(.leading,CGFloat(min(4,node.depth))*10)
    }
    @MainActor func load()async{do{
        let r=try await sysPath("POST","backups/search",api,["page":1,"pageSize":100,"type":"","name":""]);accounts=try sysRows(r)
        if mode == .create {let d=try sysObj(await sysPath("GET","settings/snapshot/load",api)); tree=d
            for (k,_) in groups {checks[k]=Set(SysTree.flatten(d[k] as? [SysObject] ?? []).filter{$0.selected}.map{$0.id})}
            for (k,_) in flagsSpec{flags[k]=(d[k] as? Bool) ?? (k=="withDockerConf")}
        };err=nil;ready=true
    }catch{if !Task.isCancelled{err=error.localizedDescription}}}
    func submit()async throws{
        guard !chosen.isEmpty,chosen.contains(download) else{throw SysError.invalid("选择有效的备份账号。")}
        if mode == .sync{_=try await sysPath("POST","settings/snapshot/import",api,["backupAccountID":download]);return}
        guard let tree,let secs=Int(timeout),secs>0 else{throw SysError.invalid("需要快照配置及正数超时。")}
        var p:SysObject=["id":0,"taskID":UUID().uuidString,"sourceAccountIDs":chosen.sorted().map(String.init).joined(separator:","),"downloadAccountID":download,"description":desc.trimmingCharacters(in:.whitespacesAndNewlines),"secret":secret,"timeout":secs,"ignoreFiles":tree["ignoreFiles"] as? [String] ?? []]
        for (k,_) in groups{p[k]=SysTree.apply(tree[k] as? [SysObject] ?? [],checks[k,default:[]])};for(k,_)in flagsSpec{p[k]=flags[k,default:false]}
        _=try await sysPath("POST","settings/snapshot",api,p)
    }
}
private struct SysSnapshotDetail:View{
    let api:PanelAPI;let row:SysObject;let changed:()->Void
    @Environment(\.dismiss) var dismiss
    @State var desc=""
    @State var secret=""
    @State var deleteFile=false
    @State var pending:SysConfirmation?
    var body:some View{Form{
        Section("详情"){SysFacts(obj:row,keys:[("name","名称"),("createdAt","创建时间"),("status","状态"),("version","版本"),("sourceAccounts","备份账号"),("downloadAccount","下载来源"),("message","消息"),("recoverStatus","恢复状态"),("recoverMessage","恢复消息"),("rollbackStatus","回滚状态")]);if row["size"] != nil{LabeledContent("大小",value:sysBytes(row["size"]))}}
        if let task=row["taskID"] as? String,!task.isEmpty,task != "0"{NavigationLink("查看任务日志"){SysLogContent(api:api,type:"task",name:"",taskID:task)}}
        if let id=sysInt(row["id"]){
            Section("描述"){TextField("快照描述",text:$desc,axis:.vertical)
                Button("保存描述"){confirm("更新描述","description/update",["id":id,"description":desc],false)}.disabled(desc==sysText(row["description"],""))
            }
            Section("还原"){SecureField("快照密码（如有）",text:$secret);Button("恢复此快照",role:.destructive){confirm("恢复此快照","recover",["id":id,"isNew":true,"reDownload":false,"secret":secret,"taskID":UUID().uuidString],true)}}
            Section{Toggle("同时删除快照文件",isOn:$deleteFile);Button("删除快照",role:.destructive){confirm("删除快照","del",["ids":[id],"deleteWithFile":deleteFile],true)}}
        }
    }.navigationTitle("快照详情").onAppear{desc=sysText(row["description"],"")}.sysActions($pending)}
    func confirm(_ t:String,_ action:String,_ p:SysObject,_ destructive:Bool){pending=SysConfirmation(title:t+"？",details:action=="recover" ? "服务器当前数据将被此快照覆盖，请先备份。":sysText(row["name"]),destructive:destructive){
        _=try await sysPath("POST","settings/snapshot/"+action,api,p);changed();dismiss()
    }}
}
