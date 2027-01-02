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
        else if f.secret && f.multiline {SysSecretText(title:f.title,value:$value)}
        else if f.secret {SecureField(f.title,text:$value).textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive()}
        else {LabeledContent{TextField(f.title,text:$value,axis:f.multiline ? .vertical:.horizontal).labelsHidden().multilineTextAlignment(.trailing).autocorrectionDisabled().textInputAutocapitalization(.never)}label:{Text(f.title)}}
    }
}
private struct SysSecretText:View{
    let title:String; @Binding var value:String; @State var show=false
    var body:some View{VStack(alignment:.leading){
        LabeledContent(title){Button(show ? "隐藏":"显示和编辑"){show.toggle()}.buttonStyle(.borderless)}
        if show {TextEditor(text:$value).font(.footnote.monospaced()).frame(minHeight:96).autocorrectionDisabled().textInputAutocapitalization(.never).privacySensitive()}
        else{Text(value.isEmpty ? "未设置":"••••••••").foregroundStyle(.secondary)}
    }.privacySensitive()}
}
struct PanelHome:View {
    let api:PanelAPI
    var body:some View {List {
        Section("控制面板"){NavigationLink{SysSettings(api:api,security:false)}label:{Label("面板设置",image: MonoIcon.gear.asset)};NavigationLink{SysSettings(api:api,security:true)}label:{Label("安全设置",image: MonoIcon.shield.asset)}; NavigationLink{SysMemo(api:api)}label:{Label("备忘录",image: MonoIcon.doc.asset)}}
        Section("数据与通知"){NavigationLink("备份账号"){BackupHome(api:api)};NavigationLink("系统快照"){SnapshotHome(api:api)};NavigationLink("告警"){SysAlerts(api:api)}}
        Section("系统"){NavigationLink("API 接口"){SysPanelAPIInfo(api:api)};NavigationLink("关于 1Panel"){SysPanelAbout()};NavigationLink("关于主机"){SysInfoHome(api:api,title:"主机信息",method:"GET",route:"dashboard/base/os",fields:[("os","操作系统"),("platform","平台"),("platformFamily","发行版"),("platformVersion","版本"),("kernelVersion","内核"),("kernelArch","架构"),("hostname","主机名")])}}
    }.navigationTitle("面板")}
}
private struct SysSettings:View {
    let api:PanelAPI;let security:Bool
    @State var values:SysObject=[:]
    @State var agent:SysObject=[:]
    @State var fail:String?
    @State var gen=0
    @State var pending:SysConfirmation?
    var specs:[SysFieldSpec]{
        security ? [.init("ServerPort","面板端口"),.init("BindAddress","绑定地址"),.init("SecurityEntrance","安全入口"),.init("AllowIPs","授权 IP",multiline:true),.init("BindDomain","绑定域名"),.init("ExpirationDays","密码过期天数"),.init("ComplexityVerification","密码复杂度",["Enable","Disable"]),.init("NoAuthSetting","未登录响应",["200","400","401","403","404","408","416","444","500"])] :
        [.init("systemIP","默认访问地址"),.init("Theme","面板外观",["light","dark","auto"]),.init("Language","面板语言",["zh","en","ja","ms","pt-BR","zh-Hant"]),.init("MenuTabs","菜单标签",["Enable","Disable"]),.init("SessionTimeout","会话超时（秒）"),.init("DeveloperMode","开发者模式",["Enable","Disable"])]
    }
    var body:some View{Form{
        if let fail{SysNotice(message:fail){gen+=1}}else if values.isEmpty{ProgressView()}
        if !values.isEmpty{
            if security {
                Section("访问控制"){ForEach(Array(specs.prefix(5))){settingRow($0)}}
                Section{
                    Toggle("面板 HTTPS",isOn:Binding(get:{settingValue("ssl")=="Enable"},set:{v in
                        guard settingValue("ssl")=="Enable",!v else{return}
                        pending=SysConfirmation(title:"关闭面板 HTTPS？",details:"这会移除传输加密并可能断开连接。请确认已有其他安全管理方式。"){
                            _=try await sysPath("POST","core/settings/ssl/update",api,["ssl":"Disable","sslType":settingValue("sslType")]);values["ssl"]="Disable"
                        }
                    })).disabled(settingValue("ssl") != "Enable")
                    NavigationLink("HTTPS 证书信息"){SysInfoHome(api:api,title:"HTTPS 证书",method:"GET",route:"core/settings/ssl/info",fields:[("domain","域名"),("primaryDomain","主域名"),("dnsNames","域名"),("issuerName","签发者"),("notAfter","到期"),("expireDate","到期"),("type","类型"),("sslType","证书类型")])}
                } header:{Text("HTTPS")} footer:{Text("开启 HTTPS 和安装证书请使用 1Panel 网页面板。")}
                Section("安全策略"){ForEach(Array(specs.dropFirst(5).prefix(2))){settingRow($0)}}
                Section{SysFacts(obj:values,keys:[("mfaStatus","双因素认证")]);Label("MFA 设置请使用网页面板",image: MonoIcon.info.asset).foregroundStyle(.secondary)} header:{Text("双因素认证")}
                Section("其他"){if let response=specs.last{settingRow(response)}}
            }else{
                Section("基本信息"){
                    if let address=specs.first{settingRow(address)}
                    SysFacts(obj:values,keys:[("userName","面板用户名")])
                    LabeledContent("登录密码",value:"在网页面板修改")
                }
                Section{ForEach(Array(specs.dropFirst().prefix(3))){settingRow($0)}} header:{Text("显示设置")} footer:{Text("这些设置只改变 1Panel 网页面板，不改变本 App 的原生界面。")}
                Section("安全设置"){ForEach(Array(specs.suffix(2))){settingRow($0)}}
                Section("高级设置"){NavigationLink("API 接口"){SysPanelAPIInfo(api:api)}}
            }
        }
    }.navigationTitle(security ? "安全设置":"面板设置").refreshable{await load()}.task(id:gen){await load()}.sysActions($pending)}
    private func settingValue(_ key:String)->String{let camel=key.prefix(1).lowercased()+key.dropFirst();return sysText(key=="systemIP" ? agent["systemIP"] : (values[camel] ?? values[key]),"")}
    @ViewBuilder private func settingRow(_ spec:SysFieldSpec)->some View{
        let old=settingValue(spec.id)
        if spec.choices==["Enable","Disable"] {
            Toggle(spec.title,isOn:Binding(get:{old=="Enable"},set:{v in
                let next=v ? "Enable":"Disable";guard old != next else{return}
                pending=SysConfirmation(title:(v ? "启用":"停用")+spec.title+"？",details:security ? "将修改该服务器的安全策略。":"将更新服务器面板的设置。",destructive:security && !v){
                    _=try await sysPath("POST","core/settings/update",api,["key":spec.id,"value":next]);let camel=spec.id.prefix(1).lowercased()+spec.id.dropFirst();values[camel]=next
                }
            })).disabled(!spec.choices.contains(old))
        }else{
            NavigationLink {SysSettingEdit(api:api,spec:spec,original:old,security:security,finished:{gen+=1})} label:{LabeledContent(spec.title,value:old.isEmpty ? "未设置":old)}
        }
    }
    @MainActor private func load()async{
        do{
            var latest=try sysObj(await sysPath("POST","core/settings/search",api,[:]))
            // Same best-effort compatibility lookup as upstream; don't retain remote API keys.
            if !security {
                if let user=try? sysObj(await sysPath("GET","core/auth/current",api)),sysText(latest["userName"],"").isEmpty,let name=user["name"] as? String{latest["userName"]=name}
                agent=try sysObj(await sysPath("POST","settings/search",api,[:]))
            }
            latest.removeValue(forKey:"apiKey")
            try Task.checkCancellation();values=latest;fail=nil
        }catch{if !Task.isCancelled{fail=error.localizedDescription}}
    }
}

