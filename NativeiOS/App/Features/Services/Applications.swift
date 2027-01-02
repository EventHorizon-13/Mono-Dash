// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import ImageIO
import UIKit

enum AppWire {
    static let root="/api/v2/apps"
    static func search(_ page:Int,_ name:String,installed:Bool,updates:Bool=false,tag:String="")->SvcData{
        var b:SvcData=["page":page,"pageSize":30,"tags":tag.isEmpty ? []:[tag],"name":name]
        if installed{b["update"]=updates;b["sync"]=true}else{b["resource"]="all";b["showCurrentArch"]=false};return b
    }
    static func fields(_ schema:[SvcData], existing:Bool=false)->[SvcField]{
        schema.compactMap{ f in
            if existing && f["edit"] as? Bool==false{return nil}
            let k=SvcValues.first(f,["envKey","key"]);guard !k.isEmpty else{return nil};let id="p:"+k
            let name=SvcValues.first(f,["labelZh","labelEn","label","envKey","key"])
            let opts=(f["values"] as? [SvcData] ?? []).map{(SvcValues.first($0,["label","value"]),SvcValues.text($0["value"]))}
            let t=SvcValues.text(f["type"]).lowercased(), original=f[existing ? "value":"default"]
            let kind:SvcFieldKind, initial:String
            if t=="bool" || t=="boolean" || t=="switch"{kind = .toggle;initial = (original as? Bool == true || original as? String=="true") ? "true":"false"}
            else{initial=SvcValues.text(original); if !opts.isEmpty && f["multiple"] as? Bool != true {kind = .choices(opts)}
                else if t=="password" || k.lowercased().contains("password") || k.lowercased().contains("secret"){kind = .secret}
                else if t=="number"{kind = .number}else{kind = .text}}
            return SvcField(id,name,kind,initial,f["required"] as? Bool==true)
        }
    }
    static func params(_ v:SvcData,schema:[SvcData],existing:Bool=false)->SvcData{
        var out=SvcData()
        for f in schema {let k=SvcValues.first(f,["key","envKey"]);guard !k.isEmpty else{continue}
            if let val=v["p:"+k]{ if f["multiple"] as? Bool==true,let s=val as? String{out[k]=s.split(separator:",").map{$0.trimmingCharacters(in:.whitespaces)}}else{out[k]=val} }
            else if let a=f[existing ? "value":"default"]{out[k]=a}
        };return out
    }
    static func installedOp(_ r:SvcData,_ op:String)->SvcData{
        ["installId":SvcValues.int(r["id"]),"detailId":SvcValues.int(r["appDetailID"]),"operate":op,"favorite":op=="favorite" ? !(r["favorite"] as? Bool ?? false):false]
    }
}
struct AppsHome:View{
    let api:PanelAPI
    @State private var category=0
    @State private var tag=""
    @State private var dockerWarning:String?
    init(api: PanelAPI, installed: Bool = false) {
        self.api = api
        _category = State(initialValue: installed ? 1 : 0)
    }
    var body: some View {
        let installed = category != 0
        let filters = VStack(spacing: 12) {
            Picker("分类", selection: $category) {
                Text("商店").tag(0)
                Text("已安装").tag(1)
                Text("可更新").tag(2)
            }.pickerStyle(.segmented)
            if !tag.isEmpty {
                Button { tag = "" } label: {
                    Label(tag, systemImage: "xmark.circle.fill").font(.subheadline)
                }.buttonStyle(.borderless).accessibilityHint("清除筛选")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if installed, let dockerWarning {
                NavigationLink { ContainersHome(api: api) } label: {
                    Label(dockerWarning, systemImage: "exclamationmark.triangle").font(.footnote)
                        .foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.borderless)
            }
        }
        SvcPaged(String(localized: "应用商店"), api, AppWire.root + (installed ? "/installed/search" : "/search"),
                 headline: ["appName","name","key"], filters: AnyView(filters), catalog: true,
                 row: { r in AnyView(CatalogRow(api: api, item: r, installed: installed)) },
                 body: { p, s in AppWire.search(p, s, installed: installed, updates: category == 2, tag: tag) }) { r in
            if installed { AppInstanceView(api: api, r: r) }
            else { StoreDetails(api: api, key: SvcValues.text(r["key"])) }
        }
        .id("\(category):\(tag)")
        .task(id:category){if let raw=try? await api.request("GET","/api/v2/containers/docker/status"),let d=raw as? SvcData,let exists=d["isExist"] as? Bool,let active=d["isActive"] as? Bool{dockerWarning = !exists ? "未安装 Docker，前往容器管理":!active ? "Docker 尚未运行，前往容器管理":nil}}
        .toolbar{ToolbarItem(placement:.topBarTrailing){Menu{
            NavigationLink("筛选标签"){SvcFetch(load:{try await api.request("GET",AppWire.root+"/tags")}){v in List{Button("全部"){tag=""};ForEach(Array(SvcValues.rows(v).enumerated()),id:\.offset){_,r in Button(SvcValues.first(r,["name","key"])){tag=SvcValues.text(r["key"])}}}}.navigationTitle("应用标签")}
            NavigationLink("商店设置"){StoreSettings(api:api)}
        }label:{Image(systemName:"ellipsis").accessibilityLabel("更多")}}}
    }
}
struct StoreDetails:View{
    let api:PanelAPI,key:String
    var body:some View{SvcFetch(load:{try await api.request("GET",AppWire.root+"/"+SvcValues.path(key))}){v in
        let r=v as? SvcData ?? [:], name=SvcValues.first(r,["name","key"])
        List{Section{SvcFacts(r,[("shortDescZh","简介"),("type","类型"),("resource","来源"),("architectures","架构"),("memoryRequired","最低内存"),("description","描述")]);forLinks(r)}
            Section("可安装版本"){ForEach(r["versions"] as? [String] ?? [],id:\.self){version in NavigationLink(version){AppInstallPage(api:api,name:name,appID:SvcValues.int(r["id"]),version:version)}}}
            if let t=r["readMe"] as? String,!t.isEmpty {NavigationLink("应用说明"){SvcText(title:name,value:t)}}
        }.navigationTitle(name)
    }}
    @ViewBuilder private func forLinks(_ d:SvcData)->some View{ForEach(["website","document","github"],id:\.self){k in if let u=URL(string:SvcValues.text(d[k])),["http","https"].contains(u.scheme ?? ""){Link(k=="website" ? "官方网站":(k=="document" ? "文档":"GitHub"),destination:u)}}}
}
struct AppInstallPage:View{
    let api:PanelAPI,name:String,appID:Int,version:String
    var body:some View{SvcFetch(load:{var d=try await api.request("GET",AppWire.root+"/detail/\(appID)/\(SvcValues.path(version))/app") as? SvcData ?? [:]
        d["deviceLimit"]=try? await api.request("GET","/api/v2/containers/limit");d["defaults"]=try? await api.request("GET","/api/v2/core/settings/apps/store/config");return d}){v in
        let cfg=v as? SvcData ?? [:],schema=(cfg["params"] as? SvcData)?["formFields"] as? [SvcData] ?? []
        SvcJobEditor(api,"安装 \(name)",[SvcField("name","实例名称",.text,name,true)]+AppWire.fields(schema)+[
            SvcField("containerName","容器名称"),SvcField("allowPort","对外开放端口",.toggle,(cfg["defaults"] as? SvcData)?["installAllowPort"] as? String=="Enable" ? "true":"false"),SvcField("pullImage","拉取镜像",.toggle,"true"),SvcField("specifyIP","绑定地址"),SvcField("cpuQuota","CPU 限额",.number,"0"),SvcField("memoryLimit","内存上限 (MB)",.number,"0"),SvcField("restartPolicy","重启策略",.choice(["always","unless-stopped","on-failure","no"]),"always"),SvcField("editCompose","使用下面的 Compose",.toggle),SvcField("dockerCompose","Compose",.longText,SvcValues.text(cfg["dockerCompose"]))
        ],confirm:"将在当前节点安装 \(name) \(version)。"){ vals,job in
            let limit=cfg["deviceLimit"] as? SvcData ?? [:],c=SvcValues.int(vals["cpuQuota"]),m=SvcValues.int(vals["memoryLimit"])
            guard c>=0,m>=0 else{throw SvcProblem("资源上限不能为负数。")};if !limit.isEmpty{guard c<=SvcValues.int(limit["cpu"]),m<=SvcValues.int(limit["memory"])/1_048_576 else{throw SvcProblem("CPU 或内存上限超出当前主机容量。")}}
            var b=vals.filter{!$0.key.hasPrefix("p:")};b["appDetailId"]=SvcValues.int(cfg["id"]);b["params"]=AppWire.params(vals,schema:schema);b["version"]=version;b["taskID"]=job;b["advanced"]=true;b["memoryUnit"]="M";b["gpuConfig"]=false;b["pushNode"]=false;b["nodes"]=[String]();b["appID"]=""
            _=try await api.request("POST",AppWire.root+"/install",body:b)
        }
    }}
}
struct AppInstanceView:View{
    let api:PanelAPI,r:SvcData
    private var id:Int{SvcValues.int(r["id"])}
    private var name:String{SvcValues.text(r["name"])}
    var body:some View{
        List{
            instance
            controls
            Section{NavigationLink("卸载应用"){uninstallEditor}}
        }.navigationTitle(SvcValues.first(r,["name","appName"]))
    }
    private var instance:some View{
        Section("实例"){
            SvcFacts(r,[("name","名称"),("appName","应用"),("version","版本"),("status","状态"),("message","说明"),("serviceName","服务"),("container","容器"),("httpPort","HTTP"),("httpsPort","HTTPS"),("path","路径")])
            NavigationLink("备份与恢复"){ServiceBackups(api:api,type:"app",name:name,detail:name)}
            let container=SvcValues.first(r,["container","serviceName","name"])
            if !container.isEmpty {
                NavigationLink("终端"){OpExec(api:api,id:container)}
                NavigationLink("运行日志"){OpDockerLog(api:api,name:container,composePath:nil)}
            }
            if let path=r["path"] as? String,path.hasPrefix("/"){
                NavigationLink("打开安装目录"){FilesHome(api:api,initialPath:path)}
            }
            NavigationLink("安装日志"){installLog}
            NavigationLink("运行信息"){installInfo}
            NavigationLink("配置参数"){AppParameters(api:api,id:id)}
            NavigationLink("修改端口"){portEditor}
            NavigationLink("版本与更新"){AppVersions(api:api,r:r)}
        }
    }
    private var installLog:some View{
        SvcFetch(load:{try await SvcCompatibility.fileLog(api,type:"task",id:0,extra:["taskType":"App","taskOperate":"TaskInstall","resourceID":id])}){v in
            let data=v as? SvcData ?? [:]
            SvcText(title:"安装日志",value:(data["lines"] as? [String] ?? []).joined(separator:"\n"))
        }
    }
    private var installInfo:some View{
        SvcFetch(load:{try await api.request("GET",AppWire.root+"/installed/info/\(id)")}){v in
            List{
                SvcFacts(v as? SvcData ?? [:],[("name","名称"),("version","版本"),("status","状态"),("container","容器"),("httpPort","HTTP"),("HttpPort","HTTP"),("composePath","Compose 路径"),("message","消息"),("appKey","应用标识")])
            }
        }.navigationTitle("运行信息")
    }
    private var portEditor:some View{
        SvcEditor("修改端口",[SvcField("port","端口",.number,SvcValues.text(r["httpPort"]),true)]){v in
            guard let port=v["port"] as? Int,(1...65535).contains(port) else{throw SvcProblem("端口应在 1–65535 之间。")}
            _=try await api.request("POST",AppWire.root+"/installed/port/change",body:["port":port,"key":SvcValues.text(r["appKey"]),"name":name])
        }
    }
    private var controls:some View{
        Section("管理"){
            ForEach(["start","stop","restart","reload","rebuild","favorite"],id:\.self){op in
                let label=["start":"启动","stop":"停止","restart":"重启","reload":"重载","rebuild":"重建容器","favorite":(r["favorite"] as? Bool==true ? "取消收藏":"收藏")][op] ?? op
                SvcAction(label,detail:name,destructive:["stop","rebuild"].contains(op)){
                    _=try await api.request("POST",AppWire.root+"/installed/op",body:AppWire.installedOp(r,op))
                }
            }
        }
    }
    private var uninstallEditor:some View{
        let fields=[SvcField("deleteDB","同时删除数据库",.toggle),SvcField("deleteBackup","删除备份",.toggle),SvcField("deleteImage","删除镜像",.toggle),SvcField("forceDelete","强制卸载",.toggle)]
        return SvcJobEditor(api,"卸载应用",fields,confirm:"将卸载此应用。已选择删除的数据不可恢复。"){v,job in
            var b=v
            b["operate"]="delete";b["installId"]=id;b["detailId"]=SvcValues.int(r["appDetailID"]);b["taskID"]=job
            _=try await api.request("POST",AppWire.root+"/installed/op",body:b)
        }
    }
}
struct AppParameters:View{
    let api:PanelAPI,id:Int
    var body:some View{SvcFetch(load:{var r=try await api.request("GET",AppWire.root+"/installed/params/\(id)") as? SvcData ?? [:];r["deviceLimit"]=try? await api.request("GET","/api/v2/containers/limit");return r}){v in
        let d=v as? SvcData ?? [:],s=d["params"] as? [SvcData] ?? []
        SvcEditor("参数设置",AppWire.fields(s,existing:true)+[
            SvcField("containerName","容器名",.text,SvcValues.text(d["containerName"])),SvcField("allowPort","开放端口",.toggle,d["allowPort"] as? Bool == true ? "true":"false"),SvcField("restartPolicy","重启策略",.choice(["always","unless-stopped","on-failure","no"]),SvcValues.first(d,["restartPolicy"]).isEmpty ? "always":SvcValues.text(d["restartPolicy"])),SvcField("cpuQuota","CPU 限额（0 为不限制）",.number,String(SvcValues.int(d["cpuQuota"]))),SvcField("memoryLimit","内存上限 MB（0 为不限制）",.number,String(SvcValues.int(d["memoryLimit"]))),SvcField("specifyIP","绑定地址",.text,SvcValues.text(d["specifyIP"])),SvcField("editCompose","使用自定义 Compose",.toggle,d["editCompose"] as? Bool==true ? "true":"false"),SvcField("dockerCompose","Compose",.longText,SvcValues.text(d["dockerCompose"]))],confirm:"更改设置可能导致容器重建。"){values in
            let c=SvcValues.int(values["cpuQuota"]),m=SvcValues.int(values["memoryLimit"]),limit=d["deviceLimit"] as? SvcData ?? [:];guard c>=0,m>=0 else{throw SvcProblem("资源上限不能为负数。")};if !limit.isEmpty{guard c<=SvcValues.int(limit["cpu"]),m<=SvcValues.int(limit["memory"])/1_048_576 else{throw SvcProblem("CPU 或内存上限超出主机容量。")}}
            var b=values.filter{!$0.key.hasPrefix("p:")};b["memoryUnit"]="MB";b["webUI"]=SvcValues.text(d["webUI"]);b["advanced"]=true;b["installId"]=id;b["params"]=AppWire.params(values,schema:s,existing:true)
            _=try await api.request("POST",AppWire.root+"/installed/params/update",body:b)
        }
    }}
}
struct AppVersions:View{
    let api:PanelAPI,r:SvcData
    var body:some View{SvcFetch(load:{try await api.request("POST",AppWire.root+"/installed/update/versions",body:["appInstallID":SvcValues.int(r["id"])])}){value in
        let versions=SvcValues.rows(value)
        List{SvcAction("忽略此应用的所有更新",detail:"可从商店设置恢复提示。"){_=try await api.request("POST",AppWire.root+"/installed/ignore",body:["scope":"all","appID":SvcValues.int(r["appID"]),"appDetailID":SvcValues.int(r["appDetailID"])])};if versions.isEmpty{Text("没有可升级版本")}; ForEach(versions.indices,id:\.self){i in let v=versions[i],ver=SvcValues.text(v["version"])
            Section(ver){
                NavigationLink("更新至 "+ver){SvcFetch(load:{let raw=try await api.request("POST",AppWire.root+"/installed/update/versions",body:["appInstallID":SvcValues.int(r["id"]),"updateVersion":ver]);guard let match=SvcValues.rows(raw).first(where:{SvcValues.text($0["version"])==ver}) else{throw SvcProblem("该版本已不再可用。")};return match}){raw in
                    let d=raw as? SvcData ?? [:];SvcJobEditor(api,"升级到 "+ver,[SvcField("backup","升级前备份",.toggle,"true"),SvcField("pullImage","拉取镜像",.toggle,"true"),SvcField("dockerCompose","Compose 配置",.longText,SvcValues.text(d["dockerCompose"]))],confirm:"即将变更容器，服务可能中断。"){val,job in var payload=val;payload["installId"]=SvcValues.int(r["id"]);payload["detailId"]=SvcValues.int(d["detailId"]);payload["taskID"]=job;payload["version"]=ver;payload["operate"]="upgrade";_=try await api.request("POST",AppWire.root+"/installed/op",body:payload)}
                }}
                SvcAction("忽略此版本"){_=try await api.request("POST",AppWire.root+"/installed/ignore",body:["appID":SvcValues.int(r["appID"]),"appDetailID":SvcValues.int(v["detailId"]),"scope":"version"])}
            }}
        }.navigationTitle("更新")
    }}
}
struct StoreSettings:View{
    let api:PanelAPI
    private let settings=[("卸载时删除镜像","uninstallDeleteImage","UninstallDeleteImage"),("升级前备份","upgradeBackup","UpgradeBackup"),("卸载时删除备份","uninstallDeleteBackup","UninstallDeleteBackup"),("安装时开放端口","installAllowPort","InstallAllowPort")]
    var body:some View{SvcFetch(load:{try await api.request("GET","/api/v2/core/settings/apps/store/config")}){v in let r=v as? SvcData ?? [:]
        List{Section("默认选项"){ForEach(settings.indices,id:\.self){i in let (title,key,scope)=settings[i],enabled=(r[key] as? String=="Enable")
            NavigationLink{SvcEditor(title,[SvcField("enabled",title,.toggle,enabled ? "true":"false")]){b in _=try await api.request("POST","/api/v2/core/settings/apps/store/update",body:["scope":scope,"status":b["enabled"] as? Bool==true ? "Enable":"Disable"])}}label:{LabeledContent(title,value:enabled ? "开":"关")}
        }}
            Section("同步"){ForEach(["remote","local"],id:\.self){s in let title=s=="remote" ? "同步远程商店":"同步本地商店";NavigationLink(title){SvcJobEditor(api,title,[],confirm:"同步将更新服务器上的应用目录。"){_,job in _=try await api.request("POST",AppWire.root+"/sync/"+s,body:["taskID":job])}}}}
            NavigationLink("管理忽略列表"){SvcFetch(load:{try await api.request("GET",AppWire.root+"/ignored/detail")}){v in List{ForEach(Array(SvcValues.rows(v).enumerated()),id:\.offset){_,row in SvcAction("恢复 "+SvcValues.first(row,["name","version","ID"])){_=try await api.request("POST",AppWire.root+"/ignored/cancel",body:["id":SvcValues.int(row["ID"])])}}}}}
        }.navigationTitle("商店设置")
    }}
}

private struct CatalogRow: View {
    let api: PanelAPI
    let item: SvcData
    let installed: Bool
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var size

