// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

enum RuntimeWire {
    static let root="/api/v2/runtimes", types=["php","node","java","go","python","dotnet"]
    static func pairs(_ lines:String,keys:[String],sep:String="=")throws->[SvcData]{
        try SvcValues.lines(lines).map{s in guard let range=s.range(of:sep) else{throw SvcProblem("格式无效：\(s)。应使用 \(sep) 分隔。")};let left=String(s[..<range.lowerBound]).trimmingCharacters(in:.whitespaces),right=String(s[range.upperBound...]).trimmingCharacters(in:.whitespaces);guard !left.isEmpty else{throw SvcProblem("缺少名称。")};return [keys[0]:left,keys[1]:right]}
    }
    static func display(_ value:Any?,keys:[String],sep:String="=")->String{(value as? [SvcData] ?? []).map{d in keys.map{SvcValues.text(d[$0])}.joined(separator:sep)}.joined(separator:"\n")}
    static func ports(_ lines:String)throws->[SvcData]{
        var hosts=Set<Int>(),containers=Set<Int>();return try SvcValues.lines(lines).map{l in let a=l.split(separator:"|",omittingEmptySubsequences:false).map{String($0).trimmingCharacters(in:.whitespaces)};guard a.count==3,let h=Int(a[0]),let c=Int(a[1]),(1...65535).contains(h),(1...65535).contains(c) else{throw SvcProblem("端口格式应为 主机端口|容器端口|绑定地址，且端口为 1–65535。")};guard hosts.insert(h).inserted,containers.insert(c).inserted else{throw SvcProblem("同一端口不能映射两次。")};return ["hostPort":h,"containerPort":c,"hostIP":a[2].isEmpty ? "127.0.0.1":a[2]]}
    }
}
struct RuntimeHome:View{
    let api:PanelAPI
    @State private var filter=""
    var body:some View{SvcPaged("运行环境",api,RuntimeWire.root+"/search",headline:["name"],sub:["type","version","status"],body:{p,n in ["page":p,"pageSize":30,"type":filter,"name":n]}){r in RuntimeDetailPage(api:api,id:SvcValues.int(r["id"]))}.id(filter)
        .toolbar{ToolbarItem(placement:.topBarTrailing){Menu{Picker("筛选",selection:$filter){Text("全部类型").tag("");ForEach(RuntimeWire.types,id:\.self){Text($0.uppercased()).tag($0)}}
            Section("创建运行环境"){ForEach(RuntimeWire.types,id:\.self){t in NavigationLink(t.uppercased()){RuntimeCatalogue(api:api,type:t)}}}
            NavigationLink("同步状态"){List{SvcAction("同步运行环境"){_=try await api.request("POST",RuntimeWire.root+"/sync",body:[:])}}.navigationTitle("同步")}
        }label:{Image(systemName:"ellipsis.circle")}}}}
}
struct RuntimeCatalogue:View{
    let api:PanelAPI,type:String
    var body:some View{SvcPaged("选择环境模板",api,AppWire.root+"/search",headline:["name","key"],sub:["shortDescZh"],body:{p,q in var b=AppWire.search(p,q,installed:false);b["type"]=type;return b}){r in
        SvcFetch(load:{try await api.request("GET",AppWire.root+"/"+SvcValues.path(SvcValues.text(r["key"])))}){v in let d=v as? SvcData ?? [:]
            List{ForEach(d["versions"] as? [String] ?? [],id:\.self){ver in NavigationLink(ver){RuntimeEditor(api:api,type:type,appID:SvcValues.int(d["id"]),version:ver,existing:[:])}}}.navigationTitle("选择版本")
        }
    }}
}
struct RuntimeDetailPage:View{
    let api:PanelAPI,id:Int
    var body:some View{SvcFetch(load:{try await api.request("GET",RuntimeWire.root+"/\(id)")}){v in let d=v as? SvcData ?? [:],t=SvcValues.text(d["type"]),n=SvcValues.first(d,["container","containerName"])
        List{Section{SvcFacts(d,[("name","实例名称"),("type","类型"),("version","版本"),("image","镜像"),("codeDir","项目位置"),("path","运行目录"),("port","端口"),("status","状态"),("message","说明"),("remark","备注"),("updatedAt","更新于")])}
            Section("配置"){if let project=d["codeDir"] as? String,project.hasPrefix("/"){NavigationLink("打开项目目录"){FilesHome(api:api,initialPath:project)}};if let config=d["path"] as? String,config.hasPrefix("/"){NavigationLink("打开配置目录"){FilesHome(api:api,initialPath:config)}};NavigationLink("编辑环境"){RuntimeEditor(api:api,type:t,appID:SvcValues.int(d["appID"]),version:SvcValues.text(d["version"]),existing:d)};NavigationLink("选择其他运行环境版本"){RuntimeEditVersions(api:api,existing:d)}
                if t=="node",!SvcValues.text(d["codeDir"]).isEmpty {NavigationLink("项目脚本"){NodeScripts(api:api,path:SvcValues.text(d["codeDir"]))}}
                if t=="php"{NavigationLink("PHP 扩展组"){PHPExtensionGroups(api:api)}}
            }
            Section("管理"){ForEach(["up","down","restart"],id:\.self){op in SvcAction(["up":"启动","down":"停止","restart":"重启"][op] ?? op,detail:SvcValues.text(d["name"]),destructive:op=="down"){_=try await api.request("POST",RuntimeWire.root+"/operate",body:["ID":id,"operate":op])}}
                if !n.isEmpty{NavigationLink("容器终端"){OpExec(api:api,id:n)};NavigationLink("容器日志"){OpDockerLog(api:api,name:n,composePath:nil)}}
                NavigationLink("构建日志"){SvcFetch(load:{try await SvcCompatibility.fileLog(api,type:t,id:id,latest:false)}){v in let d=v as? SvcData ?? [:];SvcText(title:"构建日志",value:(d["lines"] as? [String] ?? []).joined(separator:"\n"))}}
                SvcAction("删除运行环境",detail:"将移除「\(SvcValues.text(d["name"]))」。",destructive:true){_=try await api.request("POST",RuntimeWire.root+"/del",body:["id":id,"forceDelete":false])}
            }
        }.navigationTitle(SvcValues.text(d["name"]))
    }}
}
struct RuntimeEditVersions:View{
    let api:PanelAPI,existing:SvcData
    var body:some View{SvcFetch(load:{
        let id=SvcValues.int(existing["appID"]),type=SvcValues.text(existing["type"])
        let raw=try await api.request("POST",AppWire.root+"/search",body:["page":1,"pageSize":100,"type":type,"tags":[String](),"name":"","resource":"all","showCurrentArch":false])
        guard let app=SvcValues.rows(raw).first(where:{SvcValues.int($0["id"])==id}),!SvcValues.text(app["key"]).isEmpty else{throw SvcProblem("商店中找不到当前实例的原模板。")}
        return try await api.request("GET",AppWire.root+"/"+SvcValues.path(SvcValues.text(app["key"])))
    }){v in let data=v as? SvcData ?? [:],versions=data["versions"] as? [String] ?? []
        List{if versions.isEmpty{ContentUnavailableView("没有可选版本",systemImage:"tray")}
            ForEach(versions,id:\.self){version in NavigationLink{RuntimeEditor(api:api,type:SvcValues.text(existing["type"]),appID:SvcValues.int(existing["appID"]),version:version,existing:existing)}label:{if version==SvcValues.text(existing["version"]){LabeledContent(version,value:"当前版本")}else{Text(version)}}}
        }.navigationTitle("选择版本")
    }}
}
struct NodeScripts:View{
    let api:PanelAPI,path:String
    var body:some View{SvcFetch(load:{try await api.request("POST",RuntimeWire.root+"/node/package",body:["codeDir":path])}){v in let rows=SvcValues.rows(v);List{ForEach(rows.indices,id:\.self){i in SvcRow(rows[i],headline:["name"],sub:["script"])}}.navigationTitle("项目脚本")}}
}
struct PHPExtensionGroups:View{
    let api:PanelAPI
    var body:some View{SvcFetch(load:{try await api.request("POST",RuntimeWire.root+"/php/extensions/search",body:["page":1,"pageSize":200,"all":true])}){v in let r=SvcValues.rows(v);List{ForEach(r.indices,id:\.self){i in SvcRow(r[i],headline:["name"],sub:["extensions"])}}.navigationTitle("扩展组")}}
}
struct RuntimeEditor:View{
    let api:PanelAPI,type:String,appID:Int,version:String,existing:SvcData
    var body:some View{SvcFetch(load:{try await api.request("GET",AppWire.root+"/detail/\(appID)/\(SvcValues.path(version))/runtime")}){v in
        let cfg=v as? SvcData ?? [:],old=existing["params"] as? SvcData ?? [:],raw=(cfg["params"] as? SvcData)?["formFields"] as? [SvcData] ?? []
        let form=raw.map{d -> SvcData in var f=d;let key=SvcValues.text(f["envKey"]);if let value=old[key]{f["default"]=value};return f}
        SvcEditor(existing.isEmpty ? "创建 \(type.uppercased())":"编辑运行环境",fields(form),confirm:existing.isEmpty ? "将在服务器创建运行环境。":"提交后将重新构建当前环境。"){values in try await save(values,form:form,cfg:cfg)}
    }}
    func fields(_ form:[SvcData])->[SvcField]{
        let special=type=="php" ? ["PHP_EXTENSIONS"]:type=="node" ? ["EXEC_SCRIPT","PACKAGE_MANAGER","CUSTOM_SCRIPT"]:[]
        let standard=form.filter{!Set(special+["CONTAINER_NAME","EXEC_SCRIPT"]).contains(SvcValues.text($0["envKey"]))}
        func p(_ key:String,_ fallback:String="")->String{let raw=(existing["params"] as? SvcData)?[key] ?? form.first{SvcValues.text($0["envKey"])==key}?["default"];let s=SvcValues.text(raw);return s.isEmpty ? fallback:s}
        var f=[SvcField("name","实例名称",.text,SvcValues.text(existing["name"]),true),WebWire.current(existing,"remark","备注"),SvcField("instanceContainer","容器名称（留空时与实例名相同）",.text,SvcValues.first(existing,["containerName","container"]))]+AppWire.fields(standard)
        if type != "php"{f += [SvcField("codeDir","服务器项目目录",.text,SvcValues.text(existing["codeDir"]),true),SvcField("ports","端口映射：主机端口|容器端口|绑定地址（可空）",.longText,RuntimeWire.display(existing["exposedPorts"],keys:["hostPort","containerPort","hostIP"],sep:"|")),SvcField("envs","环境变量：名称=值，每行一项",.longText,RuntimeWire.display(existing["environments"],keys:["key","value"])),SvcField("mounts","挂载：服务器路径|容器路径",.longText,RuntimeWire.display(existing["volumes"],keys:["source","target"],sep:"|")),SvcField("hosts","附加主机：主机名=IP",.longText,RuntimeWire.display(existing["extraHosts"],keys:["hostname","ip"]))]}
        if !["php","node"].contains(type){f.append(SvcField("command","项目启动命令",.text,p("EXEC_SCRIPT")))}
        if type=="php" || type=="node"{f.append(WebWire.current(existing,"source",type=="node" ? "NPM 源":"软件镜像源",.text,type=="node" ? "https://registry.npmjs.org":"https://deb.debian.org"))}
        if type=="php" {
            f.append(SvcField("extensions","PHP 扩展（逗号分隔）",.text,p("PHP_EXTENSIONS")))
            f.append(SvcField("phpLookup","选择扩展预设",.lookup(target:"extensions",load:{_ in
                let raw=try await api.request("POST",RuntimeWire.root+"/php/extensions/search",body:["page":1,"pageSize":200,"all":true]);return SvcValues.rows(raw).map{(SvcValues.text($0["name"]),SvcValues.text($0["extensions"]))}
            })))
        }
        if type=="node" {
            let major=Int(p("NODE_VERSION",version).drop(while:{!$0.isNumber}).prefix(while:\.isNumber)) ?? 0
            f += [SvcField("pkg","包管理器",.choice(major>18 ? ["npm","yarn","pnpm"]:["npm","yarn"]),p("PACKAGE_MANAGER","npm")),
                  SvcField("custom","自定义启动命令",.toggle,p("CUSTOM_SCRIPT")=="1" ? "true":"false"),
                  SvcField("script","启动脚本名称或自定义命令",.text,p("EXEC_SCRIPT")),
                  SvcField("scriptLookup","从项目 package.json 选择脚本",.lookup(target:"script",load:{values in
                      guard let dir=values["codeDir"],dir.hasPrefix("/") else{throw SvcProblem("请先填写有效的服务器项目目录。")}
                      let raw=try await api.request("POST",RuntimeWire.root+"/node/package",body:["codeDir":dir]);return SvcValues.rows(raw).map{let name=SvcValues.text($0["name"]);return(name+" · "+SvcValues.text($0["script"]),name)}
                  }))]
        }
        return f
    }
    func save(_ v:SvcData,form:[SvcData],cfg:SvcData)async throws{
        var params=(existing["params"] as? SvcData ?? [:]).merging(AppWire.params(v,schema:form)){_,n in n}
        let n=SvcValues.text(v["instanceContainer"]),container=n.isEmpty ? SvcValues.text(v["name"]):n
        guard container.range(of:"^[A-Za-z0-9][A-Za-z0-9_.-]*$",options:.regularExpression) != nil else{throw SvcProblem("容器名称只能包含字母、数字、点、下划线和短横线，且不能以符号开头。")}
        params["CONTAINER_NAME"]=container;if params["HOST_IP"]==nil{params["HOST_IP"]="0.0.0.0"}
        if let cmd=v["command"] as? String{if cmd.isEmpty{params.removeValue(forKey:"EXEC_SCRIPT")}else{params["EXEC_SCRIPT"]=cmd}}
        if type=="node"{params["PACKAGE_MANAGER"]=SvcValues.text(v["pkg"]);params["CUSTOM_SCRIPT"]=v["custom"] as? Bool == true ? "1":"0";let script=SvcValues.text(v["script"]);if !script.isEmpty{params["EXEC_SCRIPT"]=script}else{params.removeValue(forKey:"EXEC_SCRIPT")}}
        if type=="php"{params["PHP_EXTENSIONS"]=SvcValues.text(v["extensions"]).split(separator:",").map{$0.trimmingCharacters(in:.whitespaces)}.filter{!$0.isEmpty};params.removeValue(forKey:"HOST_IP");if params["PANEL_APP_PORT_HTTP"]==nil{params["PANEL_APP_PORT_HTTP"]=9000}}
        var b:SvcData=["name":SvcValues.text(v["name"]),"appDetailId":existing.isEmpty ? SvcValues.int(cfg["id"]):SvcValues.int(existing["appDetailID"]),"params":params,"type":type,"resource":"appstore","version":version,"remark":SvcValues.text(v["remark"])]
        let image=SvcValues.text(cfg["image"]);b["image"]=existing.isEmpty ? (image.isEmpty ? (type=="php" ? "1panel-php-fpm:\(version)":""):image+":"+version):SvcValues.text(existing["image"])
        if !existing.isEmpty{b["id"]=existing["id"];b["rebuild"]=true}else{b["install"]=type != "php";b["clean"]=false}
        b["source"]=v["source"];b["codeDir"]=v["codeDir"];b["environments"]=try RuntimeWire.pairs(SvcValues.text(v["envs"]),keys:["key","value"]);b["exposedPorts"]=try RuntimeWire.ports(SvcValues.text(v["ports"]));b["volumes"]=try RuntimeWire.pairs(SvcValues.text(v["mounts"]),keys:["source","target"],sep:"|");b["extraHosts"]=try RuntimeWire.pairs(SvcValues.text(v["hosts"]),keys:["hostname","ip"])
        _=try await api.request("POST",RuntimeWire.root+(existing.isEmpty ? "":"/update"),body:b)
    }
}
