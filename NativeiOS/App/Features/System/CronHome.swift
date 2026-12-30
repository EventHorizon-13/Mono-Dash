// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct CronHome:View {
    let api:PanelAPI; @State private var gen=0
    @State private var adding=false
    var body:some View{SysPage(api:api,title:"计划任务",route:"cronjobs/search",filters:["info":"","orderBy":"createdAt","order":"descending"],searchKey:"info",generation:gen){r in NavigationLink{
        SysCronDetail(api:api,id:sysInt(r["id"]) ?? 0,changed:{gen+=1})
    }label:{SysListLabel(title:sysText(r["name"]),detail:[sysText(r["type"]),sysText(r["spec"]),sysText(r["status"])].joined(separator:" · "),symbol:"calendar.badge.clock")}}
    .toolbar{Button{adding=true}label:{Image(systemName:"plus")}.accessibilityLabel("新建计划任务")}
    .sheet(isPresented:$adding){NavigationStack{SysCronForm(api:api,original:[:],changed:{gen+=1}).toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){adding=false}}}}}}
}
private struct SysCronDetail:View{
    let api:PanelAPI,id:Int;let changed:()->Void
    @Environment(\.dismiss) var dismiss
    @State var r:SysObject?
    @State var err:String?
    @State var gen=0
    @State var pending:SysConfirmation?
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
    @State var end=Date()
    @State var days=30
    @State var gen=0
    @State var pending:SysConfirmation?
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
    @State var result:String?
    @State var err:String?
    @State var gen=0
    var body:some View{List{if let err{SysNotice(message:err){gen+=1}};if let result{Text(result.isEmpty ? "没有日志内容":result).font(.footnote.monospaced()).textSelection(.enabled)}else if err==nil{ProgressView()}}.navigationTitle("执行日志").task(id:gen){do{guard let s=try await sysPath("POST","cronjobs/records/log",api,["id":id]) as? String else{throw SysError.shape};result=s;err=nil}catch{if !Task.isCancelled{err=error.localizedDescription}}}}
}
private struct SysCronForm:View {
    let api:PanelAPI;let original:SysObject;let changed:()->Void
    @Environment(\.dismiss) var dismiss
    @State var d:[String:String]=[:]
    @State var type="shell"
    @State var accounts:[SysObject]=[]
    @State var scripts:[SysObject]=[]
    @State var accountError:String?
    @State var scriptError:String?
    @State var fetchCounter=0
    @State var selected=Set<Int>()
    @State var download=0
    @State var seeded=false
    @State var pending:SysConfirmation?
    @State var dir=true
    @State var ignore=false
    @State var withImages=false
    @State var websiteLogs=false
    @State var inContainer=false
    @State var schedule="每天"
    @State var customExecutor=false
    let periods=SysSchedule.modes
    func b(_ k:String)->Binding<String>{Binding(get:{d[k,default:""]},set:{d[k]=$0})}
    func input(_ key:String,_ label:String,_ options:[String]=[],secret:Bool=false,multiline:Bool=false)->some View{SysInput(f:.init(key,label,options,secret:secret,multiline:multiline),value:b(key))}
    var body:some View{Form{
        Section("任务"){input("name","名称");Picker("类型",selection:$type){ForEach(SysJob.types,id:\.self){Text(SysJob.titles[$0] ?? $0).tag($0)}}.disabled(original["id"] != nil)}
        scheduleSection
        Section("任务参数"){typeFields}
        backupSection
        Section("执行选项"){if !SysJob.backup.contains(type){input("retainCopies","保留份数")};input("retryTimes","重试次数");input("timeout","超时（秒）");if ["app","website","database"].contains(type){Toggle("忽略错误",isOn:$ignore)}}
        Button(original["id"] == nil ? "创建计划":"保存修改"){
            pending=SysConfirmation(title:original["id"] == nil ? "创建此计划任务？":"更新此计划任务？",details:"服务器会按所选周期执行 \(SysJob.titles[type] ?? type)。",destructive:false){let p=try payload();_=try await sysPath("POST",original["id"] == nil ? "cronjobs":"cronjobs/update",api,p);changed();dismiss()}
        }.disabled(d["name",default:""].trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
    }.navigationTitle(original["id"] == nil ? "新建计划":"编辑计划").onAppear{if !seeded{seed();seeded=true}}.sysActions($pending).task(id:"\(type)-\(fetchCounter)") {await options()} }
    @ViewBuilder private var scheduleSection:some View{
        Section("执行时间"){
            Picker("周期",selection:$schedule){ForEach(periods,id:\.self){Text($0).tag($0)}}
            if schedule=="自定义"{input("spec","Cron 表达式")}else{
                if schedule=="每周"{Picker("星期",selection:b("weekday")){ForEach([1,2,3,4,5,6,0],id:\.self){v in Text(["日","一","二","三","四","五","六"][v]).tag(String(v))}}}
                if ["每月","每隔 N 天"].contains(schedule){Picker(schedule=="每月" ? "日期":"间隔天数",selection:b("day")){ForEach(1...31,id:\.self){Text(String($0)).tag(String($0))}}}
                if ["每天","每周","每月","每隔 N 天"].contains(schedule){Picker("小时",selection:b("hour")){ForEach(0..<24,id:\.self){Text(String($0)).tag(String($0))}}}
                if ["每隔 N 分钟","每隔 N 小时"].contains(schedule){let max=schedule=="每隔 N 分钟" ? 60:24
                    Picker(schedule=="每隔 N 分钟" ? "间隔分钟":"间隔小时",selection:b("interval")){ForEach(1...max,id:\.self){Text(String($0)).tag(String($0))}}
                }
                if schedule != "每隔 N 分钟"{Picker("分钟",selection:b("minute")){ForEach(0..<60,id:\.self){Text(String($0)).tag(String($0))}}}
            }
        }
    }
    @ViewBuilder private var backupSection:some View{
        if SysJob.backup.contains(type){Section("备份账号"){
            if let accountError{SysNotice(message:accountError){fetchCounter+=1}}
            if accounts.isEmpty && accountError==nil{Text("没有可选账号").foregroundStyle(.secondary)}
            ForEach(accounts.indices,id:\.self){i in let a=accounts[i];if let id=sysInt(a["id"]){Toggle(sysText(a["name"],sysText(a["type"])),isOn:Binding(get:{selected.contains(id)},set:{on in if on{selected.insert(id)}else{selected.remove(id)};if !selected.contains(download){download=selected.sorted().first ?? 0}}))}}
            if selected.count>1{Picker("下载来源",selection:$download){ForEach(accounts.indices,id:\.self){i in let a=accounts[i];if let id=sysInt(a["id"]),selected.contains(id){Text(sysText(a["name"])).tag(id)}}}}
            if type != "database" {input("secret","备份密码（可选）",secret:true)}
            input("retainCopies","保留份数")
        }}
    }
    @ViewBuilder var typeFields:some View{
        switch type{
        case "shell":
            Toggle("在容器内运行",isOn:$inContainer)
            if inContainer{targets("containerName","运行容器","container",multiple:false)}
            Toggle(inContainer ? "自定义容器命令":"自定义执行器",isOn:$customExecutor).onChange(of:customExecutor){_,v in if !v{d[inContainer ? "command":"executor"]=inContainer ? "sh":"bash"}}
            if inContainer{input("command","容器命令",customExecutor ? []:["sh","ash","bash"])}else{input("executor","执行器",customExecutor ? []:["bash","sh","python","python2","python3"])}
            targets("user","执行用户","user",multiple:false);input("scriptMode","脚本来源",["input","library","select"])
            if d["scriptMode"]=="library" {if let scriptError{SysNotice(message:scriptError){fetchCounter+=1}}
                Picker("脚本库",selection:b("scriptID")){Text("请选择脚本").tag("");ForEach(scripts.indices,id:\.self){i in let s=scripts[i];Text(sysText(s["name"])).tag(sysText(s["id"],""))}}
            }else if d["scriptMode"]=="select"{input("script","服务器脚本路径");NavigationLink("浏览服务器脚本"){SysRemotePathPicker(api:api,foldersOnly:false,multi:false,value:b("script"))}}else{input("script","脚本",multiline:true)}
        case "app":targets("appID","选择应用","app");input("exclusionRules","排除规则")
        case "website","cutWebsiteLog":targets("website","选择网站","website",all:type=="cutWebsiteLog");if type=="website"{input("exclusionRules","排除规则")}
        case "database":
            SysInput(f:.init("dbType","数据库类型",["mysql","mysql-cluster","mariadb","postgresql","postgresql-cluster","mongodb"]),value:b("dbType")).onChange(of:d["dbType"]){old,new in if old != nil,old != new{d["dbName"]="";d["args"]=""}}
            targets("dbName","选择数据库","database")
            if ["mysql","mysql-cluster"].contains(d["dbType",default:""]){
                ForEach(["--single-transaction","--quick","--skip-lock-tables"],id:\.self){arg in Toggle(arg,isOn:Binding(get:{d["args",default:""].split(separator:",").contains(Substring(arg))},set:{on in var args=d["args",default:""].split(separator:",").map(String.init);if on{if !args.contains(arg){args.append(arg)}}else{args.removeAll{$0==arg}};d["args"]=args.joined(separator:",")}))}
            }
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
    func seed(){type=sysText(original["type"],"shell")
        for k in SysJob.fields+["spec","name"] {d[k]=sysText(original[k],"")}
        let defaults=["spec":"0 2 * * *","hour":"2","minute":"0","weekday":"1","day":"1","interval":"1","retainCopies":"7","retryTimes":"3","timeout":"3600","scriptMode":"input","executor":"bash","command":"sh","dbType":"mysql"]
        for(k,v)in defaults where d[k,default:""].isEmpty{d[k]=v}
        let timing=SysSchedule.read(d["spec",default:""],custom:original["specCustom"] as? Bool ?? false);schedule=timing.0;d.merge(timing.1){_,new in new}
        selected=Set(SysJob.parseIDs(d["sourceAccountIDs",default:""]));download=sysInt(original["downloadAccountID"]) ?? selected.sorted().first ?? 0
        dir=original["isDir"] as? Bool ?? true;ignore=original["ignoreErr"] as? Bool ?? false;inContainer = !d["containerName",default:""].isEmpty
        if d["script",default:""].isEmpty,let script=original["command"] as? String{d["script"]=script}
        customExecutor=inContainer ? !["sh","ash","bash"].contains(d["command",default:""]) : !["bash","sh","python","python2","python3"].contains(d["executor",default:""])
        let snap=original["snapshotRule"] as? SysObject ?? [:];withImages=snap["withImage"] as? Bool ?? false;d["ignoreAppIDs"]=(snap["ignoreAppIDs"] as? [Int] ?? []).map(String.init).joined(separator:",")
        websiteLogs=(original["scopes"] as? [String] ?? []).contains("website")
    }
    func payload()throws->SysObject{
        let spec=try SysSchedule.expression(schedule,d)
        var p=original.filter{SysJob.fields.contains($0.key)};p["name"]=d["name",default:""].trimmingCharacters(in:.whitespacesAndNewlines);p["type"]=type;p["spec"]=spec;p["specCustom"]=schedule=="自定义";p["id"]=original["id"]
        for k in ["retainCopies","retryTimes","timeout"] {guard let n=Int(d[k,default:""]),n>=0 else{throw SysError.invalid("执行选项必须为非负整数。")};p[k]=n}
        if SysJob.backup.contains(type){p["sourceAccountIDs"]=selected.sorted().map(String.init).joined(separator:",");p["downloadAccountID"]=selected.contains(download) && download>0 ? download:nil;if type != "database"{p["secret"]=d["secret"]}}
        let stringKeys:[String:[String]]=["shell":["user","scriptMode"],"app":["appID","exclusionRules"],"website":["website","exclusionRules"],"cutWebsiteLog":["website"],"database":["dbName","dbType","args"],"directory":["sourceDir","exclusionRules"],"snapshot":["exclusionRules"],"curl":["url"]]
        for k in stringKeys[type,default:[]]{p[k]=d[k,default:""]}
        if type=="shell"{if inContainer{p["command"]=d["command"];p["containerName"]=d["containerName"];p.removeValue(forKey:"executor")}else{p["executor"]=d["executor"];p.removeValue(forKey:"command");p.removeValue(forKey:"containerName")}
            if d["scriptMode"]=="library"{guard let id=Int(d["scriptID",default:""]),id>0 else{throw SysError.invalid("请选择脚本。")};p["scriptID"]=id;p["script"]=d["script",default:""].trimmingCharacters(in:.whitespacesAndNewlines)}else{guard !d["script",default:""].isEmpty else{throw SysError.invalid("脚本不能为空。")};p["script"]=d["script"];p.removeValue(forKey:"scriptID")}}
        if type=="directory"{p["isDir"]=dir};if type=="cleanLog"{p["scopes"]=websiteLogs ? ["website"]:[]};if ["website","database","app"].contains(type){p["ignoreErr"]=ignore}
        if type=="snapshot"{p["snapshotRule"]=["withImage":withImages,"ignoreAppIDs":SysJob.parseIDs(d["ignoreAppIDs",default:""])] as SysObject}
        return p
    }
}