    private var status: (String, Color) {
        let value = SvcValues.text(item["status"])
        switch value.lowercased() {
        case "running","started","normal","healthy": return (String(localized: "运行中"), .monitorJade)
        case "paused": return (String(localized: "已暂停"), .secondary)
        case "stopped","exited","stop": return (String(localized: "已停止"), .secondary)
        case "error","failed","unhealthy","abnormal": return (String(localized: "异常"), .red)
        case "restarting": return (String(localized: "重启中"), .monitorOchre)
        case "starting": return (String(localized: "正在启动"), .monitorBlue)
        default: return (value, .secondary)
        }
    }

    var body: some View {
        let app = SvcValues.first(item, ["appName","name","key","appKey"])
        let instance = SvcValues.text(item["name"])
        HStack(alignment: .center, spacing: 14) {
            ServiceAppIcon(api: api, r: item)
            VStack(alignment: .leading, spacing: 4) {
                Text(app).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    .lineLimit(size.isAccessibilitySize ? nil : 2)
                if installed {
                    let info = [instance != app ? instance : "", SvcValues.text(item["version"])]
                        .filter { !$0.isEmpty }.joined(separator: " · ")
                    if !info.isEmpty { Text(info).font(.footnote).foregroundStyle(.secondary) }
                    if !status.0.isEmpty {
                        Text(status.0).foregroundStyle(status.1).font(.footnote)
                    }
                } else {
                    let summary = AppSummary.description(item, chinese: locale.identifier.hasPrefix("zh"))
                    if !summary.isEmpty {
                        Text(summary).font(.footnote).foregroundStyle(.secondary)
                            .lineLimit(size.isAccessibilitySize ? nil : 2)
                    }
                }
            }
        }
        .padding(.vertical, 7)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 66 }
        .accessibilityElement(children: .combine)
    }
}

