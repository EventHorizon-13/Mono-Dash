// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import SafariServices
import UIKit
import UniformTypeIdentifiers

enum DBWire {
    static let base="/api/v2/databases"
    static let types=["mysql","mariadb","mysql-cluster","postgresql","postgresql-cluster","redis","redis-cluster"]
    static func managerURL(_ base:URL,port:Int)->URL? {
        guard (1...65535).contains(port),var c=URLComponents(url:base,resolvingAgainstBaseURL:false),c.host != nil else{return nil}
        c.scheme="http";c.port=port;c.path="";c.query=nil;c.fragment=nil;c.user=nil;c.password=nil;return c.url
    }
    static func encoded(_ s:String)->String{Data(s.utf8).base64EncodedString()}
    static func create(_ input:SvcData,from:String,database:String)->SvcData{var b=input;b["from"]=from;b["database"]=database;b["password"]=encoded(SvcValues.text(input["password"]));return b}
}
struct DatabaseHome:View{
    let api:PanelAPI
    @State private var q=""
    var body:some View{SvcFetch(load:{try await api.request("GET",DBWire.base+"/db/list/"+DBWire.types.joined(separator:","))}){v in
        let all=SvcValues.rows(v), rows=all.filter{q.isEmpty || SvcValues.first($0,["database","name"]).localizedCaseInsensitiveContains(q)}
        List{if rows.isEmpty{ContentUnavailableView("没有数据库实例",systemImage:"externaldrive")}; ForEach(rows.indices,id:\.self){i in let r=rows[i];NavigationLink{DatabaseInstance(api:api,r:r)}label:{SvcRow(r,headline:["database","name"],sub:["type","version","from","address"])}}}
    }.navigationTitle("数据库").searchable(text:$q).toolbar{ToolbarItem(placement:.topBarTrailing){Menu{ForEach(DBWire.types,id:\.self){t in NavigationLink("添加 \(t)"){DBRemoteEditor(api:api,type:t,d:[:])}}}label:{Image(systemName:"plus")}}}}
}
struct DBRemoteEditor:View{
    let api:PanelAPI,type:String,d:SvcData
    var fields:[SvcField] {let pg=type.contains("postgresql"),redis=type.contains("redis")
        func s(_ k:String,_ def:String="")->String{let v=SvcValues.text(d[k]);return v.isEmpty ? def:v}
        var f=[SvcField("name","实例名称",.text,s("name"),true),SvcField("version","服务器版本",.text,s("version"),true),SvcField("address","服务器地址",.text,s("address"),true),SvcField("port","端口",.number,s("port",pg ? "5432":redis ? "6379":"3306"),true),SvcField("username","用户名",.text,s("username",redis ? "-":""),true),SvcField("password",d.isEmpty ? "密码（如无可留空）":"密码（留空保留原密码）",.secret,""),SvcField("timeout","连接超时（秒）",.number,s("timeout","30")),SvcField("description","备注",.text,s("description"))]
        if !d.isEmpty{f.append(SvcField("clearPassword","清空现有密码",.toggle))}
        if pg{f.append(SvcField("initialDB","初始数据库",.text,s("initialDB","postgres")))}
        if !pg && !redis { f += [SvcField("ssl","使用 TLS",.toggle,d["ssl"] as? Bool==true ? "true":"false"),SvcField("skipVerify","跳过服务器证书校验（不推荐）",.toggle,d["skipVerify"] as? Bool==true ? "true":"false",when:"ssl"),SvcField("clientKey","客户端私钥（PEM）",.secret,"",when:"ssl"),SvcField("clientCert","客户端证书（PEM）",.longText,"",when:"ssl"),SvcField("hasCA","使用根证书",.toggle,(d["hasCA"] as? Bool==true || !SvcValues.text(d["rootCert"]).isEmpty) ? "true":"false",when:"ssl"),SvcField("rootCert","根证书（PEM）",.longText,"",when:"hasCA")] };return f
    }
    var body:some View{SvcEditor(d.isEmpty ? "添加远程实例":"编辑远程实例",fields,confirm:"先验证所填凭据，通过后写入当前面板。"){v in
        var b=v;b["type"]=type;b["from"]="remote";if type=="redis"{b["username"]="-"}
        let clear=b.removeValue(forKey:"clearPassword") as? Bool==true
        if !d.isEmpty{b["id"]=d["id"];if clear{b["password"]=""}else if SvcValues.text(v["password"]).isEmpty{b["password"]=d["password"] ?? ""}}
        if !type.contains("postgresql") && !type.contains("redis"){
            let tls=v["ssl"] as? Bool==true,hasCA=tls && v["hasCA"] as? Bool==true
            b["skipVerify"]=tls && v["skipVerify"] as? Bool==true;b["hasCA"]=hasCA
            for k in ["clientKey","clientCert","rootCert"]{
                if !tls || (k=="rootCert" && !hasCA){b[k]=""}
                else if SvcValues.text(v[k]).isEmpty{b[k]=d[k] ?? ""}
                else{b[k]=DBWire.encoded(SvcValues.text(v[k]))}
            }
            guard !tls || (!SvcValues.text(b["clientKey"]).isEmpty && !SvcValues.text(b["clientCert"]).isEmpty && (!hasCA || !SvcValues.text(b["rootCert"]).isEmpty)) else{throw SvcProblem("请填写客户端证书、私钥及启用的根证书。")}
        }
        guard (1...65535).contains(SvcValues.int(b["port"])),(1...600).contains(SvcValues.int(b["timeout"])) else{throw SvcProblem("端口应在 1–65535，超时应在 1–600 秒。")}
        guard (try await api.request("POST",DBWire.base+"/db/check",body:b) as? Bool)==true else{throw SvcProblem("连接测试未通过，未保存配置。")}
        _=try await api.request("POST",DBWire.base+(d.isEmpty ? "/db":"/db/update"),body:b)
    }}
}
struct DatabaseInstance:View{
    let api:PanelAPI,r:SvcData
    private var name:String{SvcValues.first(r,["database","name"])}
    private var type:String{SvcValues.text(r["type"])}
    private var from:String{SvcValues.text(r["from"])}
    private var pg:Bool{type.contains("postgresql")}
    private var redis:Bool{type.contains("redis")}
    private var key:SvcData{["type":type,"name":name]}
    var body:some View {
        List {
            overview
            if redis {redisActions} else {schemaActions}
            if from=="local" {localSettings}
            if from=="remote" {remoteSettings}
        }.navigationTitle(name)
    }
    private var overview:some View{
        Section("实例"){
            SvcFacts(r,[("type","引擎"),("version","版本"),("address","地址"),("from","来源")])
            NavigationLink("连接信息"){DBConnection(api:api,name:name,type:type,from:from)}
            if pg {
                NavigationLink("pgAdmin 4"){DBManager(api:api,key:"pgadmin4",name:"pgAdmin 4")}
            }else if !redis {
                NavigationLink("phpMyAdmin"){DBManager(api:api,key:"phpmyadmin",name:"phpMyAdmin")}
                NavigationLink("Adminer"){DBManager(api:api,key:"adminer",name:"Adminer")}
            }
            NavigationLink("终端"){TerminalHome(api:api,target:.database(type:type,name:name))}
            if !pg {NavigationLink("运行指标"){metrics}}
        }
    }
    private var metrics:some View{
        SvcFetch(load:{try await api.request("POST",DBWire.base+(redis ? "/redis/status":"/status"),body:key)}){v in
            let d=v as? SvcData ?? [:]
            List{SvcFacts(d,d.keys.sorted().map{($0,$0)})}
        }.navigationTitle("运行指标")
    }
    private var redisActions:some View{
        Section("Redis"){
            NavigationLink("备份与恢复"){ServiceBackups(api:api,type:type,name:name,detail:"")}
            NavigationLink("连接和内存"){RedisSettings(api:api,type:type,name:name)}
            NavigationLink("持久化"){RedisPersistence(api:api,type:type,name:name)}
            SvcAction("安装 redis-cli",detail:"通过 1Panel 安装客户端工具。"){
                _=try await api.request("POST",DBWire.base+"/redis/install/cli")
            }
        }
    }
    private var schemaActions:some View{
        Section("数据库"){
            NavigationLink("查看数据库"){schemaList}
            NavigationLink("创建数据库"){DBCreateSchema(api:api,name:name,from:from,pg:pg)}
            SvcAction("从实例同步数据库列表"){try await syncSchemas()}
        }
    }
    private var schemaList:some View{
        SvcPaged("数据库列表",api,DBWire.base+(pg ? "/pg/search":"/search"),headline:["name"],sub:["username","format"],body:{p,s in
            ["database":name,"info":s,"page":p,"pageSize":30,"orderBy":"createdAt","order":"null"]
        }){row in DatabaseSchema(api:api,instance:r,row:row)}
    }
    private func syncSchemas()async throws{
        if pg {_=try await api.request("POST",DBWire.base+"/pg/\(SvcValues.path(name))/load")}
        else {_=try await api.request("POST",DBWire.base+"/load",body:["from":from,"type":type,"database":name])}
    }
    private var localSettings:some View{
        Section("服务器设置"){
            NavigationLink("修改监听端口"){portEditor}
            NavigationLink("配置文件"){configEditor}
            if !pg && !redis{
                NavigationLink("查看慢查询日志"){slowLog}
                NavigationLink("性能与慢查询设置"){MysqlVariablesUI(api:api,name:name,type:type)}
                NavigationLink("root 远程访问"){rootAccessEditor}
            }
        }
    }
    private var portEditor:some View{
        SvcFetch(load:{try await api.request("POST",AppWire.root+"/installed/loadport",body:key)}){v in
            SvcEditor("修改监听端口",[SvcField("port","端口",.number,SvcValues.text(v),true)],confirm:"修改端口可能导致现有连接中断。"){v in
                let p=SvcValues.int(v["port"])
                guard (1...65535).contains(p) else{throw SvcProblem("端口应为 1–65535。")}
                _=try await api.request("POST",AppWire.root+"/installed/port/change",body:["port":p,"key":type,"name":name])
            }
        }
    }
    private var configEditor:some View{
        SvcFetch(load:{try await api.request("POST",DBWire.base+"/common/load/file",body:key)}){v in
            SvcEditor("配置文件",[SvcField("file","配置文件内容",.longText,SvcValues.text(v),true)],confirm:"保存完整配置文件可能影响实例启动。"){b in
                _=try await api.request("POST",DBWire.base+"/common/update/conf",body:["type":type,"database":name,"file":SvcValues.text(b["file"])])
            }
        }
    }
    private var slowLog:some View{
        SvcFetch(load:{try await SvcCompatibility.fileLog(api,type:type+"-slow-logs",id:0,name:name)}){v in
            SvcText(title:"慢查询日志",value:((v as? SvcData)?["lines"] as? [String] ?? []).joined(separator:"\n"))
        }
    }
    private var rootAccessEditor:some View{
        SvcFetch(load:{try await api.request("POST",DBWire.base+"/remote",body:key)}){v in
            SvcEditor("root 远程访问",[SvcField("enable","允许远程连接",.toggle,(v as? Bool)==true ? "true":"false")],confirm:"允许远程连接会扩大 root 账户的访问范围。"){b in
                let request:SvcData=["type":type,"database":name,"id":0,"from":"local","value":b["enable"] as? Bool==true ? "%":"localhost"]
                _=try await api.request("POST",DBWire.base+"/change/access",body:request)
            }
        }
    }
    private var remoteSettings:some View{
        Section("远程实例"){
            NavigationLink("编辑连接"){
                SvcFetch(load:{try await api.request("GET",DBWire.base+"/db/"+SvcValues.path(name))}){v in
                    DBRemoteEditor(api:api,type:type,d:v as? SvcData ?? [:])
                }
            }
            NavigationLink("解除绑定"){unbindEditor}
        }
    }
    private var unbindEditor:some View{
        let fields=[SvcField("confirmation","输入实例名 \(name) 确认",.text,"",true),SvcField("forceDelete","强制解除绑定",.toggle),SvcField("deleteBackup","同时删除备份",.toggle)]
        return SvcEditor("解除绑定",fields,confirm:"这将移除绑定。选择删除备份后不可恢复。"){v in
            guard SvcValues.text(v["confirmation"]).trimmingCharacters(in:.whitespacesAndNewlines)==name else{throw SvcProblem("输入的实例名不匹配，未执行。")}
            let request:SvcData=["id":SvcValues.int(r["id"]),"database":name,"forceDelete":v["forceDelete"] as? Bool==true,"deleteBackup":v["deleteBackup"] as? Bool==true]
            _=try await api.request("POST",DBWire.base+"/db/del",body:request)
        }
    }
}
struct DBCreateSchema:View{
    let api:PanelAPI,name:String,from:String,pg:Bool
    func editor(_ options:[SvcData])->some View{
        let formats=options.map{SvcValues.text($0["format"])}.filter{!$0.isEmpty}
        let c=Array(Set(options.flatMap{$0["collations"] as? [String] ?? []})).sorted()
        var fields=[SvcField("name","数据库名称",.text,"",true),SvcField("username","用户名",.text,"",true),SvcField("password","密码",.secret,"",true),SvcField("description","备注")]
        if pg{fields += [SvcField("format","编码",.choice(["UTF8","SQL_ASCII","EUC_CN","EUC_JP","EUC_KR","LATIN1","LATIN2","LATIN9","WIN1250","WIN1251","WIN1252","WIN1256","WIN1258","BIG5","GBK","JOHAB","SHIFT_JIS"]),"UTF8"),SvcField("superUser","授予超级用户权限",.toggle)]}
        else{fields += [SvcField("format","字符集",formats.isEmpty ? .text:.choice(formats),formats.contains("utf8mb4") ? "utf8mb4":formats.first ?? "utf8mb4",true),SvcField("collation","排序规则",c.isEmpty ? .text:.choice([""]+c)),SvcField("permission","允许连接的主机",.text,"localhost",true)]}
        return SvcEditor("创建数据库",fields){v in if !pg, let opt=options.first(where:{SvcValues.text($0["format"])==SvcValues.text(v["format"])}),let col=v["collation"] as? String,!col.isEmpty,!(opt["collations"] as? [String] ?? []).contains(col){throw SvcProblem("排序规则不属于所选字符集。")}
            _=try await api.request("POST",DBWire.base+(pg ? "/pg":""),body:DBWire.create(v,from:from,database:name))}
    }
    var body:some View{if pg{editor([])}else{SvcFetch(load:{try await api.request("POST",DBWire.base+"/format/options",body:["name":name])}){editor(SvcValues.rows($0))}}}
}
struct DatabaseSchema:View{
    let api:PanelAPI,instance:SvcData,row:SvcData
    @State private var showSecret=false
    var type:String{SvcValues.text(instance["type"])};var name:String{SvcValues.first(instance,["database","name"])}
    var key:SvcData{["id":SvcValues.int(row["id"]),"from":SvcValues.text(row["from"]),"type":type,"database":name]}
    var body:some View{List{Section{SvcFacts(row,[("name","名称"),("username","用户"),("format","字符集"),("collation","排序规则"),("permission","访问范围"),("description","备注"),("createdAt","创建时间")]);if let user=row["username"] as? String,!user.isEmpty{Button("复制用户名"){UIPasteboard.general.string=user}};if let secret=row["password"] as? String,!secret.isEmpty{
            Button(showSecret ? "隐藏密码":"显示密码"){showSecret.toggle()};if showSecret{Text(secret).textSelection(.enabled).privacySensitive();Button("复制密码（5 分钟后清除）"){UIPasteboard.general.setItems([[UTType.plainText.identifier:secret]],options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(300)])}}
        }}
        NavigationLink("备份、恢复与导入"){ServiceBackups(api:api,type:type,name:name,detail:SvcValues.text(row["name"]))}
        NavigationLink("修改密码"){SvcEditor("修改密码",[SvcField("password","新密码",.secret,"",true)]){v in var b=key;b["value"]=DBWire.encoded(SvcValues.text(v["password"]));_=try await api.request("POST",DBWire.base+"/change/password",body:b)}}
        if !type.contains("postgresql"){NavigationLink("调整访问范围"){SvcEditor("访问范围",[SvcField("value","主机或 IP",.text,SvcValues.text(row["permission"]),true)]){v in _=try await api.request("POST",DBWire.base+"/change/access",body:key.merging(v){_,n in n})}}}
        NavigationLink("删除数据库"){let checkBody=key.filter{$0.key != "from"},target=SvcValues.text(row["name"])
            SvcFetch(load:{try await api.request("POST",DBWire.base+"/del/check",body:checkBody)}){r in
                if let refs=r as? [Any], !refs.isEmpty {List{Section("仍被资源引用，不可删除"){ForEach(Array(refs.enumerated()),id:\.offset){_,entry in if let d=entry as? SvcData{SvcRow(d,headline:["name","type"],sub:["type"])}else{Text("存在资源引用")}}}}.navigationTitle("删除数据库")
                }else if r is NSNull || r is [Any] {
                    SvcEditor("删除数据库",[SvcField("confirmation","输入数据库名 \(target) 确认",.text,"",true),SvcField("forceDelete","强制删除",.toggle),SvcField("deleteBackup","同时删除备份",.toggle)],confirm:"将永久删除 \(target)，此操作不可撤销。"){v in
                        guard SvcValues.text(v["confirmation"]).trimmingCharacters(in:.whitespacesAndNewlines)==target else{throw SvcProblem("输入的数据库名不匹配，未执行。")}
                        let latest=try await api.request("POST",DBWire.base+"/del/check",body:checkBody)
                        guard latest is NSNull || (latest as? [Any])?.isEmpty==true else{throw SvcProblem("当前仍有依赖引用，未执行删除。")}
                        var b=checkBody;b["forceDelete"]=v["forceDelete"] as? Bool==true;b["deleteBackup"]=v["deleteBackup"] as? Bool==true;_=try await api.request("POST",DBWire.base+"/del",body:b)}
                } else{ContentUnavailableView("无法确认依赖关系",systemImage:"exclamationmark.triangle").navigationTitle("删除数据库")}
            }
        }
    }.navigationTitle(SvcValues.text(row["name"])).onDisappear{showSecret=false}}
}
struct RedisSettings:View{
    let api:PanelAPI,type:String,name:String
    var body:some View{SvcFetch(load:{try await api.request("POST",DBWire.base+"/redis/conf",body:["type":type,"name":name])}){v in let d=v as? SvcData ?? [:]
        List{NavigationLink("内存与连接限制"){SvcEditor("配置 Redis",[SvcField("timeout","超时（秒）",.number,SvcValues.text(d["timeout"]),true),SvcField("maxclients","最大连接数",.number,SvcValues.text(d["maxclients"]),true),SvcField("maxmemory","最大内存",.number,SvcValues.text(d["maxmemory"]),true)]){v in var b:SvcData=["dbType":type,"database":name];for(k,n) in v{guard SvcValues.int(n)>=0 else{throw SvcProblem("不可填写负值。")};b[k]=SvcValues.text(n)};_=try await api.request("POST",DBWire.base+"/redis/conf/update",body:b)}}
            NavigationLink("修改密码"){SvcEditor("Redis 密码",[SvcField("value","新密码",.secret,"",true)]){b in _=try await api.request("POST",DBWire.base+"/redis/password",body:["database":name,"value":SvcValues.text(b["value"])])}}
        }.navigationTitle("Redis 配置")
    }}
}
struct RedisPersistence:View{
    let api:PanelAPI,type:String,name:String
    var body:some View{SvcFetch(load:{try await api.request("POST",DBWire.base+"/redis/persistence/conf",body:["type":type,"name":name])}){v in let r=v as? SvcData ?? [:]
        List{NavigationLink("AOF 持久化"){let flag=SvcValues.first(r,["aof_enabled","aofEnabled"]);let mode=SvcValues.text(r["appendfsync"])
            SvcEditor("AOF",[SvcField("appendonly","启用",.choice(["yes","no"]),flag=="yes" ? "yes":"no"),SvcField("appendfsync","刷盘策略",.choice(["always","everysec","no"]),mode.isEmpty ? "everysec":mode)]){b in _=try await api.request("POST",DBWire.base+"/redis/persistence/update",body:b.merging(["database":name,"dbType":type,"type":"aof"]){_,n in n})}}
            NavigationLink("RDB 快照规则"){SvcEditor("RDB",[SvcField("save","秒数 与 修改次数，多个规则用逗号分隔",.text,SvcValues.text(r["save"]))]){b in _=try await api.request("POST",DBWire.base+"/redis/persistence/update",body:b.merging(["database":name,"dbType":type,"type":"rbd"]){_,n in n})}}
        }.navigationTitle("持久化")
    }}
}
struct MysqlVariablesUI:View{
    let api:PanelAPI,name:String,type:String
    var body:some View{SvcFetch(load:{try await api.request("POST",DBWire.base+"/variables",body:["type":type,"name":name])}){v in let d=v as? SvcData ?? [:]
        SvcEditor("性能与慢查询",d.keys.sorted().map{SvcField($0,$0,.text,SvcValues.text(d[$0]))}){val in
            let changes=val.compactMap{(k,v)->SvcData? in SvcValues.text(d[k])==SvcValues.text(v) ? nil:["param":k,"value":SvcValues.text(v)]}
            if !changes.isEmpty{_=try await api.request("POST",DBWire.base+"/variables/update",body:["type":type,"database":name,"variables":changes])}
        }
    }}
}

