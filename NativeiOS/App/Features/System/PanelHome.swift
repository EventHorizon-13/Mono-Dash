// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct SysFieldSpec:Identifiable {
    var id:String; var title:String; var choices:[String]; var secret:Bool; var multiline:Bool
    init(_ id:String,_ title:String,_ choices:[String]=[],secret:Bool=false,multiline:Bool=false){self.id=id;self.title=title;self.choices=choices;self.secret=secret;self.multiline=multiline}
}
struct SysInput:View {
    let f:SysFieldSpec; @Binding var value:String
    var body:some View {
        if !f.choices.isEmpty {Picker(f.title,selection:$value){if !f.choices.contains(value){Text(value.isEmpty ? "请选择" : value).tag(value)}; ForEach(f.choices,id:\.self){Text($0).tag($0)}} }
        else if f.secret {SecureField(f.title,text:$value).textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive()}
        else {LabeledContent{TextField(f.title,text:$value,axis:f.multiline ? .vertical:.horizontal).labelsHidden().multilineTextAlignment(.trailing).autocorrectionDisabled().textInputAutocapitalization(.never)}label:{Text(f.title)}}
    }
}
struct PanelHome:View {
    let api:PanelAPI
    var body:some View {List {
        Section("控制面板"){NavigationLink{SysSettings(api:api,security:false)}label:{Label("面板设置",systemImage:"gearshape")};NavigationLink{SysSettings(api:api,security:true)}label:{Label("安全设置",systemImage:"lock.shield")}; NavigationLink{SysMemo(api:api)}label:{Label("备忘录",systemImage:"note.text")}}
        Section("数据与通知"){NavigationLink("备份账号"){BackupHome(api:api)};NavigationLink("系统快照"){SnapshotHome(api:api)};NavigationLink("告警"){SysAlerts(api:api)}}
        Section("系统"){NavigationLink("API 接口"){SysPanelAPIInfo(api:api)};NavigationLink("关于 1Panel"){SysPanelAbout()};NavigationLink("关于主机"){SysInfoHome(api:api,title:"主机信息",method:"GET",route:"dashboard/base/os",fields:[("os","操作系统"),("platform","平台"),("platformFamily","发行版"),("platformVersion","版本"),("kernelVersion","内核"),("kernelArch","架构"),("hostname","主机名")])}}
    }.navigationTitle("面板")}
}
private struct SysSettings:View {
    let api:PanelAPI;let security:Bool
    @State var values:SysObject=[:],agent:SysObject=[:],fail:String?,gen=0
    var specs:[SysFieldSpec]{
        security ? [.init("ServerPort","面板端口"),.init("BindAddress","绑定地址"),.init("SecurityEntrance","安全入口"),.init("AllowIPs","授权 IP"),.init("BindDomain","绑定域名"),.init("ExpirationDays","密码过期天数"),.init("ComplexityVerification","密码复杂度",["Enable","Disable"]),.init("NoAuthSetting","未登录响应",["200","400","401","403","404","408","416","444","500"])] :
        [.init("systemIP","默认访问地址"),.init("Theme","面板外观",["light","dark","auto"]),.init("Language","面板语言",["zh","en","ja","ms","pt-BR","zh-Hant"]),.init("MenuTabs","菜单标签",["Enable","Disable"]),.init("SessionTimeout","会话超时（秒）"),.init("DeveloperMode","开发者模式",["Enable","Disable"])]
    }
    var body:some View{List{
        if let fail{SysNotice(message:fail){gen+=1}}else if values.isEmpty{ProgressView()}
        if !values.isEmpty{
            if !security { SysFacts(obj:values,keys:[("userName","面板用户名")]) }
            ForEach(specs){s in let camel=s.id.prefix(1).lowercased()+s.id.dropFirst(); let old=sysText(s.id=="systemIP" ? agent["systemIP"] : (values[camel] ?? values[s.id]),"")
                NavigationLink { SysSettingEdit(api:api,spec:s,original:old,security:security,finished:{gen+=1}) } label:{LabeledContent(s.title,value:old.isEmpty ? "未设置":old)}
            }
            if security {
                NavigationLink("更改面板密码"){SysPassword(api:api)}
                NavigationLink("HTTPS 证书信息"){SysInfoHome(api:api,title:"HTTPS 证书",method:"GET",route:"core/settings/ssl/info",fields:[("domain","域名"),("primaryDomain","主域名"),("dnsNames","域名"),("issuerName","签发者"),("notAfter","到期"),("expireDate","到期"),("type","类型"),("sslType","证书类型")])}
                SysFacts(obj:values,keys:[("ssl","HTTPS"),("mfaStatus","双因素认证"),("apiInterfaceStatus","API 接口状态")])
            }
        }
    }.navigationTitle(security ? "安全设置":"面板设置").refreshable{await load()}.task(id:gen){await load()} }
    @MainActor private func load()async{ do{values=try sysObj(await sysPath("POST","core/settings/search",api,[:])); if !security{agent=try sysObj(await sysPath("POST","settings/search",api,[:]))};fail=nil}catch{if !Task.isCancelled{fail=error.localizedDescription}} }
}
private struct SysSettingEdit:View {
    let api:PanelAPI,spec:SysFieldSpec,original:String,security:Bool;let finished:()->Void
    @Environment(\.dismiss) private var dismiss
    @State var value="",pending:SysConfirmation?
    var body:some View{Form{Section{SysInput(f:spec,value:$value)} footer:{if security{Text("修改访问设置可能断开本机与面板的连接。")}}
        Button("保存"){pending=SysConfirmation(title:"保存\(spec.title)？",details:security ? "请确认仍有可用的面板管理方式。":"仅更改这台服务器的设置。",destructive:security){
            if spec.id=="ServerPort",!(Int(value).map{(1...65535).contains($0)} ?? false){throw SysError.invalid("端口应为 1–65535。")}
            if ["ExpirationDays","SessionTimeout"].contains(spec.id),!(Int(value).map{$0>=0} ?? false){throw SysError.invalid("请输入非负整数。")}
            _=try await sysPath("POST",spec.id=="systemIP" ? "settings/update":"core/settings/update",api,["key":spec.id,"value":value]); finished();dismiss()
        }}.disabled(value==original)
    }.navigationTitle(spec.title).onAppear{value=original}.sysActions($pending)}
}
private struct SysPassword:View {
    let api:PanelAPI; @State var old="",new="",confirm="",pending:SysConfirmation?
    @Environment(\.dismiss) var dismiss
    var body:some View{Form{
        SecureField("当前密码",text:$old);SecureField("新密码",text:$new);SecureField("再次输入新密码",text:$confirm)
        Button("更改密码"){ pending=SysConfirmation(title:"更改面板密码？",details:"仅在你主动确认后更新。"){
            do{let current=try sysObj(await sysPath("GET","core/auth/current",api)); guard let name=current["name"] as? String,!name.isEmpty else{throw SysError.shape}
                _=try await sysPath("POST","core/auth/current/update",api,["name":name,"oldPassword":Data(old.utf8).base64EncodedString(),"password":Data(new.utf8).base64EncodedString()])
            }catch let e as PanelAPIError where e.status==404 || e.status==405 {
                _=try await sysPath("POST","core/settings/password/update",api,["oldPassword":old,"newPassword":new])
            };old="";new="";confirm="";dismiss()
        }}.disabled(old.isEmpty || new.isEmpty || new != confirm || old==new)
    }.privacySensitive().navigationTitle("更改密码").sysActions($pending)}
}
private struct SysMemo:View {
    let api:PanelAPI
    @State var value="",initial:String?,err:String?,gen=0,pending:SysConfirmation?
    @Environment(\.dismiss) var dismiss
    var body:some View{Form{if let err{SysNotice(message:err){gen+=1}};if initial != nil{
        TextEditor(text:$value).frame(minHeight:180).accessibilityLabel("面板备忘录")
        Button("保存"){pending=SysConfirmation(title:"保存备忘录？",details:"将更新服务器面板上的备忘录。",destructive:false){
            _=try await sysPath("POST","core/settings/memo",api,["content":value]);dismiss()
        }}.disabled(value==initial)
    }else if err==nil{ProgressView()}}.navigationTitle("备忘录").sysActions($pending).task(id:gen){do{guard let s=try await sysPath("GET","core/settings/memo",api) as? String else{throw SysError.shape}; value=s;initial=s;err=nil}catch{if !Task.isCancelled{err=error.localizedDescription}}}}
}
private struct SysAlerts:View {
    let api:PanelAPI;@State var gen=0,pending:SysConfirmation?
    var body:some View{List{
        NavigationLink("告警规则"){SysPage(api:api,title:"告警规则",route:"alert/search",filters:["orderBy":"created_at","type":"","method":"","status":""],generation:gen){r in NavigationLink{SysAlertRule(api:api,record:r,changed:{gen+=1})}label:{SysListLabel(title:sysText(r["title"],sysText(r["type"])),detail:sysText(r["status"]))}}}
        NavigationLink("告警日志"){SysPage(api:api,title:"告警日志",route:"alert/logs/search",generation:gen){r in VStack(alignment:.leading){Text(sysText(r["message"]));Text(sysText(r["createdAt"])).font(.caption).foregroundStyle(.secondary)}}
            .toolbar{Button("清空",role:.destructive){pending=SysConfirmation(title:"清空全部告警日志？",details:"记录将永久删除。"){_=try await sysPath("POST","alert/logs/clean",api);gen+=1}}}.sysActions($pending)}
        NavigationLink("通知配置"){SysInfoHome(api:api,title:"通知配置",method:"POST",route:"alert/config/info",fields:[("type","方式"),("title","名称"),("status","启用状态"),("createdAt","创建时间")])}
    }.navigationTitle("告警")}
}
private struct SysAlertRule:View {
    let api:PanelAPI;let record:SysObject;let changed:()->Void
    @State var pending:SysConfirmation?
    @Environment(\.dismiss) var dismiss
    var body:some View{Form{
        SysFacts(obj:record,keys:[("title","名称"),("type","监控类型"),("status","状态"),("method","通知方式"),("cycle","周期"),("count","阈值"),("sendCount","发送次数"),("project","项目")])
        if let id=sysInt(record["id"]) {let next=sysText(record["status"])=="Enable" ? "Disable":"Enable"
            Button(next=="Enable" ? "启用规则":"暂停规则"){pending=SysConfirmation(title:"更改规则状态？",details:sysText(record["title"],sysText(record["type"])),destructive:next=="Disable"){
                _=try await sysPath("POST","alert/status",api,["id":id,"status":next]);changed();dismiss()
            }}
            Button("删除规则",role:.destructive){pending=SysConfirmation(title:"删除告警规则？",details:"此操作不可撤销。"){
                _=try await sysPath("POST","alert/del",api,["id":id]);changed();dismiss()
            }}
        }
    }.navigationTitle("规则").sysActions($pending)}
}