/// Use panel artwork first. Missing icons get a recognizable symbol or an initial.
private struct ServiceAppIcon: View {
    let api: PanelAPI
    let r: SvcData
    @State private var icon: UIImage?
    private var key: String { SvcValues.first(r, ["key","appKey","appName","name"]) }
    private var inline: String { (r["icon"] as? String) ?? (r["appIcon"] as? String) ?? "" }
    private var identity: String { "\(api.server.id):\(key):\(inline.hashValue)" }
    private var style: (String?, Color) {
        let id = (key + " " + SvcValues.first(r, ["appName","name","type"])).lowercased()
        func has(_ parts: [String]) -> Bool { parts.contains { id.contains($0) } }
        if has(["redis","memcached","valkey"]) { return ("square.stack.3d.up.fill", .monitorOchre) }
        if has(["mysql","postgres","sqlite","mariadb","mongodb","database"]) { return ("cylinder.fill", .monitorViolet) }
        if has(["maxkb","wiki","bookstack","outline"]) { return ("book.fill", .monitorJade) }
        if has(["openresty","nginx","caddy","apache","traefik"]) { return ("globe", .monitorBlue) }
        if has(["gateway","网关","proxy"]) { return ("arrow.triangle.branch", .monitorViolet) }
        if has(["deepseek","ollama","openai","llm","dify","chat","agent"]) { return ("sparkles", .monitorViolet) }
        if has(["cloud","drive","s3","minio","alist","openlist"]) { return ("cloud.fill", .monitorBlue) }
        if has(["grafana","monitor","prometheus"]) { return ("chart.bar.fill", .monitorOchre) }
        if has(["git","code"]) { return ("chevron.left.forwardslash.chevron.right", .monitorJade) }
        let colors: [Color] = [.monitorBlue, .monitorViolet, .monitorJade, .monitorOchre]
        let n = key.utf8.reduce(0) { ($0 * 31 + Int($1)) % 997 }
        return (nil, colors[n % colors.count])
    }

