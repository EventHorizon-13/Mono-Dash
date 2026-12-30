// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct CronHome:View {
    let api:PanelAPI; @State private var gen=0,adding=false
    var body:some View{SysPage(api:api,title:"计划任务",route:"cronjobs/search",filters:["info":"","orderBy":"createdAt","order":"descending"],searchKey:"info",generation:gen){r in NavigationLink{
        SysCronDetail(api:api,id:sysInt(r["id"]) ?? 0,changed:{gen+=1})
    }label:{SysListLabel(title:sysText(r["name"]),detail:[sysText(r["type"]),sysText(r["spec"]),sysText(r["status"])].joined(separator:" · "),symbol:"calendar.badge.clock")}}
    .toolbar{Button{adding=true}label:{Image(systemName:"plus")}.accessibilityLabel("新建计划任务")}
    .sheet(isPresented:$adding){NavigationStack{SysCronForm(api:api,original:[:],changed:{gen+=1}).toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){adding=false}}}}}}
}
private struct SysCronDetail:View{
    let api:PanelAPI,id:Int;let changed:()->Void
    @Environment(\.dismiss) var dismiss
    @State var r:SysObject?,err:String?,gen=0,pending:SysConfirmation?
    var body:some View{List{
        if let err{SysNotice(message:err){gen+=1}}
        if let r{
            Section("概览"){SysFacts(obj:r,keys:[("name","名称"),("type","类型"),("status","状态"),("spec","计划"),("lastRecordTime","上次执行"),("lastRecordStatus","上次结果"),("retainCopies","保留数"),("retryTimes","重试次数"),("timeout","超时（秒）")])}
            NavigationLink("执行记录"){SysCronRecords(api:api,id:id)}
            NavigationLink("编辑任务"){SysCronForm(api:api,original:r,changed:{gen+=1;changed()})}
            Section("运行控制"){
                let on=["enable","enabled","running"].contains(sysText(r["status"]).lowercased())
                Button(on ? "暂停计划":"启用计划"){action(on ? "暂停计划":"启用计划","status",["id":id,"status":on ? "disable":"enable"])}
                Button("立即执行一次"){action("在服务器执行此任务一次","handle",["id":id])}
                if ["running","executing","waiting"].contains(sysText(r["lastRecordStatus"]).lowercased()){Button("停止正在执行的任务",role:.destructive){action("停止正在执行的任务","stop",["id":id])}}
                Button("删除计划任务",role:.destructive){action("删除计划任务","del",["ids":[id],"cleanData":false])}
            }
        }else if err==nil{ProgressView()}
    }.navigationTitle("任务详情").sysActions($pending).task(id:gen){do{guard id>0 else{throw SysError.shape};r=try sysObj(await sysPath("POST","cronjobs/load/info",api,["id":id]));err=nil}catch{if !Task.isCancelled{err=error.localizedDescription}}}}
    func action(_ title:String,_ path:String,_ payload:SysObject){pending=SysConfirmation(title:title+"？",details:sysText(r?["name"])){
        _=try await sysPath("POST","cronjobs/"+path,api,payload);changed();if path=="del"{dismiss()}else{gen+=1}
    }}
}
private struct SysCronRecords:View{
    let api:PanelAPI,id:Int
    @State var end=Date(),days=30,gen=0,pending:SysConfirmation?
    var filters:SysObject{let fmt=ISO8601DateFormatter();return ["cronjobID":id,"startTime":fmt.string(from:end.addingTimeInterval(-Double(days)*86400)),"endTime":fmt.string(from:end),"status":""]}
    var body:some View{SysPage(api:api,title:"执行记录",route:"cronjobs/search/records",filters:filters,generation:gen){r in NavigationLink{
        List{SysFacts(obj:r,keys:[("status","状态"),("startTime","时间"),("message","消息"),("records","记录"),("interval","耗时"),("file","文件"),("targetPath","目标")])
            if let task=r["taskID"] as? String,!task.isEmpty {NavigationLink("任务输出"){SysLogContent(api:api,type:"task",name:"",taskID:task)}}
            if let rec=sysInt(r["id"]){NavigationLink("执行日志"){SysRecordText(api:api,id:rec)}}
        }.navigationTitle("执行详情")
    }label:{SysListLabel(title:sysText(r["startTime"]),detail:sysText(r["status"]))}}
    .id(days).toolbar{Menu{Picker("范围",selection:$days){ForEach([7,30,90,365],id:\.self){ Text("近 \($0) 天").tag($0)}};Button("刷新"){end=Date();gen+=1}
        Button("清除记录",role:.destructive){pending=SysConfirmation(title:"清除此任务的所有执行记录？",details:"不会删除本地或远程备份文件。"){
            _=try await sysPath("POST","cronjobs/records/clean",api,["cronjobID":id,"cleanData":false,"cleanRemoteData":false]);gen+=1
        }}
    }label:{Image(systemName:"ellipsis.circle")}.accessibilityLabel("记录选项")}.sysActions($pending)}
}
private struct SysRecordText:View{
    let api:PanelAPI,id:Int
    @State var result:String?,err:String?,gen=0
    var body:some View{List{if let err{SysNotice(message:err){gen+=1}};if let result{Text(result.isEmpty ? "没有日志内容":result).font(.footnote.monospaced()).textSelection(.enabled)}else if err==nil{ProgressView()}}.navigationTitle("执行日志").task(id:gen){do{guard let s=try await sysPath("POST","cronjobs/records/log",api,["id":id]) as? String else{throw SysError.shape};result=s;err=nil}catch{if !Task.isCancelled{err=error.localizedDescription}}}}
}
private struct SysCronForm:View {
    let api:PanelAPI;let original:SysObject;let changed:()->Void
    @Environment(\.dismiss) var dismiss
    @State var d:[String:String]=[:],type="ntp",accounts:[SysObject]=[],scripts:[SysObject]=[],accountError:String?,scriptError:String?,fetchCounter=0
    @State var selected=Set<Int>(),download=0,seeded=false,pending:SysConfirmation?,dir=true,ignore=false,withImages=false,websiteLogs=false,inContainer=false,schedule="自定义"
    let periods=["自定义","每天","每小时","每隔 N 分钟"]
    func b(_ k:String)->Binding<String>{Binding(get:{d[k,default:""]},set:{d[k]=$0})}
    func input(_ key:String,_ label:String,_ options:[String]=[],secret:Bool=false,multiline:Bool=false)->some View{SysInput(f:.init(key,label,options,secret:secret,multiline:multiline),value:b(key))}
    var body:some View{Form{
        Section("任务"){input("name","名称");Picker("类型",selection:$type){ForEach(SysJob.types,id:\.self){Text(SysJob.titles[$0] ?? $0).tag($0)}}.disabled(original["id"] != nil)}
        Section("执行时间"){Picker("周期",selection:$schedule){ForEach(periods,id:\.self){Text($0).tag($0)}}; if schedule=="自定义"{input("spec","Cron 表达式")}else {if schedule=="每天"{input("hour","小时")};input("minute",schedule=="每隔 N 分钟" ? "间隔分钟":"分钟")}}
        Section("任务参数"){typeFields}
        if SysJob.backup.contains(type){Section("备份账号"){
            if let accountError{SysNotice(message:accountError){fetchCounter+=1}}
            if accounts.isEmpty && accountError==nil{Text("没有可选账号").foregroundStyle(.secondary)}
            ForEach(accounts.indices,id:\.self){i in let a=accounts[i];if let id=sysInt(a["id"]){Toggle(sysText(a["name"],sysText(a["type"])),isOn:Binding(get:{selected.contains(id)},set:{on in if on{selected.insert(id)}else{selected.remove(id)};if !selected.contains(download){download=selected.sorted().first ?? 0}}))}}
            if selected.count>1{Picker("下载来源",selection:$download){ForEach(accounts.indices,id:\.self){i in let a=accounts[i];if let id=sysInt(a["id"]),selected.contains(id){Text(sysText(a["name"])).tag(id)}}}}
            if type != "database" {input("secret","备份密码（可选）",secret:true)}
            input("retainCopies","保留份数")
        }}
        Section("执行选项"){input("retryTimes","重试次数");input("timeout","超时（秒）");if ["app","website","database"].contains(type){Toggle("忽略错误",isOn:$ignore)}}
        Button(original["id"] == nil ? "创建计划":"保存修改"){
            pending=SysConfirmation(title:original["id"] == nil ? "创建此计划任务？":"更新此计划任务？",details:"服务器会按所选周期执行 \(SysJob.titles[type] ?? type)。",destructive:false){let p=try payload();_=try await sysPath("POST",original["id"] == nil ? "cronjobs":"cronjobs/update",api,p);changed();dismiss()}
        }.disabled(d["name",default:""].trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
    }.navigationTitle(original["id"] == nil ? "新建计划":"编辑计划").onAppear{if !seeded{seed();seeded=true}}.sysActions($pending).task(id:"\(type)-\(fetchCounter)") {await options()} }
    @ViewBuilder var typeFields:some View{
        switch type{
        case "shell":
            Toggle("在容器内运行",isOn:$inContainer)
            if inContainer{targets("containerName","运行容器","container",multiple:false);input("command","执行器",["sh","ash","bash"])}else{input("executor","执行器",["bash","sh","python","python2","python3"])}
            targets("user","执行用户","user",multiple:false);input("scriptMode","脚本来源",["input","library","select"])
            if d["scriptMode"]=="library" {if let scriptError{SysNotice(message:scriptError){fetchCounter+=1}}
                Picker("脚本库",selection:b("scriptID")){Text("请选择脚本").tag("");ForEach(scripts.indices,id:\.self){i in let s=scripts[i];Text(sysText(s["name"])).tag(sysText(s["id"],""))}}
            }else if d["scriptMode"]=="select"{input("script","服务器脚本路径");NavigationLink("浏览服务器脚本"){SysRemotePathPicker(api:api,foldersOnly:false,multi:false,value:b("script"))}}else{input("script","脚本",multiline:true)}
        case "app":targets("appID","选择应用","app");input("exclusionRules","排除规则")
        case "website","cutWebsiteLog":targets("website","选择网站","website",all:type=="cutWebsiteLog");if type=="website"{input("exclusionRules","排除规则")}
        case "database":input("dbType","数据库类型",["mysql","mysql-cluster","mariadb","postgresql","postgresql-cluster","mongodb"]);targets("dbName","选择数据库","database");input("args","备份选项")
        case "directory":Toggle("按目录备份",isOn:$dir);input("sourceDir",dir ? "服务器目录":"服务器文件（逗号分隔）");NavigationLink("浏览服务器文件"){SysRemotePathPicker(api:api,foldersOnly:dir,multi:!dir,value:b("sourceDir"))};if dir{input("exclusionRules","排除规则")}
        case "curl":input("url","URL（逗号分隔）")
        case "snapshot":Toggle("包含容器镜像",isOn:$withImages);targets("ignoreAppIDs","选择要排除的应用","app");input("exclusionRules","排除规则")
        case "cleanLog":Toggle("清理网站日志",isOn:$websiteLogs)
        default:Text("此任务不需要额外参数。").foregroundStyle(.secondary)
        }
    }
    @MainActor func options()async{
        if SysJob.backup.contains(type){do{guard let a=try await sysPath("GET","backups/options",api) as? [SysObject] else{throw SysError.shape}; accounts=a.filter{sysText($0["type"]).uppercased() != "LOCAL" || selected.contains(sysInt($0["id"]) ?? -1)};accountError=nil}catch{if !Task.isCancelled{accountError=error.localizedDescription}}}
        if type=="shell"{do{guard let a=try await sysPath("GET","cronjobs/script/options",api) as? [SysObject] else{throw SysError.shape};scripts=a;scriptError=nil}catch{if !Task.isCancelled{scriptError=error.localizedDescription}}}
    }
    func targets(_ key:String,_ title:String,_ kind:String,multiple:Bool=true,all:Bool=false)->some View{
        NavigationLink {SysTargetList(api:api,title:title,kind:kind,dbType:d["dbType",default:"mysql"],multiple:multiple,allowAll:all,ids:b(key))}
        label:{ LabeledContent(title,value:d[key,default:""].isEmpty ? "选择":d[key,default:""]) }
    }
    func seed(){type=sysText(original["type"],"ntp")
        for k in SysJob.fields+["spec","name"] {d[k]=sysText(original[k],"")}
        let defaults=["spec":"0 2 * * *","hour":"2","minute":"0","retainCopies":"7","retryTimes":"3","timeout":"3600","scriptMode":"input","executor":"bash","command":"sh","dbType":"mysql"]
        for(k,v)in defaults where d[k,default:""].isEmpty{d[k]=v}
        selected=Set(SysJob.parseIDs(d["sourceAccountIDs",default:""]));download=sysInt(original["downloadAccountID"]) ?? selected.sorted().first ?? 0
        dir=original["isDir"] as? Bool ?? true;ignore=original["ignoreErr"] as? Bool ?? false;inContainer = !d["containerName",default:""].isEmpty
        let snap=original["snapshotRule"] as? SysObject ?? [:];withImages=snap["withImage"] as? Bool ?? false;d["ignoreAppIDs"]=(snap["ignoreAppIDs"] as? [Int] ?? []).map(String.init).joined(separator:",")
        websiteLogs=(original["scopes"] as? [String] ?? []).contains("website")
    }
    func payload()throws->SysObject{
        let spec:String
        if schedule=="自定义"{spec=d["spec",default:""].trimmingCharacters(in:.whitespacesAndNewlines);guard !spec.isEmpty else{throw SysError.invalid("计划表达式不能为空。")}}
        else{guard let m=Int(d["minute",default:""]),m>=0 else{throw SysError.invalid("分钟无效。")}
            if schedule=="每隔 N 分钟"{guard m>0 else{throw SysError.invalid("间隔须大于零。")};spec="@every \(m)m"}
            else{guard m<60 else{throw SysError.invalid("分钟应为 0–59。")};if schedule=="每天"{guard let h=Int(d["hour",default:""]),(0..<24).contains(h) else{throw SysError.invalid("小时应为 0–23。")};spec="\(m) \(h) * * *"}else{spec="\(m) * * * *"}}
        }
        var p=original.filter{SysJob.fields.contains($0.key)};p["name"]=d["name",default:""].trimmingCharacters(in:.whitespacesAndNewlines);p["type"]=type;p["spec"]=spec;p["specCustom"]=schedule=="自定义";p["id"]=original["id"]
        for k in ["retryTimes","timeout"] + (SysJob.backup.contains(type) ? ["retainCopies"]:[]) {guard let n=Int(d[k,default:""]),n>=0 else{throw SysError.invalid("执行选项必须为非负整数。")};p[k]=n}
        if SysJob.backup.contains(type){guard !selected.isEmpty,selected.contains(download) else{throw SysError.invalid("至少选择一个备份账号。")};p["sourceAccountIDs"]=selected.sorted().map(String.init).joined(separator:",");p["downloadAccountID"]=download;if type != "database"{p["secret"]=d["secret"]}}
        let stringKeys:[String:[String]]=["shell":["user","scriptMode"],"app":["appID","exclusionRules"],"website":["website","exclusionRules"],"cutWebsiteLog":["website"],"database":["dbName","dbType","args"],"directory":["sourceDir","exclusionRules"],"snapshot":["exclusionRules"],"curl":["url"]]
        for k in stringKeys[type,default:[]]{p[k]=d[k,default:""]}
        if type=="shell"{if inContainer{p["command"]=d["command"];p["containerName"]=d["containerName"];p.removeValue(forKey:"executor")}else{p["executor"]=d["executor"];p.removeValue(forKey:"command");p.removeValue(forKey:"containerName")}
            if d["scriptMode"]=="library"{guard let id=Int(d["scriptID",default:""]),id>0 else{throw SysError.invalid("请选择脚本。")};p["scriptID"]=id;p.removeValue(forKey:"script")}else{guard !d["script",default:""].isEmpty else{throw SysError.invalid("脚本不能为空。")};p["script"]=d["script"];p.removeValue(forKey:"scriptID")}}
        if type=="directory"{p["isDir"]=dir};if type=="cleanLog"{p["scopes"]=websiteLogs ? ["website"]:[]};if ["website","database","app"].contains(type){p["ignoreErr"]=ignore}
        if type=="snapshot"{p["snapshotRule"]=["withImage":withImages,"ignoreAppIDs":SysJob.parseIDs(d["ignoreAppIDs",default:""])] as SysObject}
        return p
    }
}

