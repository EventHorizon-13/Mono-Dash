// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct SiteHTTPS:View {
    let api:PanelAPI,id:Int
    var body:some View{SvcFetch(load:{let d=try await api.request("GET",WebWire.base+"/\(id)/https") as? SvcData ?? [:];let ssl=try await api.request("POST",WebWire.base+"/ssl/search",body:["page":1,"pageSize":200,"orderBy":"createdAt","order":"descending"]);return ["config":d,"certs":SvcValues.rows(ssl)] as SvcData}){v in
        let out=v as? SvcData ?? [:],d=out["config"] as? SvcData ?? [:],certs=out["certs"] as? [SvcData] ?? [],old=d["SSL"] as? SvcData ?? [:]
        SvcEditor("HTTPS",[WebWire.current(d,"enable","启用 HTTPS",.toggle),SvcField("ssl","证书",.choices([("未选择","0")]+WebWire.options(certs,title:["primaryDomain","domain"])),SvcValues.text(old["id"]).isEmpty ? "0":SvcValues.text(old["id"])),WebWire.current(d,"httpConfig","HTTP 行为",.choice(["HTTPToHTTPS","HTTPAlso","HTTPSOnly"]),"HTTPToHTTPS"),WebWire.current(d,"httpsPort","HTTPS 端口"),WebWire.current(d,"hsts","HSTS",.toggle),WebWire.current(d,"hstsIncludeSubDomains","对子域名启用 HSTS",.toggle),WebWire.current(d,"http3","HTTP/3",.toggle),WebWire.current(d,"algorithm","加密套件"),SvcField("protocols","TLS 协议（空格分隔）",.text,(d["SSLProtocol"] as? [String] ?? ["TLSv1.2","TLSv1.3"]).joined(separator:" "))]){v in
            var b=v; let cid=SvcValues.int(b.removeValue(forKey:"ssl"));guard b["enable"] as? Bool != true || cid>0 else{throw SvcProblem("启用 HTTPS 前请选择证书。")};b["websiteSSLId"]=cid;b["websiteId"]=id;b["type"]="existed";let crt=certs.first{SvcValues.int($0["id"])==cid};b["acmeAccountID"]=SvcValues.int(crt?["acmeAccountId"]);b["importType"]=b["enable"] as? Bool==true ? "paste":"local";b["SSLProtocol"]=SvcValues.text(b.removeValue(forKey:"protocols")).split(separator:" ").map(String.init);for k in ["privateKey","certificate","privateKeyPath","certificatePath"]{b[k]=""};_=try await api.request("POST",WebWire.base+"/\(id)/https",body:b)
        }
    }}
}
struct SiteOptions:View{
    let api:PanelAPI,id:Int,kind:String
    var title:String {kind=="cors" ? "跨域访问":kind=="realip" ? "真实 IP":"防盗链"}
    var body:some View{SvcFetch(load:{if kind=="leech"{return try await api.request("POST",WebWire.base+"/leech",body:["websiteID":id])};return try await api.request("GET",WebWire.base+(kind=="cors" ? "/cors/":"/realip/config/")+"\(id)")}){v in let r=v as? SvcData ?? [:]
        SvcEditor(title,fields(r)){v in var b=v;b["websiteID"]=id;if kind=="leech"{let d=SvcValues.lines(SvcValues.text(b["domains"]));b["serverNames"]=d;b["domains"]=d.joined(separator:"\n")};_=try await api.request("POST",WebWire.base+(kind=="cors" ? "/cors/update":kind=="realip" ? "/realip/config":"/leech/update"),body:b)}
    }}
    func fields(_ r:SvcData)->[SvcField]{
        func f(_ k:String,_ t:String,_ kind:SvcFieldKind = .text)->SvcField{WebWire.current(r,k,t,kind)}
        if kind=="cors"{return [f("cors","启用 CORS",.toggle),f("allowOrigins","允许来源"),f("allowMethods","允许方法"),f("allowHeaders","允许请求头"),f("allowCredentials","允许凭据",.toggle),f("preflight","预检请求",.toggle)]}
        if kind=="realip"{return [f("open","获取真实 IP",.toggle),f("ipFrom","信任代理来源",.longText),f("ipHeader","来源请求头"),f("ipOther","其他请求头")]}
        return [f("enable","启用防盗链",.toggle),f("extends","文件扩展名"),f("return","返回状态码"),SvcField("domains","允许的域名（每行一个）",.longText,(r["serverNames"] as? [String] ?? []).joined(separator:"\n")),f("cache","缓存",.toggle),f("cacheTime","缓存时长",.number),f("cacheUint","时间单位"),f("noneRef","允许空来源",.toggle),f("logEnable","记录日志",.toggle),f("blocked","允许 blocked 来源",.toggle)]
    }
}
struct SiteLimits:View{
    let api:PanelAPI,id:Int
    var body:some View{SvcFetch(load:{try await api.request("POST",WebWire.base+"/config",body:["scope":"limit-conn","websiteId":id])}){v in let d=v as? SvcData ?? [:];let a=(d["params"] as? [SvcData] ?? []);let parsed=limits(a)
        SvcEditor("流量限制",[WebWire.current(d,"enable","启用限制",.toggle),SvcField("server","全站连接数",.number,parsed["perserver"] ?? "50",true),SvcField("ip","单 IP 连接数",.number,parsed["perip"] ?? "5",true),SvcField("rate","单连接限速 (KB/s)",.number,parsed["rate"] ?? "512",true)]){v in
            let s=SvcValues.int(v["server"]),ip=SvcValues.int(v["ip"]),rate=SvcValues.int(v["rate"]);guard min(s,ip,rate)>0 else{throw SvcProblem("限制须大于 0。")};_=try await api.request("POST",WebWire.base+"/config/update",body:["operate":v["enable"] as? Bool==true ? "add":"delete","scope":"limit-conn","websiteId":id,"params":[["limit_conn":"perserver \(s)"],["limit_conn":"perip \(ip)"],["limit_rate":"\(rate)k"]]])
        }
    }}
    func limits(_ a:[SvcData])->[String:String]{var out=[String:String]();for d in a{let n=SvcValues.text(d["name"]),p=(d["params"] as? [String] ?? []).joined(separator:" ").split(separator:" ").map(String.init)
        if n=="limit_rate",let v=p.first{out["rate"]=v.lowercased().replacingOccurrences(of:"k",with:"")}
        if n=="limit_conn"{for i in p.indices where (p[i]=="perserver" || p[i]=="perip") && i+1<p.count{out[p[i]]=p[i+1]}}
    };return out}
}
struct SiteRewrite:View{
    let api:PanelAPI,id:Int
    var body:some View{SvcFetch(load:{try await api.request("GET",WebWire.base+"/rewrite/custom")}){v in let names=v as? [String] ?? []
        List{NavigationLink("编辑当前规则"){editor("current")};Section("自定义模板"){ForEach(names,id:\.self){n in NavigationLink(n){List{NavigationLink("应用模板并编辑"){editor(n)};SvcAction("删除自定义模板",detail:n,destructive:true){_=try await api.request("POST",WebWire.base+"/rewrite/custom",body:["name":n,"operate":"delete","content":""])}}.navigationTitle(n)}};NavigationLink("新建模板"){SvcEditor("新增模板",[SvcField("name","模板名称",.text,"",true),SvcField("content","Nginx 规则",.longText,"",true)]){v in var b=v;b["operate"]="create";_=try await api.request("POST",WebWire.base+"/rewrite/custom",body:b)}}}
        }.navigationTitle("伪静态规则")
    }}
    func editor(_ name:String)->some View {SvcFetch(load:{try await api.request("POST",WebWire.base+"/rewrite",body:["websiteID":id,"name":name])}){v in SvcEditor(name=="current" ? "当前规则":"应用模板",[SvcField("content","规则",.longText,SvcValues.text((v as? SvcData)?["content"] ?? v))]){v in _=try await api.request("POST",WebWire.base+"/rewrite/update",body:["websiteID":id,"name":name,"content":SvcValues.text(v["content"])])}}}
}
struct SiteAuth:View{
    let api:PanelAPI,id:Int
    var body:some View{SvcFetch(load:{let g=try await api.request("POST",WebWire.base+"/auths",body:["websiteID":id]);let p=try await api.request("POST",WebWire.base+"/auths/path",body:["websiteID":id]);return ["global":g,"paths":SvcValues.rows(p)] as SvcData}){v in
        let data=v as? SvcData ?? [:],g=data["global"] as? SvcData ?? [:],enabled=g["enable"] as? Bool ?? false
        List{SvcAction(enabled ? "关闭全站密码访问":"启用全站密码访问"){_=try await api.request("POST",WebWire.base+"/auths/update",body:["websiteID":id,"operate":enabled ? "disable":"enable","scope":"root","username":"","password":"","remark":""])}
            group(false,rows:g["items"] as? [SvcData] ?? []);group(true,rows:data["paths"] as? [SvcData] ?? [])
        }.navigationTitle("密码访问")
    }}
    func group(_ path:Bool,rows:[SvcData])->some View{Section(path ? "目录规则":"全站用户"){
        ForEach(rows.indices,id:\.self){i in let r=rows[i];NavigationLink(SvcValues.first(r,path ? ["name","path"]:["username"])){List{
            NavigationLink("编辑"){edit(r,path:path)}
            SvcAction("删除",detail:SvcValues.first(r,["username","path"]),destructive:true){var b=r;b["websiteID"]=id;b["operate"]="delete";if !path{b["scope"]="root"};b["password"]="";_=try await api.request("POST",WebWire.base+(path ? "/auths/path/update":"/auths/update"),body:b)}
        }}}
        NavigationLink(path ? "添加目录规则":"添加用户"){edit([:],path:path)}
    }}
    func edit(_ d:SvcData,path:Bool)->some View{var fs=[WebWire.current(d,"username","用户名"),SvcField("password","新密码",.secret,"",true),WebWire.current(d,"remark","备注")];if path{fs += [WebWire.current(d,"name","规则名"),WebWire.current(d,"path","目录")]};return SvcEditor(path ? "目录访问":"全站访问",fs){v in var b=v;b["websiteID"]=id;b["operate"]=d.isEmpty ? "create":"edit";if !path{b["scope"]="root"};_=try await api.request("POST",WebWire.base+(path ? "/auths/path/update":"/auths/update"),body:b)}}
}
struct SiteRules:View{
    let api:PanelAPI,id:Int, proxy:Bool
    var root:String{WebWire.base+(proxy ? "/proxies":"/redirect")}
    var body:some View{SvcFetch(load:{try await api.request("POST",root,body:proxy ? ["id":id]:["websiteID":id])}){v in let rows=SvcValues.rows(v)
        List{ForEach(rows.indices,id:\.self){i in let r=rows[i];NavigationLink{detail(r)}label:{SvcRow(r,headline:["name"],sub:proxy ? ["match","proxyPass"]:["redirect","target"])}};NavigationLink("新增规则"){editor([:])}}.navigationTitle(proxy ? "反向代理":"重定向")
    }}
    func detail(_ d:SvcData)->some View{List{
        NavigationLink("编辑规则"){editor(d)}
        NavigationLink("配置文件"){SvcEditor("规则配置",[WebWire.current(d,"content","配置内容",.longText)]){v in _=try await api.request("POST",root+"/file",body:["websiteID":id,"name":SvcValues.text(d["name"]),"content":SvcValues.text(v["content"])])}}
        let on=d["enable"] as? Bool ?? false
        SvcAction(on ? "停用规则":"启用规则"){let op=on ? "disable":"enable";if proxy{_=try await api.request("POST",root+"/status",body:["id":id,"name":SvcValues.text(d["name"]),"status":op])}else{var b=d;b["operate"]=op;b["enable"] = !on;b["websiteID"]=id;_=try await api.request("POST",root+"/update",body:b)}}
        SvcAction("删除规则",detail:SvcValues.text(d["name"]),destructive:true){if proxy{_=try await api.request("POST",root+"/delete",body:["id":id,"name":SvcValues.text(d["name"])])}else{var b=d;b["operate"]="delete";b["websiteID"]=id;_=try await api.request("POST",root+"/update",body:b)}}
    }.navigationTitle(SvcValues.text(d["name"]))}
    func editor(_ d:SvcData)->some View{
        var fs=[SvcField("name","规则名",.text,SvcValues.text(d["name"]),true)]
        if proxy{
            let replacements=d["replaces"] as? [String:String] ?? [:], time=SvcValues.int(d["cacheTime"]),serverTime=SvcValues.int(d["serverCacheTime"])
            fs += [SvcField("enable","启用反向代理",.toggle,(d["enable"] as? Bool ?? true) ? "true":"false"),WebWire.current(d,"match","匹配路径",.text,"/"),WebWire.current(d,"modifier","匹配修饰符"),WebWire.current(d,"proxyPass","代理目标",.text,"http://"),WebWire.current(d,"proxyHost","Host 头",.text,"$host"),WebWire.current(d,"proxySSLName","上游 TLS 主机名"),WebWire.current(d,"sni","启用 SNI",.toggle),WebWire.current(d,"sslVerify","验证上游证书",.toggle)]
            fs += [SvcField("serverCache","启用服务器缓存",.toggle,serverTime>0 ? "true":"false"),SvcField("serverCacheTime","服务器缓存时长",.number,String(max(1,serverTime)),true,when:"serverCache"),SvcField("serverCacheUnit","服务器缓存单位",.choice(["s","m","h","d"]),SvcValues.first(d,["serverCacheUnit"]).isEmpty ? "m":SvcValues.text(d["serverCacheUnit"]),when:"serverCache"),SvcField("browserCache","浏览器缓存",.choices([("保留现状","noModify"),("启用","enable"),("禁用","disable")]),time>0 ? "enable":"noModify"),SvcField("cacheTime","浏览器缓存时长",.number,String(max(1,time))),WebWire.current(d,"cacheUnit","浏览器缓存单位",.choice(["s","m","h","d"]),"h")]
            fs += [WebWire.current(d,"cors","跨域访问",.toggle),SvcField("allowOrigins","允许的来源",.text,SvcValues.first(d,["allowOrigins"]).isEmpty ? "*":SvcValues.text(d["allowOrigins"]),true,when:"cors"),SvcField("allowMethods","允许的方法，逗号分隔",.text,SvcValues.first(d,["allowMethods"]).isEmpty ? "GET,POST,OPTIONS":SvcValues.text(d["allowMethods"]),when:"cors"),SvcField("allowHeaders","允许的标头",.text,SvcValues.text(d["allowHeaders"]),when:"cors"),SvcField("allowCredentials","允许凭据",.toggle,d["allowCredentials"] as? Bool==true ? "true":"false",when:"cors"),SvcField("preflight","响应预检请求",.toggle,d["preflight"] as? Bool==true ? "true":"false",when:"cors"),SvcField("replacements","响应替换，每行 原文=>替换",.longText,replacements.keys.sorted().map{$0+"=>"+(replacements[$0] ?? "")}.joined(separator:"\n"))]
        }
        else{fs += [WebWire.current(d,"type","匹配类型",.choice(["domain","path","404"]),"domain"),WebWire.current(d,"redirect","状态码",.choice(["301","302"]),"301"),SvcField("domainsText","匹配域名，每行一个",.longText,(d["domains"] as? [String] ?? []).joined(separator:"\n")),WebWire.current(d,"path","路径"),WebWire.current(d,"target","跳转目标"),SvcField("keepPath","保留路径",.toggle,(d["keepPath"] as? Bool ?? true) ? "true":"false")]}
        return SvcEditor("规则设置",fs){v in var b=d.merging(v){_,n in n};b["operate"]=d.isEmpty ? "create":"edit";b["enable"]=d["enable"] ?? true
            if proxy {
                b["id"]=id;b["enable"]=v["enable"]
                guard !SvcValues.text(b["match"]).isEmpty,!SvcValues.text(b["proxyHost"]).isEmpty,let u=URLComponents(string:SvcValues.text(b["proxyPass"])),let scheme=u.scheme,["http","https"].contains(scheme),let host=u.host,!host.isEmpty else{throw SvcProblem("请输入匹配路径、Host 头和完整的 HTTP(S) 上游地址。")}
                b["proxyProtocol"]=scheme+"://";b["proxyAddress"]=host+(u.port.map{":\($0)"} ?? "")
                let server=b.removeValue(forKey:"serverCache") as? Bool==true, browser=SvcValues.text(b["browserCache"])
                if server && SvcValues.int(b["serverCacheTime"])<1{throw SvcProblem("服务器缓存时间必须为正数。")}
                if !server {b["serverCacheTime"]=0;b["serverCacheUnit"]="m"}
                if browser=="enable" && SvcValues.int(b["cacheTime"])<1{throw SvcProblem("浏览器缓存时间必须为正数。")}
                if browser != "enable"{b["cacheTime"]=0;b["cacheUnit"]=""}
                b["cache"]=server || browser=="enable" || (browser=="noModify" && d["cache"] as? Bool == true)
                if b["cors"] as? Bool != true{for k in ["allowOrigins","allowMethods","allowHeaders"]{b[k]=""};b["allowCredentials"]=false;b["preflight"]=false}
                let list=try RuntimeWire.pairs(SvcValues.text(b.removeValue(forKey:"replacements")),keys:["a","b"],sep:"=>");var pairs=[String:String]();for entry in list{pairs[SvcValues.text(entry["a"])]=SvcValues.text(entry["b"])};b["replaces"]=pairs
            }
            else{b["websiteID"]=id;b["domains"]=SvcValues.lines(SvcValues.text(b.removeValue(forKey:"domainsText")));b["redirectRoot"]=false;guard !SvcValues.text(b["target"]).isEmpty else{throw SvcProblem("缺少跳转目标。")}}
            _=try await api.request("POST",root+"/update",body:b)
        }
    }
}
struct WebsiteResources:View{
    let api:PanelAPI,id:Int,siteType:String
    var body:some View{SvcFetch(load:{try await api.request("GET",WebWire.base+"/resource/\(id)")}){v in let rows=SvcValues.rows(v)
        List{ForEach(rows.indices,id:\.self){i in SvcRow(rows[i],headline:["name"],sub:["type","resourceID"])}
            NavigationLink("变更关联数据库"){SvcFetch(load:{try await api.request("GET",WebWire.base+"/databases")}){v in let dbs=SvcValues.rows(v);List{ForEach(dbs.indices,id:\.self){i in let d=dbs[i];SvcAction("关联 "+SvcValues.first(d,["name","databaseName"])){_=try await api.request("POST",WebWire.base+"/databases",body:["websiteID":id,"databaseID":SvcValues.int(d["id"]),"databaseType":SvcValues.text(d["type"])])}};SvcAction("解除关联",destructive:true){_=try await api.request("POST",WebWire.base+"/databases",body:["websiteID":id,"databaseID":0,"databaseType":""])}}}}
            if siteType=="runtime" || siteType=="static"{NavigationLink("切换 PHP 或静态模式"){SvcFetch(load:{try await api.request("POST","/api/v2/runtimes/search",body:["page":1,"pageSize":200,"type":"php"])}){v in let a=SvcValues.rows(v);List{SvcAction("切换为静态网站",detail:"此网站将不再通过 PHP 处理请求。"){_=try await api.request("POST",WebWire.base+"/php/version",body:["websiteID":id,"runtimeID":0])};ForEach(a.indices,id:\.self){i in SvcAction(SvcValues.text(a[i]["name"]),detail:"更换网站关联的 PHP 运行环境。"){_=try await api.request("POST",WebWire.base+"/php/version",body:["websiteID":id,"runtimeID":SvcValues.int(a[i]["id"])])}}}}}}
        }.navigationTitle("关联资源")
    }}
}
struct OpenRestyHome:View{
    let api:PanelAPI
    var body:some View{List{NavigationLink("运行状态"){SvcFetch(load:{try await api.request("GET","/api/v2/openresty/status")}){v in let r=v as? SvcData ?? [:];List{SvcFacts(r,r.keys.sorted().map{($0,$0)})}}.navigationTitle("OpenResty 状态")}
        NavigationLink("性能调优"){SvcFetch(load:{try await api.request("POST","/api/v2/openresty/scope",body:["scope":"http-per"])}){v in let rows=SvcValues.rows(v);SvcEditor("性能参数",rows.map{r in let n=SvcValues.text(r["name"]);return SvcField(n,n,.text,(r["params"] as? [String] ?? []).joined(separator:" "))}){v in _=try await api.request("POST","/api/v2/openresty/update",body:["scope":"http-per","operate":"update","params":v])}}}
        NavigationLink("主配置文件"){SiteConfig(api:api,id:nil)}
    }.navigationTitle("OpenResty")}
}