    var body: some View {
        let (symbol, color) = style
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        ZStack {
            shape.fill(icon == nil ? color.opacity(0.13) : Color(uiColor: .secondarySystemBackground))
            if let icon {
                Image(uiImage: icon).resizable().scaledToFit().padding(4)
            } else if let symbol {
                Image(systemName: symbol).font(.system(size: 24, weight: .medium)).foregroundStyle(color)
            } else {
                Text(String(key.prefix(1)).uppercased()).font(.title2.weight(.semibold)).foregroundStyle(color)
            }
        }
        .frame(width: 52, height: 52).clipShape(shape)
        .overlay { shape.strokeBorder(Color.primary.opacity(0.055), lineWidth: 0.5) }
        .accessibilityHidden(true)
        .task(id: identity) {
            icon = nil
            if let image = Self.decodeInline(inline) {
                icon = image
                return
            }
            guard !key.isEmpty, !Task.isCancelled,
                  var req = try? api.signedRequest("GET", AppWire.root + "/icon/" + SvcValues.path(key)) else { return }
            req.setValue("image/*, application/json;q=0.8", forHTTPHeaderField: "Accept")
            guard let (data, response) = try? await api.session.data(for: req),
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  data.count <= 2_800_000, !Task.isCancelled else { return }
            if let image = Self.thumbnail(data) {
                icon = image
            } else if let envelope = try? JSONSerialization.jsonObject(with: data) as? SvcData,
                      let payload = envelope["data"] as? String {
                icon = Self.decodeInline(payload)
            } else if let raw = String(data: data, encoding: .utf8) {
                icon = Self.decodeInline(raw)
            }
        }
    }

    private static func decodeInline(_ value: String) -> UIImage? {
        guard !value.isEmpty, value.utf8.count < 2_800_000 else { return nil }
        let payload = value.hasPrefix("data:") ? String(value.split(separator: ",", maxSplits: 1).last ?? "") : value
        guard let data = Data(base64Encoded: payload.filter { !$0.isWhitespace }) else { return nil }
        return thumbnail(data)
    }

    private static func thumbnail(_ data: Data) -> UIImage? {
        guard data.count <= 2_000_000, !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceThumbnailMaxPixelSize: 156,
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}
