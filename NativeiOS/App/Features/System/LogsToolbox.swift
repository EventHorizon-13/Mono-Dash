// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct ToolboxHome:View {
    let api:PanelAPI
    var body:some View { List {
        Section("主机") { entry("设备信息","cpu","POST","toolbox/device/base",[("hostname","主机名"),("user","用户"),("timeZone","时区"),("localTime","本地时间"),("dns","DNS")])
            NavigationLink { SysUsers(api:api) } label:{ Label("系统用户",systemImage:"person.2") }
            NavigationLink { SysScan(api:api) } label:{Label("缓存扫描",systemImage:"magnifyingglass")}}
        Section("服务") { entry("Fail2ban","shield","GET","toolbox/fail2ban/base",serviceFields+[("port","端口")]); entry("FTP","square.and.arrow.up","GET","toolbox/ftp/base",serviceFields); entry("ClamAV","checkmark.shield","POST","toolbox/clam/base",serviceFields+[("freshIsExist","病毒库服务已安装"),("freshIsActive","病毒库服务运行中"),("freshVersion","病毒库版本")]) }
    }.navigationTitle("工具箱") }
    private var serviceFields:[(String,String)] { [("isExist","已安装"),("isActive","运行中"),("isEnable","已启用"),("version","版本")] }
    private func entry(_ title:String,_ icon:String,_ method:String,_ route:String,_ fields:[(String,String)]) -> some View {
        NavigationLink { SysInfoHome(api:api,title:title,method:method,route:route,fields:fields) } label:{ Label(title,systemImage:icon) }
    }
}
struct SysInfoHome:View {
    let api:PanelAPI;let title:String,method:String,route:String;let fields:[(String,String)]
    @State private var obj:SysObject?
    @State private var err:String?
    @State private var gen=0
    var body:some View {List { if let err{SysNotice(message:err){gen+=1}}; if let obj{SysFacts(obj:obj,keys:fields)}else if err==nil{ProgressView()} }.navigationTitle(title).refreshable{await load()}.task(id:gen){await load()} }
    @MainActor func load()async{do{ obj=try sysObj(await sysPath(method,route,api,method=="POST" ? [:] : nil));err=nil }catch{if !Task.isCancelled{err=error.localizedDescription}}}
}
private struct SysUsers:View {
    let api:PanelAPI
    @State var values:[String]?
    @State var error:String?
    @State var gen=0
    var body:some View {List { if let error{SysNotice(message:error){gen+=1}}; if let values { ForEach(values,id:\.self){Text($0)} }else if error==nil{ProgressView()} }.navigationTitle("系统用户").task(id:gen){do{ guard let v=try await sysPath("GET","toolbox/device/users",api) as? [String] else{throw SysError.shape};values=v;error=nil }catch{if !Task.isCancelled{self.error=error.localizedDescription}}} }
}
private struct SysScan:View {
    let api:PanelAPI
    @State var data:SysObject?
    @State var err:String?
    @State var gen=0
    let names=["systemClean":"系统缓存","backupClean":"备份","uploadClean":"上传","downloadClean":"下载","systemLogClean":"系统日志","containerClean":"容器"]
    var body:some View {List { if let err {SysNotice(message:err){gen+=1}}
        if let data {
            let keys=data.keys.sorted().filter{ !(data[$0] as? [SysObject] ?? []).isEmpty }
            if keys.isEmpty { ContentUnavailableView("没有可清理项",systemImage:"checkmark.circle") }
            ForEach(keys,id:\.self){key in Section(names[key] ?? key){ let arr=data[key] as? [SysObject] ?? []; ForEach(arr.indices,id:\.self){i in LabeledContent(sysText(arr[i]["label"] ?? arr[i]["name"]),value:sysBytes(arr[i]["size"])) }} }
        } else if err==nil{ProgressView("正在扫描…")}
    }.navigationTitle("缓存扫描").toolbar{Button("重新扫描"){gen+=1}}.task(id:gen){do{data=try sysObj(await sysPath("POST","toolbox/scan",api,[:]));err=nil}catch{if !Task.isCancelled{err=error.localizedDescription}}} }
}
enum SysLogKind:String,CaseIterable,Identifiable {
    case operation="操作日志",login="面板登录",task="任务日志",ssh="SSH 登录"
    var id:String{rawValue}
    var route:String{switch self{case .operation:"core/logs/operation";case .login:"core/logs/login";case .task:"logs/tasks/search";case .ssh:"hosts/ssh/log"}}
    var key:String{switch self{case .operation:"operation";case .login:"ip";case .task:"taskID";case .ssh:"info"}}
}
struct LogsHome:View {
    let api:PanelAPI
    var body:some View{ List{
        ForEach(SysLogKind.allCases){k in NavigationLink(k.rawValue){SysLogList(api:api,kind:k)}}
        NavigationLink("系统日志"){SysSystemLog(api:api)}
    }.navigationTitle("日志审计") }
}
struct SysLogList:View {
    let api:PanelAPI;let kind:SysLogKind
    @State var gen=0
    @State var pending:SysConfirmation?
    @State var status=""
    @State var exported:String?
    @State var search=""
    var filterBody:SysObject{if kind == .ssh{return ["Status":status.isEmpty ? "All":status]};return status.isEmpty ? [:]:["status":status]}
    var fields:[(String,String)]{[("name","名称"),("source","来源"),("operation","操作"),("operate","操作"),("type","类型"),("node","节点"),("status","状态"),("taskStatus","任务状态"),("user","用户"),("authMode","认证方式"),("ip","IP"),("address","地址"),("port","端口"),("area","地区"),("path","路径"),("method","方法"),("userAgent","客户端"),("agent","客户端"),("latency","延迟"),("currentStep","当前步骤"),("createdAt","时间"),("dateStr","时间"),("endAt","结束时间"),("detailZH","详情"),("detailEN","Details"),("message","消息"),("errorMsg","错误")]}
    var body:some View{
        SysPage(api:api,title:kind.rawValue,route:kind.route,filters:filterBody,searchKey:kind.key,generation:gen){r in
            NavigationLink {
                List { SysFacts(obj:r,keys:fields); if kind == .task,let id=r["id"] as? String,!id.isEmpty { NavigationLink("读取任务日志"){SysLogContent(api:api,type:"task",name:"",taskID:id)} } }.navigationTitle("日志详情")
            } label:{
                SysListLabel(title:sysText(r["name"] ?? r["detailZH"] ?? r["user"] ?? r["ip"] ?? r["source"]),detail:[sysText(r["createdAt"] ?? r["dateStr"],""),sysText(r["status"],"")].filter{!$0.isEmpty}.joined(separator:" · "))
            }
        }.id(status).toolbar { Menu {
            Picker("状态",selection:$status){Text("全部状态").tag("");ForEach(kind == .task ? ["Success","Failed","Executing"] : ["Success","Failed"],id:\.self){Text($0).tag($0)}}
            if [.login,.operation].contains(kind){Button("清空此类日志",role:.destructive){
                pending=SysConfirmation(title:"永久清空\(kind.rawValue)？",details:"清理所有记录，不只清理筛选结果。"){
                    _=try await sysPath("POST","core/logs/clean",api,["logType":kind == .login ? "login":"operation"]);gen+=1
                }
            }}
            if kind == .ssh{Button("导出此状态的全部 SSH 记录为 CSV"){
                pending=SysConfirmation(title:"在服务器生成 CSV？",details:"导出所选状态的全部 SSH 记录，忽略文字搜索。",destructive:false){
                    let o=try await sysPath("POST","hosts/ssh/log/export",api,["Status":status.isEmpty ? "All":status])
                    guard let path=o as? String,!path.isEmpty else{throw SysError.shape};exported=path
                }
            }}
        } label:{Image(systemName:"ellipsis.circle")}.accessibilityLabel("日志选项") }
        .sysActions($pending).sheet(isPresented:Binding(get:{exported != nil},set:{if !$0{exported=nil}})){NavigationStack{Form{LabeledContent("服务器路径"){Text(exported ?? "").textSelection(.enabled)}}.navigationTitle("导出完成").toolbar{Button("完成"){exported=nil}}}}
    }
}
private struct SysSystemLog:View {
    let api:PanelAPI
    @State var files:[String]?
    @State var core=false
    @State var err:String?
    @State var gen=0
    var body:some View{List{Picker("组件",selection:$core){Text("Agent").tag(false);Text("Core").tag(true)}.pickerStyle(.segmented)
        if let err{SysNotice(message:err){gen+=1}}; if let files{if files.isEmpty{ContentUnavailableView("没有日志文件",systemImage:"doc.text")}; ForEach(files,id:\.self){ f in NavigationLink(f){SysLogContent(api:api,type:"system",name:core ? "Core-"+f:f,taskID:"")} }}else if err==nil{ProgressView()}
    }.navigationTitle("系统日志").task(id:gen){do{guard let a=try await sysPath("GET","logs/system/files",api) as? [String] else{throw SysError.shape}; files=a;err=nil}catch{if !Task.isCancelled{err=error.localizedDescription}}}}
}
struct SysLogContent:View {
    let api:PanelAPI;let type:String,name:String,taskID:String
    @Environment(\.scenePhase) private var phase
    @State var content:String?
    @State var err:String?
    @State var gen=0
    @State var page=1
    @State var latest=true
    @State var executing=false
    @State var remoteStatus=""
    @State var shareURL:URL?
    var body:some View{
        List {
            if type=="task"{LabeledContent("执行状态",value:remoteStatus.isEmpty ? "未报告":remoteStatus);if executing{ProgressView("任务执行中，每 2 秒更新").font(.footnote)}}
            Toggle("最新 500 行",isOn:$latest)
            if !latest{Stepper("第 \(page) 页",value:$page,in:1...100000)}
            if let err{SysNotice(message:err){gen+=1}}
            if let content{Text(content.isEmpty ? "此页没有内容":content).font(.footnote.monospaced()).textSelection(.enabled)}
            else if err==nil{ProgressView()}
            if let shareURL{Section{ShareLink(item:shareURL){Label("分享日志文件",systemImage:"square.and.arrow.up")}}footer:{Text("日志可能包含服务器敏感信息，分享前请检查。")}}
        }.navigationTitle("日志内容").toolbar{Menu{
            Button("刷新"){gen+=1}
            Button("准备导出日志文件"){do{try prepareShare()}catch{err=error.localizedDescription}}.disabled(content?.isEmpty != false)
        }label:{Image(systemName:"ellipsis.circle")}.accessibilityLabel("日志操作")}
        .task(id:"\(gen)-\(page)-\(latest)-\(phase == .active)"){
            guard phase == .active else{return}
            do{
                repeat{
                    try await load()
                    guard type=="task",executing,latest else{break}
                    try await Task.sleep(for:.seconds(2))
                }while !Task.isCancelled
            }catch{if !Task.isCancelled{err=error.localizedDescription;executing=false}}
        }.onDisappear{removeExport()}
    }
    @MainActor private func load()async throws{
        var p:SysObject=["type":type,"page":page,"pageSize":500,"latest":latest,"taskID":taskID];if !name.isEmpty{p["name"]=name}
        var result:Any
        do{result=try await api.request("POST","/api/v2/files/read/"+type,body:p,query:["operateNode":"local"])}
        catch let e as PanelAPIError where e.status==404 || e.status==405{try Task.checkCancellation();result=try await api.request("POST","/api/v2/files/read",body:p,query:["operateNode":"local"])}
        let d=try sysObj(result);guard let s=(d["content"] as? String) ?? (d["lines"] as? [Any])?.map({sysText($0,"")}).joined(separator:"\n") else{throw SysError.shape}
        try Task.checkCancellation()
        var status=sysText(d["taskStatus"],"")
        var running=status.lowercased()=="executing"
        if type=="task",status.isEmpty {
            // Old versions omit the per-task status. Like upstream, a count is just a coarse fallback.
            if let count=try? await sysPath("GET","logs/tasks/executing/count",api),let n=sysInt(count),n>0{status="服务器仍有执行中的任务";running=true}
        }
        try Task.checkCancellation();content=s;err=nil;remoteStatus=status;executing=running
    }
    private func prepareShare()throws{
        guard let content,!content.isEmpty else{throw SysError.invalid("没有可导出的日志。")}
        removeExport()
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent("monodash-log-\(UUID().uuidString)",isDirectory:true)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let path=directory.appendingPathComponent("panel-log.txt")
        try content.write(to:path,atomically:true,encoding:.utf8);try FileManager.default.setAttributes([.protectionKey:FileProtectionType.completeUnlessOpen],ofItemAtPath:path.path);shareURL=path
    }
    private func removeExport(){if let shareURL{try? FileManager.default.removeItem(at:shareURL.deletingLastPathComponent());self.shareURL=nil}}
}