private struct SysSettingEdit:View {
    let api:PanelAPI,spec:SysFieldSpec,original:String,security:Bool;let finished:()->Void
    @Environment(\.dismiss) private var dismiss
    @State var value=""
    @State var pending:SysConfirmation?
    var body:some View{Form{Section{SysInput(f:spec,value:$value)} footer:{if security{Text("修改访问设置可能断开本机与面板的连接。")}}
        Button("保存"){pending=SysConfirmation(title:"保存\(spec.title)？",details:security ? "请确认仍有可用的面板管理方式。":"仅更改这台服务器的设置。",destructive:security){
            if spec.id=="ServerPort",!(Int(value).map{(1...65535).contains($0)} ?? false){throw SysError.invalid("端口应为 1–65535。")}
            if ["ExpirationDays","SessionTimeout"].contains(spec.id),!(Int(value).map{$0>=0} ?? false){throw SysError.invalid("请输入非负整数。")}
            if spec.id=="SecurityEntrance",!SysPanelSettings.validEntrance(value){throw SysError.invalid("安全入口应为 5–116 位英文字母或数字。")}
            _=try await sysPath("POST",spec.id=="systemIP" ? "settings/update":"core/settings/update",api,["key":spec.id,"value":value]); finished();dismiss()
        }}.disabled(value==original)
    }.navigationTitle(spec.title).onAppear{value=original}.sysActions($pending)}
}
private struct SysMemo:View {
    let api:PanelAPI
    @State var value=""
    @State var initial:String?
    @State var err:String?
    @State var gen=0
    @State var pending:SysConfirmation?
    @Environment(\.dismiss) var dismiss
    var body:some View{Form{if let err{SysNotice(message:err){gen+=1}};if initial != nil{
        TextEditor(text:$value).frame(minHeight:180).accessibilityLabel("面板备忘录")
        Button("保存"){pending=SysConfirmation(title:"保存备忘录？",details:"将更新服务器面板上的备忘录。",destructive:false){
            _=try await sysPath("POST","core/settings/memo",api,["content":value]);dismiss()
        }}.disabled(value==initial)
    }else if err==nil{ProgressView()}}.navigationTitle("备忘录").sysActions($pending).task(id:gen){do{guard let s=try await sysPath("GET","core/settings/memo",api) as? String else{throw SysError.shape}; value=s;initial=s;err=nil}catch{if !Task.isCancelled{err=error.localizedDescription}}}}
}
private struct SysAlerts:View {
    let api:PanelAPI;@State var gen=0
    @State var pending:SysConfirmation?
    var body:some View{List{
        NavigationLink("告警规则"){SysPage(api:api,title:"告警规则",route:"alert/search",filters:["orderBy":"created_at","type":"","method":"","status":""],generation:gen){r in NavigationLink{SysAlertRule(api:api,record:r,changed:{gen+=1})}label:{SysListLabel(title:sysText(r["title"],sysText(r["type"])),detail:sysText(r["status"]))}}}
        NavigationLink("告警日志"){SysPage(api:api,title:"告警日志",route:"alert/logs/search",filters:["status":""],generation:gen){r in VStack(alignment:.leading){Text(sysText(r["message"]));HStack{Text(sysText(r["status"])).foregroundStyle(["PushSuccess","Success"].contains(sysText(r["status"])) ? Color.green:Color.secondary);Text(sysText(r["createdAt"])).foregroundStyle(.secondary)}.font(.caption)}}
            .toolbar{Button("清空",role:.destructive){pending=SysConfirmation(title:"清空全部告警日志？",details:"记录将永久删除。"){_=try await sysPath("POST","alert/logs/clean",api);gen+=1}}}.sysActions($pending)}
        NavigationLink("通知配置"){SysAlertNotifications(api:api)}
    }.navigationTitle("告警")}
}
private struct SysAlertRule:View {
    let api:PanelAPI;let record:SysObject;let changed:()->Void
    @State var pending:SysConfirmation?
    @Environment(\.dismiss) var dismiss
    var body:some View{Form{
        SysFacts(obj:record,keys:[("title","名称"),("type","监控类型"),("status","状态"),("method","通知方式"),("cycle","周期"),("count","阈值"),("sendCount","发送次数"),("project","项目")])
        if let id=sysInt(record["id"]) {
            Toggle("启用告警规则",isOn:Binding(get:{sysText(record["status"])=="Enable"},set:{on in let next=on ? "Enable":"Disable";pending=SysConfirmation(title:"更改规则状态？",details:sysText(record["title"],sysText(record["type"])),destructive:next=="Disable"){
                _=try await sysPath("POST","alert/status",api,["id":id,"status":next]);changed();dismiss()
            }}))
            Button("删除规则",role:.destructive){pending=SysConfirmation(title:"删除告警规则？",details:"此操作不可撤销。"){
                _=try await sysPath("POST","alert/del",api,["id":id]);changed();dismiss()
            }}
        }
    }.navigationTitle("规则").sysActions($pending)}
}


private struct SysAlertNotifications:View {
    let api:PanelAPI
    @State var rules:SysObject?
    @State var err:String?
    @State var gen=0
    let channels: [(String, MonoIcon)] = [("邮件通知（SMTP）",.mail),("企业微信",.message),("钉钉",.bell),("飞书",.send),("Bark",.bell)]
    var body:some View{List{
        Section{ForEach(channels.indices,id:\.self){i in Label(channels[i].0,image: channels[i].1.asset)}} header:{Text("通知方式")} footer:{Text("与上游移动客户端一致，这些通道的编辑和测试须在 1Panel 网页面板进行。")}
        Section("现有配置"){if let err{SysNotice(message:err){gen+=1}}
            else if let rules{SysFacts(obj:rules,keys:[("type","方式"),("title","名称"),("status","状态"),("createdAt","创建时间")]);if rules.isEmpty{Text("当前未返回配置").foregroundStyle(.secondary)}}
            else{ProgressView()}
        }
    }.navigationTitle("通知配置").task(id:gen){do{rules=try sysObj(await sysPath("POST","alert/config/info",api,[:]));rules?.removeValue(forKey:"config");err=nil}catch{if !Task.isCancelled{err=error.localizedDescription}}}}
}
