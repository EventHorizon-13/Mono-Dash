// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers

struct ServiceBackups:View{
    let api:PanelAPI,type:String,name:String,detail:String
    @State private var lastTask:String?
    var target:SvcData{["type":type,"name":name,"detailName":detail]}
    var body:some View{
        List{Section{NavigationLink("创建备份"){SvcEditor("创建备份",[SvcField("description","备注"),SvcField("secret","备份密码（可留空）",.secret)],confirm:"备份 \(name) / \(detail)。"){v in let id=UUID().uuidString;var b=v.merging(target){_,n in n};b["taskID"]=id;b["args"]=[String]();_=try await api.request("POST","/api/v2/backups/backup",body:b,query:["operateNode":"local"]);lastTask=id}}
            NavigationLink("备份记录"){SvcPaged("备份记录",api,"/api/v2/backups/record/search",headline:["fileName","id"],sub:["status","createdAt"],query:["operateNode":"local"],body:{p,s in target.merging(["page":p,"pageSize":30,"info":s]){_,n in n}}){r in ServiceBackupRecord(api:api,target:target,r:r,onTask:{lastTask=$0})}}
            if type != "app" && !detail.isEmpty{NavigationLink("从备份文件导入"){ImportServiceBackup(api:api,type:type,name:name,detail:detail,onTask:{lastTask=$0})}}
        };if let lastTask{NavigationLink("查看最近操作日志"){OpTaskLog(api:api,id:lastTask)}}}.navigationTitle("备份与恢复")
    }
}
struct ServiceBackupRecord:View{
    let api:PanelAPI,target:SvcData,r:SvcData,onTask:(String)->Void
    @State private var local:URL?
    @State private var progress=0.0
    @State private var busy=false
    @State private var message:String?
    var body:some View{List{SvcFacts(r,[("fileName","文件名"),("fileDir","位置"),("createdAt","创建时间"),("status","状态"),("message","说明"),("description","备注"),("accountName","账户")])
        NavigationLink("恢复此备份"){SvcEditor("恢复备份",[SvcField("secret","解密密码（未加密留空）",.secret)],confirm:"将以 \(SvcValues.text(r["fileName"])) 覆盖当前数据。"){v in var b=target.merging(v){_,n in n};let task=UUID().uuidString;b["file"]=(SvcValues.text(r["fileDir"]) as NSString).appendingPathComponent(SvcValues.text(r["fileName"]));b["taskID"]=task;b["downloadAccountID"]=SvcValues.int(r["downloadAccountID"]);if SvcValues.text(target["type"])=="app"{b["backupRecordID"]=SvcValues.int(r["id"]);b["timeout"]=1800};_=try await api.request("POST","/api/v2/backups/recover",body:b,query:["operateNode":"local"]);onTask(task)}}
        if let local{ShareLink(item:local){Label("保存或分享下载的文件",systemImage:"square.and.arrow.up")}}else if busy{ProgressView(value:progress)}else{Button("下载到本机"){Task{await download()}}}
        if let message{Text(message).foregroundStyle(.red)}
        SvcAction("删除这份备份",detail:SvcValues.text(r["fileName"]),destructive:true){_=try await api.request("POST","/api/v2/backups/record/del",body:["ids":[SvcValues.int(r["id"])],"node":"local"])}
    }.navigationTitle("备份详情").onDisappear{if let local {try? FileManager.default.removeItem(at:local);self.local=nil}}}
    private func download()async{busy=true;defer{busy=false};do{let path=try await api.request("POST","/api/v2/backups/record/download",body:["fileDir":SvcValues.text(r["fileDir"]),"fileName":SvcValues.text(r["fileName"]),"downloadAccountID":SvcValues.int(r["downloadAccountID"])]) as? String ?? "";guard path.hasPrefix("/") else{throw SvcProblem("面板未返回可下载的备份位置。")};let item=try PanelFile(["path":path,"name":(path as NSString).lastPathComponent,"isDir":false]);local=try await FileDesk(api:api).download(item){pct in Task{@MainActor in progress=pct}};message=nil}catch{message=error.localizedDescription}}
}
struct ImportServiceBackup:View{
    let api:PanelAPI,type:String,name:String,detail:String,onTask:(String)->Void
    @State private var gen=0
    @State private var pick=false
    @State private var uploading=false
    @State private var progress=0.0
    @State private var error:String?
    var body:some View{SvcFetch(load:{
        let raw=try await api.request("GET","/api/v2/settings/basedir");guard let base=raw as? String,base.hasPrefix("/"),[type,name,detail].allSatisfy({!$0.isEmpty && !$0.contains("/") && $0 != "." && $0 != ".."}) else{throw SvcProblem("无法确定实例导入目录。")}
        let dir=(base as NSString).appendingPathComponent("uploads/database/\(type)/\(name)/\(detail)");let d=try await api.request("POST","/api/v2/files/search",body:["path":dir,"expand":true,"showHidden":false,"page":1,"pageSize":200,"sortBy":"name","sortOrder":"descending"])
        return ["dir":dir,"files":SvcValues.rows(d)] as SvcData
    }){v in let b=v as? SvcData ?? [:],dir=SvcValues.text(b["dir"]),files=(b["files"] as? [SvcData] ?? []).filter{$0["isDir"] as? Bool != true}
        List{Section{Button("从 iPhone 文件上传"){pick=true}.disabled(uploading);if uploading{ProgressView(value:progress)};if let error{Text(error).foregroundStyle(.red)}
            NavigationLink("选择服务器文件"){SvcEditor("从服务器导入",[SvcField("filePath","服务器绝对路径",.remotePath(api,.files),"",true)]){inV in let path=SvcValues.text(inV["filePath"]);guard path.hasPrefix("/") else{throw SvcProblem("请输入绝对路径。")};_=try await api.request("POST","/api/v2/backups/upload",body:["filePath":path,"targetDir":dir+"/"]);gen+=1}}
        };Section("已导入的备份"){ForEach(files.indices,id:\.self){i in let name=SvcValues.text(files[i]["name"]),path=(dir as NSString).appendingPathComponent(name);NavigationLink(name){List{
            NavigationLink("从此文件恢复"){SvcEditor("导入并恢复",[SvcField("secret","解密密码（如有）",.secret)],confirm:"当前数据库内容将被所选备份覆盖。"){v in let task=UUID().uuidString;_=try await api.request("POST","/api/v2/backups/recover/byupload",body:["downloadAccountID":0,"type":type,"name":self.name,"detailName":detail,"file":path,"secret":SvcValues.text(v["secret"]),"taskID":task,"timeout":0],query:["operateNode":"local"]);onTask(task)}}
            SvcAction("移除导入文件",detail:path,destructive:true){_=try await api.request("POST","/api/v2/files/del",body:["path":path,"forceDelete":false,"isDir":false]);gen+=1}
        }}}}}
        .fileImporter(isPresented:$pick,allowedContentTypes:[.data]){res in Task{do{let u=try res.get(),granted=u.startAccessingSecurityScopedResource();defer{if granted{u.stopAccessingSecurityScopedResource()}};uploading=true;progress=0;defer{uploading=false};try await FileDesk(api:api).upload(u,to:dir){fraction in Task{@MainActor in progress=fraction}};gen+=1;error=nil}catch{self.error=error.localizedDescription}}}
    }.id(gen).navigationTitle("备份文件导入")}
}