struct DBConnection:View{
    let api:PanelAPI,name:String,type:String,from:String
    @State private var reveal=false
    var body:some View{SvcFetch(load:{
        if from=="remote"{return try await api.request("GET",DBWire.base+"/db/"+SvcValues.path(name))}
        var info=try await api.request("POST",AppWire.root+"/installed/conninfo",body:["type":type,"name":name]) as? SvcData ?? [:]
        let settings=try? await api.request("POST","/api/v2/core/settings/search",body:[:]) as? SvcData
        info["address"]=(settings?["systemIP"] as? String).flatMap{$0.isEmpty ? nil:$0} ?? api.server.baseURL.host ?? "";return info
    }){v in let r=v as? SvcData ?? [:];List{SvcFacts(r,[("containerName","容器地址"),("address","服务器地址"),("port","端口"),("username","用户名"),("status","状态")]);if let pw=r["password"] as? String,!pw.isEmpty{Button(reveal ? "隐藏密码":"显示密码"){reveal.toggle()};if reveal{Text(pw).font(.system(.body,design:.monospaced)).textSelection(.enabled).privacySensitive()}}}.navigationTitle("连接信息")}.onDisappear{reveal=false}}
}

/// The database manager is its own web product. All ordinary app screens remain native.
/// Safari receives *only* its base URL, never Mono Dash's API headers, credentials or token.
struct DBManager:View {
    let api:PanelAPI,key:String,name:String
    @State private var present=false
    var body:some View {
        SvcFetch(load:{try await api.request("POST",AppWire.root+"/installed/loadport",body:["type":key,"name":""])}) { raw in
            let p=SvcValues.int(raw)
            if p==0 {
                ContentUnavailableView {Label("尚未安装 "+name,systemImage:"square.and.arrow.down")} description:{Text("从当前服务器的应用商店安装管理器。")} actions:{NavigationLink("查看安装选项"){StoreDetails(api:api,key:key)}}
            } else if let u=DBWire.managerURL(api.server.baseURL,port:p) {
                List{Section{LabeledContent("地址",value:u.absoluteString);Button("打开 "+name){present=true}}footer:{Text("管理器使用独立登录；没有向其转发面板密钥。")}}.sheet(isPresented:$present){DBSystemBrowser(url:u).ignoresSafeArea()}
            } else {ContentUnavailableView("端口或服务器地址无效",systemImage:"exclamationmark.triangle")}
        }.navigationTitle(name)
    }

}
private struct DBSystemBrowser:UIViewControllerRepresentable{
    let url:URL
    func makeUIViewController(context:Context)->SFSafariViewController{SFSafariViewController(url:url)}
    func updateUIViewController(_ controller:SFSafariViewController,context:Context){}
}
