// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

enum WebWire {
    static let base="/api/v2/websites"
    static func groups(_ api:PanelAPI)async throws->[SvcData]{SvcValues.rows(try await api.request("POST","/api/v2/groups/search",body:["type":"website"]))}
    static func options(_ a:[SvcData],title:[String])->[(String,String)]{a.map{(SvcValues.first($0,title),SvcValues.text($0["id"]))}}
    static func current(_ d:SvcData,_ key:String,_ label:String,_ kind:SvcFieldKind = .text,_ fallback:String="")->SvcField{
        if case .toggle=kind{return SvcField(key,label,.toggle,d[key] as? Bool==true ? "true":"false")}
        let s=SvcValues.text(d[key]);return SvcField(key,label,kind,s.isEmpty ? fallback:s)
    }
    static func domain(_ domain:String, _ port:Int,ssl:Bool=false)throws->SvcData{
        guard !domain.isEmpty,!domain.contains("://"),!domain.contains("/"),!domain.contains(where:{$0.isWhitespace}),(1...65535).contains(port) else{throw SvcProblem("请填写域名（不含协议、路径）和 1–65535 的端口。")}
        return ["domain":domain,"host":domain,"port":port,"ssl":ssl]
    }
    static func site(_ data:SvcData,kind:String)throws->SvcData{

        var v:SvcData=["proxy":"","proxyType":"tcp","proxyProtocol":"http://","proxyAddress":"","port":9000,"runtimeID":0,"siteDir":"","IPV6":false,"enableSSL":false,"websiteSSLID":0,"acmeAccountID":0,"enableFtp":false,"createDb":false,"dbName":"","dbUser":"","dbPassword":"","dbHost":"","dbFormat":"utf8mb4","dbType":"mysql","streamPorts":"","udp":false,"name":"","algorithm":"","servers":[SvcData](),"webSiteGroupID":"1"]
        for (k,value) in data{v[k]=value}
        v["appinstall"]=["appId":0,"name":"","appDetailId":0,"params":SvcData(),"version":"","appkey":"","advanced":false,"cpuQuota":0,"memoryLimit":0,"memoryUnit":"MB","containerName":"","allowPort":false,"format":"utf8mb4","collation":""]
        let alias=SvcValues.text(v["alias"]).trimmingCharacters(in:.whitespacesAndNewlines);let gid=SvcValues.int(v["webSiteGroupID"])
        guard !alias.isEmpty,gid>0 else{throw SvcProblem("网站标识与分组不能为空。")};v["alias"]=alias

        v["webSiteGroupId"]=gid;v["webSiteGroupID"]=gid;v["type"]=kind;v["taskID"]=UUID().uuidString;v["runtimeType"]="php";v["proxyType"]=v["proxyType"] ?? "tcp";v["appType"]="installed";v["primaryDomain"]="";v["otherDomains"]="";v["enableSSL"]=v["enableSSL"] ?? false;v["createDb"]=v["createDb"] ?? false;v["enableFtp"]=v["enableFtp"] ?? false
        if v["enableSSL"] as? Bool==true { guard SvcValues.int(v["websiteSSLID"])>0 else{throw SvcProblem("需要选择用于网站的证书。")};v["websiteSSLID"]=SvcValues.int(v["websiteSSLID"]);v["acmeAccountID"]=SvcValues.int(v["acmeAccountID"]) }
        if v["enableFtp"] as? Bool==true { guard !SvcValues.text(v["ftpUser"]).isEmpty,!SvcValues.text(v["ftpPassword"]).isEmpty else{throw SvcProblem("请输入 FTP 账户名和密码。")};v["ftpPassword"]=DBWire.encoded(SvcValues.text(v["ftpPassword"])) }
        if v["createDb"] as? Bool==true { for key in ["dbName","dbUser","dbPassword","dbHost"] where SvcValues.text(v[key]).isEmpty { throw SvcProblem("请补全关联数据库参数。") } }

        if kind=="stream"{v["domains"]=[SvcData]();v["name"]=alias;let specs=SvcValues.lines(SvcValues.text(v.removeValue(forKey:"targets")));guard !specs.isEmpty else{throw SvcProblem("至少填写一个上游服务。")};v["servers"]=specs.map{["server":$0,"weight":1,"maxFails":1,"maxConns":0,"failTimeout":30,"failTimeoutUnit":"s","flag":""] as SvcData}}
        else{let p=SvcValues.int(v.removeValue(forKey:"listen"));let domains=SvcValues.lines(SvcValues.text(v.removeValue(forKey:"domainsText")));guard !domains.isEmpty else{throw SvcProblem("至少填写一个域名。")};v["domains"]=try domains.map{try domain($0,p)};if let id=v["runtimeID"]{v["runtimeID"]=SvcValues.int(id)};if kind=="runtime"{guard SvcValues.int(v["runtimeID"])>0,(1...65535).contains(SvcValues.int(v["port"])) else{throw SvcProblem("请选择运行环境并填写有效端口。")}}}
        return v
    }
}
struct WebsiteHome:View{
    let api:PanelAPI
    @State private var type=""
    @State private var openRestyMissing=false
    var body:some View{
        Group{if openRestyMissing{ContentUnavailableView {Label("尚未安装 OpenResty",image: MonoIcon.box.asset)} description:{Text("需要安装 OpenResty 才能管理网站。")} actions:{NavigationLink("前往安装"){StoreDetails(api:api,key:"openresty")}}.navigationTitle("网站")}
        else{SvcPaged("网站",api,WebWire.base+"/search",headline:["primaryDomain","alias"],sub:["type","status","remark"],image:{ row in
            let secure = SvcValues.text(row["protocol"]).uppercased() == "HTTPS"
            return AnyView(PanelSymbol(name: secure ? .lock : .globe, tint: secure ? .monitorJade : .monitorBlue))
        },body:{p,s in var b:SvcData=["order":"descending","orderBy":"createdAt","page":p,"pageSize":30];if !s.isEmpty{b["name"]=s;b["orderBy"]="favorite"};if !type.isEmpty{b["type"]=type};return b}){r in WebsiteDetail(api:api,id:SvcValues.int(r["id"]))}.id(type)}}
        .task{if let raw=try? await api.request("POST",AppWire.root+"/installed/check",body:["key":"openresty","name":""]),let d=raw as? SvcData,let installed=d["isExist"] as? Bool{openRestyMissing = !installed}}
        .toolbar{ToolbarItem(placement:.topBarTrailing){Menu{Section("新建网站"){ForEach(["static","proxy","runtime","stream"],id:\.self){k in NavigationLink(["static":"静态网站","proxy":"反向代理","runtime":"运行环境网站","stream":"TCP / UDP 转发"][k] ?? k){WebsiteCreator(api:api,kind:k)}}}
            Picker("筛选",selection:$type){Text("全部").tag("");Text("静态").tag("static");Text("代理").tag("proxy");Text("运行环境").tag("runtime");Text("四层转发").tag("stream")}
            NavigationLink("网站分组"){WebsiteGroups(api:api)};NavigationLink("证书管理"){SSLHome(api:api)};NavigationLink("OpenResty"){OpenRestyHome(api:api)}
        }label:{MonoGlyph(.more, size: 21).accessibilityLabel("更多")}}}
    }
}
struct WebsiteCreator:View{
    let api:PanelAPI,kind:String
    var body:some View{SvcFetch(load:{let groups=try await WebWire.groups(api);var row:SvcData=["groups":groups];if kind != "stream",let certs=try? await api.request("POST",WebWire.base+"/ssl/search",body:["page":1,"pageSize":200,"orderBy":"expire_date","order":"ascending"]){row["certs"]=SvcValues.rows(certs)};if kind=="runtime"{row["runtimes"]=SvcValues.rows(try await api.request("POST","/api/v2/runtimes/search",body:["page":1,"pageSize":200,"type":"","status":"Running"]));var services=[SvcData]();for engine in ["mysql","mariadb","postgresql"]{if let raw=try? await api.request("GET",AppWire.root+"/services/"+engine){for var entry in SvcValues.rows(raw){entry["engine"]=engine;services.append(entry)}}};row["dbs"]=services};return row}){v in
        let d=v as? SvcData ?? [:],groups=d["groups"] as? [SvcData] ?? []
        let fields=makeFields(groups:groups,runtimes:d["runtimes"] as? [SvcData] ?? [],certs:d["certs"] as? [SvcData] ?? [],dbs:d["dbs"] as? [SvcData] ?? [])
        SvcEditor("新建网站",fields){v in _=try await api.request("POST",WebWire.base,body:try makeBody(v,d))}
    }}
    func makeBody(_ v:SvcData,_ options:SvcData)throws->SvcData{var input=v
        if input["createDb"] as? Bool==true,let db=(options["dbs"] as? [SvcData])?.first(where:{SvcValues.text($0["engine"])+":"+SvcValues.text($0["value"])==SvcValues.text(input["dbHost"])}){input["dbType"]=SvcValues.text(db["engine"]);input["dbHost"]=SvcValues.text(db["value"])}
        if input["enableSSL"] as? Bool==true,let cert=(options["certs"] as? [SvcData])?.first(where:{SvcValues.int($0["id"])==SvcValues.int(input["websiteSSLID"])}){input["acmeAccountID"]=SvcValues.int(cert["acmeAccountId"])}
        return try WebWire.site(input,kind:kind)
    }
    func makeFields(groups:[SvcData],runtimes:[SvcData],certs:[SvcData],dbs:[SvcData])->[SvcField]{
        let gr=WebWire.options(groups,title:["name"]);var fs=[SvcField("alias","网站标识",.text,"",true),SvcField("webSiteGroupID","网站组",.choices(gr),gr.first?.1 ?? "1",true)]
        if kind=="stream"{fs += [SvcField("streamPorts","监听端口",.text,"",true),SvcField("udp","UDP 转发",.toggle),SvcField("targets","上游（每行一个地址:端口）",.longText,"",true),SvcField("algorithm","负载均衡",.choice(["default","least_conn","ip_hash"]),"default")]}
        else{fs += [SvcField("domainsText","域名（每行一个）",.longText,"",true),SvcField("listen","监听端口",.number,"80",true),SvcField("IPV6","IPv6",.toggle)]
            if kind=="static"{fs.append(SvcField("siteDir","网站目录"))};if kind=="proxy"{fs.append(SvcField("proxy","目标 URL",.text,"http://",true))}
            if kind=="runtime"{let rr=WebWire.options(runtimes,title:["name"]);fs.append(SvcField("runtimeID","运行环境",.choices(rr),rr.first?.1 ?? "",true));fs.append(SvcField("port","应用端口",.number,"9000",true))}
            let cs=WebWire.options(certs,title:["primaryDomain","description"])
            fs += [SvcField("enableSSL","同时启用 HTTPS",.toggle),SvcField("websiteSSLID","证书",.choices(cs),cs.first?.1 ?? "",true,when:"enableSSL")]
            if kind=="static" || kind=="runtime"{fs += [SvcField("enableFtp","创建 FTP 账户",.toggle),SvcField("ftpUser","FTP 用户",.text,"",true,when:"enableFtp"),SvcField("ftpPassword","FTP 密码",.secret,"",true,when:"enableFtp")]}
            if kind=="runtime"{let databaseChoices=dbs.map{(SvcValues.text($0["label"])+" · "+SvcValues.text($0["engine"]),SvcValues.text($0["engine"])+":"+SvcValues.text($0["value"]))}
                fs += [SvcField("proxyType","连接方式",.choice(["tcp","unix"]),"tcp"),SvcField("createDb","创建关联数据库",.toggle),SvcField("dbHost","实例",.choices(databaseChoices),databaseChoices.first?.1 ?? "",true,when:"createDb"),SvcField("dbName","数据库名称",.text,"",true,when:"createDb"),SvcField("dbUser","数据库用户",.text,"",true,when:"createDb"),SvcField("dbPassword","数据库密码",.secret,"",true,when:"createDb"),SvcField("dbFormat","数据库编码",.text,"utf8mb4",true,when:"createDb")]
            }
        };fs.append(SvcField("remark","备注"));return fs
    }
}
struct WebsiteGroups:View{
    let api:PanelAPI
    var body:some View{SvcFetch(load:{try await WebWire.groups(api)}){v in let rows=SvcValues.rows(v)
        List{ForEach(rows.indices,id:\.self){i in let r=rows[i],name=SvcValues.text(r["name"]);NavigationLink(name){List{
            NavigationLink("重命名"){SvcEditor("修改组名",[SvcField("name","组名",.text,name,true)]){v in _=try await api.request("POST","/api/v2/groups/update",body:r.merging(v){_,n in n})}}
            if r["isDefault"] as? Bool != true{SvcAction("删除分组",detail:name,destructive:true){_=try await api.request("POST","/api/v2/groups/del",body:["id":SvcValues.int(r["id"])])}}
        }.navigationTitle(name)}};NavigationLink("新建分组"){SvcEditor("新建分组",[SvcField("name","名称",.text,"",true)]){v in _=try await api.request("POST","/api/v2/groups",body:["name":SvcValues.text(v["name"]),"type":"website","id":0,"isDefault":false])}}}
    }.navigationTitle("网站分组")}
}
struct WebsiteDetail:View{
    let api:PanelAPI,id:Int
    var body:some View{
        SvcFetch(load:{try await api.request("GET",WebWire.base+"/\(id)")}){v in
            let r=v as? SvcData ?? [:]
            List{
                details(r)
                if let path=r["sitePath"] as? String,path.hasPrefix("/"){
                    NavigationLink("打开网站目录"){FilesHome(api:api,initialPath:path)}
                }
                access(r)
                security(r)
                logs
            }.navigationTitle(SvcValues.first(r,["primaryDomain","alias"]))
        }
    }
    private func details(_ r:SvcData)->some View{
        Section{
            SvcFacts(r,[("primaryDomain","主域名"),("alias","标识"),("status","状态"),("type","类型"),("protocol","协议"),("remark","备注"),("siteDir","运行目录")])
            NavigationLink("基本属性"){WebsiteProperties(api:api,id:id,r:r)}
        }
    }
    private func access(_ r:SvcData)->some View {
        Section("访问"){
            NavigationLink("域名与端口"){SiteDomains(api:api,id:id)}.accessibilityIdentifier("website.domains")
            NavigationLink("HTTPS"){SiteHTTPS(api:api,id:id)}
            NavigationLink("目录与权限"){SiteDirectory(api:api,id:id,current:SvcValues.text(r["siteDir"]))}
            NavigationLink("默认文档"){SiteIndex(api:api,id:id)}
            NavigationLink("反向代理"){SiteRules(api:api,id:id,proxy:true)}
            NavigationLink("重定向"){SiteRules(api:api,id:id,proxy:false)}
            NavigationLink("伪静态"){SiteRewrite(api:api,id:id)}
        }
    }
    private func security(_ r:SvcData)->some View{
        Section("安全与配置"){
            NavigationLink("访问控制"){SiteAuth(api:api,id:id)}
            NavigationLink("跨域访问"){SiteOptions(api:api,id:id,kind:"cors")}
            NavigationLink("真实 IP"){SiteOptions(api:api,id:id,kind:"realip")}
            NavigationLink("防盗链"){SiteOptions(api:api,id:id,kind:"leech")}
            NavigationLink("流量限制"){SiteLimits(api:api,id:id)}
            NavigationLink("OpenResty 配置文件"){SiteConfig(api:api,id:id)}
            NavigationLink("关联资源"){WebsiteResources(api:api,id:id,siteType:SvcValues.text(r["type"]))}
        }
    }
    private var logs:some View{
        Section("日志"){
            ForEach(["access.log","error.log"],id:\.self){name in
                NavigationLink(name){SiteLogs(api:api,id:id,file:name)}
            }
        }
    }
}
struct WebsiteProperties:View{
    let api:PanelAPI,id:Int,r:SvcData
    var body:some View{SvcFetch(load:{try await WebWire.groups(api)}){v in
        let groups=SvcValues.rows(v),gr=WebWire.options(groups,title:["name"]),current=SvcValues.text(r["webSiteGroupId"])
        let selected=gr.contains{$0.1==current} ? current:groups.first{($0["isDefault"] as? Bool)==true}.map{SvcValues.text($0["id"])} ?? gr.first?.1 ?? current
        SvcEditor("网站属性",[SvcField("primaryDomain","网站名称",.text,SvcValues.text(r["primaryDomain"]),true),WebWire.current(r,"remark","备注",.longText),WebWire.current(r,"IPV6","IPv6",.toggle),WebWire.current(r,"favorite","收藏",.toggle),SvcField("webSiteGroupId","分组",gr.isEmpty ? .text:.choices(gr),selected,true)]){v in
            var b=v;b["id"]=id;b["alias"]=SvcValues.text(r["alias"]);b["webSiteGroupId"]=SvcValues.int(v["webSiteGroupId"])
            guard !SvcValues.text(b["alias"]).isEmpty,SvcValues.int(b["webSiteGroupId"])>0 else{throw SvcProblem("无法确认原网站标识和分组。")};_=try await api.request("POST",WebWire.base+"/update",body:b)}
    }}
}
struct SiteDomains:View{
    let api:PanelAPI,id:Int
    var body:some View{SvcFetch(load:{try await api.request("GET",WebWire.base+"/domains/\(id)")}){v in let rows=SvcValues.rows(v)
        List{ForEach(rows.indices,id:\.self){i in let r=rows[i],title=SvcValues.text(r["domain"]);NavigationLink{List{SvcFacts(r,[("domain","域名"),("port","端口")])
            SvcAction(r["ssl"] as? Bool==true ? "关闭 HTTPS":"启用 HTTPS",detail:title){_=try await api.request("POST",WebWire.base+"/domains/update",body:["id":SvcValues.int(r["id"]),"ssl":!(r["ssl"] as? Bool ?? false)])}
            SvcAction("删除域名",detail:title,destructive:true){_=try await api.request("POST",WebWire.base+"/domains/del",body:["id":SvcValues.int(r["id"])])}
        }.navigationTitle(title)}label:{SvcRow(r,headline:["domain"],sub:["port"])}}
            NavigationLink("添加域名"){SvcEditor("添加域名",[SvcField("domain","域名（每行一个）",.longText,"",true),SvcField("port","端口",.number,"80",true),SvcField("ssl","HTTPS",.toggle)]){v in let domains=try SvcValues.lines(SvcValues.text(v["domain"])).map{try WebWire.domain($0,SvcValues.int(v["port"]),ssl:v["ssl"] as? Bool ?? false)};guard !domains.isEmpty else{throw SvcProblem("请填写域名。")};_=try await api.request("POST",WebWire.base+"/domains",body:["websiteID":id,"domains":domains,"domainStr":""])}}.accessibilityIdentifier("website.domain.add")
        }.navigationTitle("域名与端口")
    }}
}
struct SiteDirectory:View{
    let api:PanelAPI,id:Int,current:String
    var body:some View{SvcFetch(load:{try await api.request("POST",WebWire.base+"/dir",body:["id":id])}){v in let r=v as? SvcData ?? [:],dirs=r["dirs"] as? [String] ?? []
        List{NavigationLink("运行目录"){SvcEditor("运行目录",[SvcField("siteDir","目录",dirs.isEmpty ? .text:.choice(dirs),dirs.contains(current) ? current:dirs.first ?? "",true)]){v in _=try await api.request("POST",WebWire.base+"/dir/update",body:["id":id,"siteDir":SvcValues.text(v["siteDir"])])}}
            NavigationLink("用户与用户组"){SvcEditor("目录权限",[WebWire.current(r,"user","用户"),SvcField("group","用户组",.text,SvcValues.text(r["userGroup"]),true)]){v in _=try await api.request("POST",WebWire.base+"/dir/permission",body:v.merging(["id":id]){_,n in n})}};SvcFacts(r,[("msg","说明")])
        }.navigationTitle("网站目录")
    }}
}
struct SiteIndex:View{
    let api:PanelAPI,id:Int
    var body:some View{let req:SvcData=["operate":"update","scope":"index","websiteId":id,"params":SvcData()];SvcFetch(load:{try await api.request("POST",WebWire.base+"/config",body:req)}){v in
        let data=v as? SvcData ?? [:];let p=(data["params"] as? [SvcData] ?? []).first{SvcValues.text($0["name"])=="index"};let names=p?["params"] as? [String] ?? []
        SvcEditor("默认文档",[SvcField("lines","文件名（每行一个，按顺序尝试）",.longText,names.joined(separator:"\n"))]){v in let a=SvcValues.lines(SvcValues.text(v["lines"]));var b=req;b["params"]=["index":a.isEmpty ? "":a.joined(separator:"\n")+"\n"];_=try await api.request("POST",WebWire.base+"/config/update",body:b)}
    }}
}
struct SiteConfig:View{
    let api:PanelAPI,id:Int?
    var body:some View{SvcFetch(load:{try await api.request("GET",id.map{WebWire.base+"/\($0)/config/openresty"} ?? "/api/v2/openresty")}){v in
        SvcEditor("OpenResty 配置",[SvcField("content","配置文件",.longText,SvcValues.text((v as? SvcData)?["content"]),true)],confirm:"更改将写入服务器的 OpenResty 配置文件。"){v in var b=v;if let id{b["id"]=id}else{b["backup"]=true};_=try await api.request("POST",id==nil ? "/api/v2/openresty/file":WebWire.base+"/nginx/update",body:b)}
    }}
}
struct SiteLogs:View{
    let api:PanelAPI,id:Int,file:String
    @State private var page=1
    var body:some View{SvcFetch(load:{try await SvcCompatibility.fileLog(api,type:"website",id:id,name:file,page:page,pageSize:200)}){v in let d=v as? SvcData ?? [:],lines=d["lines"] as? [String] ?? []
        List{Section("记录"){if lines.isEmpty{Text("没有记录")};ForEach(lines.indices,id:\.self){Text(lines[$0]).font(.system(.footnote,design:.monospaced)).textSelection(.enabled)}};Section{
            if page>1{Button("上一页"){page-=1}};if page*200 < SvcValues.int(d["totalLines"]) {Button("下一页"){page+=1}}
            ForEach(["enable","disable","delete"],id:\.self){op in SvcAction(op=="enable" ? "启用日志":op=="disable" ? "停用日志":"清空日志",detail:file,destructive:op=="delete"){_=try await SvcCompatibility.tryRoute(api,"POST",WebWire.base+"/log/operate",WebWire.base+"/log",body:["id":id,"operate":op,"logType":file])}}
        }}.navigationTitle(file)
    }.id(page)}
}
