// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct BackupHome:View {
    let api:PanelAPI; @State private var gen=0
    @State private var adding=false
    @State private var filter=""
    var body:some View{SysPage(api:api,title:"备份账号",route:"backups/search",filters:["name":"","type":filter],searchKey:"name",generation:gen){r in
        NavigationLink {SysAccountForm(api:api,original:r,changed:{gen+=1})}label:{SysListLabel(title:sysText(r["name"]),detail:[sysText(r["type"],""),sysText(r["bucket"],""),sysText(r["backupPath"],"")].filter{!$0.isEmpty}.joined(separator:" · "),symbol:"externaldrive")}
    }.id(filter).toolbar{Menu{Picker("账号类型",selection:$filter){Text("全部").tag("");ForEach(SysAccount.types,id:\.self){Text($0).tag($0)}}}label:{Image(systemName:"line.3.horizontal.decrease.circle")}.accessibilityLabel("按类型筛选");Button{adding=true}label:{Image(systemName:"plus")}.accessibilityLabel("添加备份账号")}.sheet(isPresented:$adding){NavigationStack{SysAccountForm(api:api,original:[:],changed:{gen+=1}).toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){adding=false}}}}}}
}
private struct SysAccountForm:View {
    let api:PanelAPI;let original:SysObject;let changed:()->Void
    @Environment(\.dismiss) var dismiss
    @State var type="SFTP"
    @State var d:[String:String]=[:]
    @State var pending:SysConfirmation?
    @State var msg:String?
    @State var buckets:[String]=[]
    @State var seeded=false
    var editing:Bool{sysInt(original["id"]) != nil}
    var auth:[SysFieldSpec]{
        switch type{
        case "SFTP":return [.init("address","主机"),.init("port","端口"),.init("accessKey","用户名"),.init("authMode","认证方式",["password","key"]),.init("credential",d["authMode"]=="key" ? "私钥":"密码",secret:true,multiline:d["authMode"]=="key")]+(d["authMode"]=="key" ? [.init("passPhrase","私钥口令",secret:true)]:[])
        case "WebDAV":return [.init("address","WebDAV 地址"),.init("accessKey","用户名"),.init("credential","密码",secret:true)]
        case "OneDrive","GoogleDrive":return [.init("refresh_token","刷新令牌",secret:true,multiline:true),.init("isCN","国内服务",["true","false"])]
        case "ALIYUN":return [.init("refresh_token","刷新令牌",secret:true,multiline:true),.init("drive_id","云盘 ID")]
        case "LOCAL":return []
        default:return [.init("accessKey","访问 ID"),.init("credential","访问密钥",secret:true)] + (type=="KODO" ? [.init("domain","域名")] : type=="UPYUN" ? [] : [.init("endpoint","服务地址"),.init("region","区域")])
        }
    }
    func bind(_ k:String)->Binding<String>{Binding(get:{d[k,default:""]},set:{d[k]=$0})}
    var body:some View{Form{
        Section("基本信息"){SysInput(f:.init("name","名称"),value:bind("name"));Picker("类型",selection:$type){ForEach(SysAccount.types,id:\.self){Text($0).tag($0)}}.disabled(editing)}
        if !auth.isEmpty{ Section("连接与认证"){ForEach(auth){f in SysInput(f:f,value:bind(f.id))}} }
        Section("存储"){if !["SFTP","LOCAL","WebDAV","OneDrive","GoogleDrive","ALIYUN"].contains(type){SysInput(f:.init("bucket","存储桶"),value:bind("bucket"))
                if ["OSS","COS","S3","MINIO","KODO","UPYUN"].contains(type){Button("列出存储桶"){perform("读取存储桶","backups/buckets",false)};if !buckets.isEmpty{Picker("已发现的存储桶",selection:bind("bucket")){Text("选择").tag("");ForEach(buckets,id:\.self){Text($0).tag($0)}}}}
            };SysInput(f:.init("backupPath","备份目录"),value:bind("backupPath"))}
        Section{if let msg{Text(msg).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)}
            if type=="LOCAL"{NavigationLink("本地备份目录"){SysLocalBackupPath(api:api)}}
            if type != "LOCAL"{Button("测试连接"){perform("测试连接","backups/conn/check",false)}}
            Button("保存账号"){perform("保存备份账号",editing ? "backups/update":"backups",true)}.disabled(d["name",default:""].trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
        }
        if let id=sysInt(original["id"]){
            Section{if ["OneDrive","ALIYUN"].contains(type){Button("刷新令牌"){pending=SysConfirmation(title:"刷新备份账号令牌？",details:sysText(original["name"]),destructive:false){_=try await sysPath("POST","backups/refresh/token",api,["id":id]);msg="令牌已刷新"}}}
                Button("删除账号",role:.destructive){pending=SysConfirmation(title:"删除备份账号？",details:"引用此账号的备份任务可能无法运行。"){_=try await sysPath("POST","backups/del",api,["id":id]);changed();dismiss()}}
            }
        }
    }.navigationTitle(editing ? "备份账号":"新增账号").sysActions($pending).onAppear{if !seeded{seeded=true;seed()}}}
    func seed(){
        type=sysText(original["type"],"SFTP"); let vars=SysAccount.object(original["varsJson"] ?? original["vars"])
        for k in ["name","bucket","backupPath","accessKey","credential"]{d[k]=sysText(original[k],"")}
        for k in ["address","port","authMode","passPhrase","region","domain","refresh_token","drive_id","isCN"]{d[k]=sysText(vars[k],"")}
        d["endpoint"]=sysText(vars["endpointItem"] ?? vars["endpoint"],"");if d["port"]==""{d["port"]="22"};if d["authMode"]==""{d["authMode"]="password"};if d["isCN"]==""{d["isCN"]="false"}
    }
    func perform(_ label:String,_ path:String,_ save:Bool){
        pending=SysConfirmation(title:label+"？",details:"仅向当前已连接的 1Panel 服务器提交此账号配置。",destructive:false){
            if save{try SysAccount.validateSave(type,d)};let payload=try SysAccount.payload(type,d,original);let result=try await sysPath("POST",path,api,payload)
            if save{changed();dismiss()}else if path.hasSuffix("buckets"){ guard let a=result as? [Any] else{throw SysError.shape};buckets=a.compactMap{($0 as? String) ?? (($0 as? SysObject)?["name"] as? String)};msg="发现 \(buckets.count) 个存储桶" }
            else{msg="连接成功"}
        }
    }
}


private struct SysLocalBackupPath:View {
    let api:PanelAPI
    @State var path:String?
    @State var err:String?
    @State var generation=0
    var body:some View{List{if let err{SysNotice(message:err){generation+=1}}else if let path{Text(path).textSelection(.enabled)}else{ProgressView()}}.navigationTitle("本地备份目录").task(id:generation){
        do{guard let v=try await sysPath("GET","backups/local",api) as? String else{throw SysError.shape};path=v;err=nil}catch{if !Task.isCancelled{err=error.localizedDescription}}
    }}
}
