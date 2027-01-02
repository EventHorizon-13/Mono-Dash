// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers

enum SSLWire{
    static let keys=["P256","P384","2048","4096"]
    static let providerFields:[String:[String]]=[
        "AliYun":["accessKey","secretKey"],"AliESA":["accessKey","secretKey"],"AWSRoute53":["accessKeyId","secretAccessKey"],"TencentCloud":["secretId","secretKey"],"HuaweiCloud":["accessKey","secretKey"],"Godaddy":["apiKey","apiSecret"],"CloudFlare":["email","apiKey"],"Vercel":["token"],"CloudDns":["apiKey"],"NameSilo":["apiKey"],"NameCheap":["apiKey","userName"],"NameCom":["apiKey","userName"],"Dynu":["apiKey"],"RegRu":["userName","password"],"FreeMyIP":["apiKey"],"BaiduCloud":["accessKey","secretKey"],"RainYun":["apiKey"],"WestCN":["userName","password"],"ClouDNS":["userId","apiKey"],"Spaceship":["apiKey","apiSecret"],"Ovh":["endpoint","applicationKey","applicationSecret","consumerKey"],"AcmeDNS":["serverUrl","userName","password"],"Volcengine":["accessKey","secretKey"],"PorkBun":["apiKey","apiSecretKey"],"DnsPod":["id","token"],"Technitium":["serverUrl","userName","password"]]
    static func search(_ p:Int,_ s:String)->SvcData{["page":p,"pageSize":30,"name":s,"info":s,"order":"descending","orderBy":"createdAt"]}
}
struct SSLHome:View{
    let api:PanelAPI
    @State private var tab="ssl"
    let categories=[("ssl","证书"),("acme","ACME"),("dns","DNS"),("ca","CA")]
    var body:some View{
        let picker = Picker("分类", selection: $tab) {
            ForEach(categories.indices, id: \.self) { i in
                Text(LocalizedStringKey(categories[i].1)).tag(categories[i].0)
            }
        }.pickerStyle(.segmented)
        SvcPaged(String(localized: "证书"), api, WebWire.base + "/\(tab)/search",
                 headline: ["name","email","commonName"], filters: AnyView(picker),
                 row: { r in AnyView(CredentialRow(tab: tab, item: r)) },
                 body: { p, q in
                     tab == "ssl" ? ["page":p,"pageSize":30,"domain":q,"order":"ascending","orderBy":"expire_date"] : SSLWire.search(p,q)
                 }) { r in
            if tab == "ssl" { SSLDetails(api: api, id: SvcValues.int(r["id"])) }
            else { SSLAccountDetails(api: api, kind: tab, r: r) }
        }
        .id(tab)
        .toolbar{ToolbarItem(placement:.topBarTrailing){Menu{
            if tab=="ssl"{NavigationLink("申请证书"){SSLCertEditor(api:api,d:[:])};NavigationLink("粘贴 PEM 证书"){SSLUpload(api:api,mode:"paste")};NavigationLink("读取服务器证书"){SSLUpload(api:api,mode:"local")};NavigationLink("从“文件”导入"){SSLImportFiles(api:api)}}
            if tab=="dns"{ForEach(SSLWire.providerFields.keys.sorted(),id:\.self){p in NavigationLink(p){SSLAccountEditor(api:api,kind:"dns",provider:p,r:[:])}}}
            if tab=="ca" || tab=="acme"{NavigationLink("新建账户"){SSLAccountEditor(api:api,kind:tab,provider:"",r:[:])}}
        }label:{Image(systemName:"plus").accessibilityLabel("添加")}}}
    }
}
struct SSLCertEditor:View{
    let api:PanelAPI,d:SvcData
    var body:some View{SvcFetch(load:{let acme=try await api.request("POST",WebWire.base+"/acme/search",body:["page":1,"pageSize":200]);let dns=try await api.request("POST",WebWire.base+"/dns/search",body:["page":1,"pageSize":200]);return ["acme":SvcValues.rows(acme),"dns":SvcValues.rows(dns)] as SvcData}){v in let opts=v as? SvcData ?? [:]
        SvcEditor(d.isEmpty ? "申请证书":"证书设置",fields(opts)){v in var b=v;b["dir"]=v["dir"] ?? "";b["acmeAccountId"]=SvcValues.int(v["acmeAccountId"]);b["dnsAccountId"]=SvcValues.int(v["dnsAccountId"]);if let id=d["id"]{b["id"]=id};guard !SvcValues.text(b["primaryDomain"]).isEmpty else{throw SvcProblem("缺少主域名。")};if b["provider"] as? String=="dnsAccount",SvcValues.int(b["dnsAccountId"])==0{throw SvcProblem("请先选择 DNS 账户。")};_=try await api.request("POST",WebWire.base+(d.isEmpty ? "/ssl":"/ssl/update"),body:b)}
    }}
    func fields(_ opts:SvcData)->[SvcField]{
        let ac=WebWire.options(opts["acme"] as? [SvcData] ?? [],title:["email","name"]),dn=WebWire.options(opts["dns"] as? [SvcData] ?? [],title:["name","type"])
        func f(_ k:String,_ t:String,_ type:SvcFieldKind = .text,_ def:String="")->SvcField{WebWire.current(d,k,t,type,def)}
        return [f("primaryDomain","主域名"),f("otherDomains","其他域名",.longText),f("provider","验证方式",.choice(["dnsAccount","dnsManual","http","selfSigned"]),"dnsManual"),f("acmeAccountId","ACME 账户",.choices([("无","0")]+ac),ac.first?.1 ?? "0"),f("dnsAccountId","DNS 账户",.choices([("无","0")]+dn),"0"),f("keyType","密钥类型",.choice(SSLWire.keys),"P256"),f("autoRenew","自动续期",.toggle),f("pushDir","签发后复制到目录",.toggle),SvcField("dir","目标路径",.remotePath(api,.directories),SvcValues.text(d["dir"]),true,when:"pushDir"),f("execShell","签发后执行脚本",.toggle),f("shell","服务器上的签发后脚本",.longText),f("pushNode","分发到节点",.toggle),f("nodes","目标节点"),f("isIP","IP 证书",.toggle),f("disableCNAME","禁用 CNAME",.toggle),f("skipDNS","跳过 DNS 检查",.toggle),f("nameserver1","DNS 服务器 1"),f("nameserver2","DNS 服务器 2"),f("description","备注")]
    }
}
struct SSLDetails:View{
    let api:PanelAPI,id:Int
    var body:some View{SvcFetch(load:{try await api.request("GET",WebWire.base+"/ssl/\(id)")}){v in let r=v as? SvcData ?? [:]
        List{
            Section {
                CertificateSummary(item: r, detailed: true)
            }
            Section{SvcFacts(r,[("primaryDomain","域名"),("domains","其他域名"),("provider","验证方式"),("keyType","密钥"),("organization","颁发者"),("description","备注"),("certPath","证书路径")])}
            if let pem=r["pem"] as? String,!pem.isEmpty{NavigationLink("查看证书 PEM"){SvcText(title:"证书 PEM",value:pem)}}
            NavigationLink("编辑申请配置"){SSLCertEditor(api:api,d:r)}
            if ["manual","local","upload",""].contains(SvcValues.text(r["provider"])){NavigationLink("替换此证书"){List{
                NavigationLink("粘贴 PEM"){SSLUpload(api:api,mode:"paste",replacing:id)}
                NavigationLink("使用服务器文件"){SSLUpload(api:api,mode:"local",replacing:id)}
                NavigationLink("使用 iPhone 文件"){SSLImportFiles(api:api,replacing:id)}
            }.navigationTitle("替换证书")}}
            NavigationLink("DNS 验证记录"){SvcFetch(load:{try await api.request("POST",WebWire.base+"/ssl/resolve",body:["sslId":id,"acmeAccountId":SvcValues.int(r["acmeAccountId"])])}){v in let rows=SvcValues.rows(v);List{ForEach(rows.indices,id:\.self){i in Section{SvcFacts(rows[i],[("domain","域名"),("resolve","记录"),("value","记录值"),("err","错误")])}}}}}
            SvcAction("签发证书",detail:SvcValues.text(r["primaryDomain"])){_=try await api.request("POST",WebWire.base+"/ssl/obtain",body:["sslId":id])}
            if (r["provider"] as? String)=="selfSigned"{SvcAction("续签自签名证书"){_=try await api.request("POST",WebWire.base+"/ca/renew",body:["sslId":id])}}
            SSLSaveArchive(api:api,id:id,ca:false)
            SvcAction("删除证书",detail:"删除前请检查是否正被网站使用。",destructive:true){_=try await api.request("POST",WebWire.base+"/ssl/del",body:["ids":[id]])}
        }.navigationTitle(SvcValues.first(r,["primaryDomain","description"]))
    }}
}
struct SSLAccountEditor:View{
    let api:PanelAPI,kind:String,provider:String,r:SvcData
    func fields()->[SvcField]{
        func f(_ k:String,_ t:String,_ type:SvcFieldKind = .text,_ def:String="")->SvcField{WebWire.current(r,k,t,type,def)}
        if kind=="ca"{return [f("name","名称"),f("commonName","通用名"),f("country","国家或地区",.text,"CN"),f("organization","组织"),f("organizationUnit","部门"),f("province","省份"),f("city","城市"),f("keyType","密钥类型",.choice(SSLWire.keys),"P256")]}
        if kind=="acme"{return [SvcField("email","邮箱",.text,SvcValues.text(r["email"]),true),f("type","服务商",.choice(["letsencrypt","zerossl"]),"letsencrypt"),f("keyType","密钥类型",.choice(SSLWire.keys),"P256"),f("caDirURL","自定义 CA 目录 URL"),f("useProxy","使用代理",.toggle),f("useEAB","启用 EAB",.toggle),f("eabKid","EAB KID"),SvcField("eabHmacKey","EAB HMAC 密钥",.secret,SvcValues.text(r["eabHmacKey"]))]}
        let auth=r["authorization"] as? SvcData ?? [:];return [SvcField("name","账户名称",.text,SvcValues.text(r["name"]),true)]+(SSLWire.providerFields[provider] ?? []).map{k in SvcField("auth:"+k,k,["email","endpoint","userName","serverUrl","id","userId"].contains(k) ? .text:.secret,SvcValues.text(auth[k]),true)}
    }
    var body:some View{SvcEditor(kind=="dns" ? provider:kind.uppercased(),fields()){v in var b=v;if kind=="dns"{var auth=SvcData();for (k,val) in v where k.hasPrefix("auth:"){auth[String(k.dropFirst(5))]=val;b.removeValue(forKey:k)};b["authorization"]=auth;b["type"]=provider};if !r.isEmpty{b["id"]=r["id"]};_=try await api.request("POST",WebWire.base+"/\(kind)"+(r.isEmpty ? "":"/update"),body:b)}}
}
struct SSLAccountDetails:View{
    let api:PanelAPI,kind:String,r:SvcData
    var body:some View{List{
        SvcFacts(r,[("name","名称"),("email","邮箱"),("type","类型"),("keyType","密钥类型"),("commonName","通用名"),("organization","组织"),("status","状态")])
        if kind=="ca"{NavigationLink("签发证书"){SvcEditor("CA 签发",[SvcField("domains","域名",.longText,"",true),SvcField("keyType","密钥类型",.choice(SSLWire.keys),"P256"),SvcField("time","有效期",.number,"1",true),SvcField("unit","单位",.choice(["year","day"]),"year"),SvcField("description","备注"),SvcField("autoRenew","自动续期",.toggle),SvcField("pushDir","将证书写入目录",.toggle),SvcField("dir","目录",.remotePath(api,.directories),"",true,when:"pushDir"),SvcField("execShell","执行签发后脚本",.toggle),SvcField("shell","脚本",.longText)]){v in var b=v;b["dir"]=v["dir"] ?? "";b["id"]=SvcValues.int(r["id"]);_=try await api.request("POST",WebWire.base+"/ca/obtain",body:b)}}
            SSLSaveArchive(api:api,id:SvcValues.int(r["id"]),ca:true)
        }else{NavigationLink("编辑账户"){SSLAccountEditor(api:api,kind:kind,provider:SvcValues.text(r["type"]),r:r)}}
        SvcAction("删除账户",detail:SvcValues.first(r,["name","email"]),destructive:true){_=try await api.request("POST",WebWire.base+"/\(kind)/del",body:["id":SvcValues.int(r["id"])])}
    }.navigationTitle(SvcValues.first(r,["name","email","commonName"]))}
}
struct SSLUpload:View{
    let api:PanelAPI,mode:String
    var replacing:Int?=nil
    var body:some View{SvcEditor("导入证书",mode=="paste" ? [SvcField("certificate","证书 PEM",.longText,"",true),SvcField("privateKey","私钥 PEM",.secret,"",true),SvcField("description","备注")]:[SvcField("certificatePath","面板上的证书路径",.remotePath(api,.files),"",true),SvcField("privateKeyPath","面板上的私钥路径",.remotePath(api,.files),"",true),SvcField("description","备注")]){v in var b=v;b["type"]=mode;if let replacing{b["websiteSSLId"]=replacing};_=try await api.request("POST",WebWire.base+"/ssl/upload",body:b)}}
}
struct SSLImportFiles:View{
    let api:PanelAPI
    var replacing:Int?=nil
    @State private var cert=""
    @State private var key=""
    @State private var select="cert"
    @State private var show=false
    @State private var note=""
    @State private var err:String?
    @Environment(\.dismiss) private var dismiss
    var body:some View{Form{Button(cert.isEmpty ? "选择证书 PEM 文件":"重新选择证书"){select="cert";show=true};Button(key.isEmpty ? "选择对应私钥文件":"重新选择私钥"){select="key";show=true};TextField("备注",text:$note);if let err{Text(err).foregroundStyle(.red)}
        SvcAction("导入到当前面板",detail:"所选证书和私钥将传输到已连接的服务器。"){guard cert.contains("-----BEGIN CERTIFICATE-----"),key.contains("PRIVATE KEY-----") else{throw SvcProblem("请选择有效的 PEM 证书和私钥文件。")};try await upload();cert="";key="";dismiss()}
    }.navigationTitle("文件导入").fileImporter(isPresented:$show,allowedContentTypes:[.data,.plainText]){res in do{let u=try res.get(),acc=u.startAccessingSecurityScopedResource();defer{if acc{u.stopAccessingSecurityScopedResource()}};let size=try u.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0;guard size<=2_000_000 else{throw SvcProblem("证书文件超过 2 MB。")};let s=try String(contentsOf:u,encoding:.utf8);if select=="cert"{cert=s}else{key=s};err=nil}catch{err=error.localizedDescription}}}
    private func upload()async throws{
        let boundary="MonoDash-"+UUID().uuidString;var body=Data()
        func string(_ s:String){body.append(contentsOf:s.utf8)}
        func field(_ k:String,_ v:String){string("--"+boundary+"\r\nContent-Disposition: form-data; name=\""+k+"\"\r\n\r\n"+v+"\r\n")}
        func file(_ k:String,_ name:String,_ value:String){string("--"+boundary+"\r\nContent-Disposition: form-data; name=\""+k+"\"; filename=\""+name+"\"\r\nContent-Type: application/x-pem-file\r\n\r\n"+value+"\r\n")}
        field("type","upload");if !note.isEmpty{field("description",note)};if let replacing{field("websiteSSLId",String(replacing))}
        file("certificateFile","certificate.pem",cert);file("privateKeyFile","private-key.pem",key);string("--"+boundary+"--\r\n")
        var req=try api.signedRequest("POST",WebWire.base+"/ssl/upload/file");req.setValue("multipart/form-data; boundary="+boundary,forHTTPHeaderField:"Content-Type")
        let (raw,resp)=try await api.session.upload(for:req,from:body)
        guard let http=resp as? HTTPURLResponse else{throw PanelAPIError.invalidResponse};guard (200..<300).contains(http.statusCode) else{throw PanelAPIError.http(http.statusCode,"")}
        guard let data=try JSONSerialization.jsonObject(with:raw) as? SvcData,SvcValues.int(data["code"])==200 else{throw SvcProblem("面板未确认导入，请检查证书和私钥是否匹配。")}
    }
}
struct SSLArchiveDoc:FileDocument{
    static var readableContentTypes:[UTType]{[.zip]}
    let data:Data
    init(_ data:Data){self.data=data}
    init(configuration:ReadConfiguration)throws{guard let bytes=configuration.file.regularFileContents else{throw SvcProblem("无效文件")};data=bytes}
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper{FileWrapper(regularFileWithContents:data)}
}
struct SSLSaveArchive:View{
    let api:PanelAPI,id:Int,ca:Bool

    @State private var document:SSLArchiveDoc?
    @State private var exporting=false
    @State private var confirm=false
    @State private var busy=false
    @State private var error:String?
    var body:some View {
        Button{confirm=true}label:{if busy{ProgressView("准备证书包")}else{Label("导出证书文件",systemImage:"square.and.arrow.up")}}.disabled(busy)
        .confirmationDialog("导出证书文件",isPresented:$confirm){Button("导出"){Task{await export()}};Button("取消",role:.cancel){}}message:{Text("导出包可能含私钥。请只存放在您信任的位置。")}
        .fileExporter(isPresented:$exporting,document:document,contentType:.zip,defaultFilename:"\(ca ? "ca":"certificate")-\(id).zip"){result in document=nil;if case .failure(let e)=result{error=e.localizedDescription}}
        .alert("导出失败",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("好"){error=nil}}message:{Text(error ?? "")}
    }
    private func export()async{busy=true;defer{busy=false};do{
        var req=try api.signedRequest("POST",WebWire.base+(ca ? "/ca/download":"/ssl/download"));req.setValue("application/json",forHTTPHeaderField:"Content-Type");req.setValue("application/octet-stream",forHTTPHeaderField:"Accept");req.httpBody=try JSONSerialization.data(withJSONObject:[ca ? "id":"sslId":id])
        let (data,response)=try await api.session.data(for:req);guard let status=(response as? HTTPURLResponse)?.statusCode,(200...299).contains(status),data.starts(with:[0x50,0x4b]) else{throw SvcProblem("面板未返回预期的 ZIP 证书包。")};document=SSLArchiveDoc(data);exporting=true
    }catch{self.error=error.localizedDescription}}
}

private struct CredentialRow: View {
    let tab: String
    let item: SvcData

    var body: some View {
        if tab == "ssl" {
            TimelineView(.everyMinute) { context in
                CertificateSummary(item: item, now: context.date)
            }
        } else {
            HStack(spacing: 12) {
                Image(systemName: tab == "dns" ? "globe" : (tab == "acme" ? "person.crop.circle" : "seal"))
                    .font(.title2).foregroundStyle(tab == "dns" ? Color.monitorBlue : Color.monitorViolet)
                    .frame(width: 28).accessibilityHidden(true)
                SvcRow(item, headline: ["name","email","commonName"], sub: ["type","keyType"])
            }
        }
    }
}

private struct CertificateSummary: View {
    let item: SvcData
    var detailed = false
    var now = Date()
    @Environment(\.dynamicTypeSize) private var size

    private func appearance(_ record: CertificateValidity) -> (String, Color, String) {
        switch record.state {
        case .valid: return ("checkmark.shield.fill", .monitorJade, String(localized: "有效"))
        case .soon: return ("clock.badge.exclamationmark", .monitorOchre, String(localized: "即将到期"))
        case .expired: return ("exclamationmark.shield.fill", .red, String(localized: "已过期"))
        case .failed: return ("xmark.shield.fill", .red, String(localized: "证书异常"))
        case .pending: return ("clock", .monitorBlue, String(localized: "处理中"))
        case .unknown:
            let status = record.expiration == nil ? String(localized: "到期日未知") : record.rawStatus
            return ("shield", .secondary, status.isEmpty ? String(localized: "状态未知") : status)
        }
    }

    private func remaining(_ record: CertificateValidity) -> String? {
        guard let days = record.days, record.state == .valid || record.state == .soon else { return nil }
        if days == 0 { return String(localized: "今天到期") }
        if days == 1 { return String(localized: "明天到期") }
        return String(localized: "剩余 \(days) 天")
    }

    var body: some View {
        let record = CertificateValidity(status: SvcValues.text(item["status"]),
                                         expiry: SvcValues.text(item["expireDate"]), now: now)
        let (symbol, ink, status) = appearance(record)
        let domain = SvcValues.first(item, ["primaryDomain","description","domain"])
        let expiry = record.expiration?.formatted(date: .abbreviated, time: detailed ? .shortened : .omitted)
        let line = [status, expiry].compactMap { $0 }.joined(separator: " · ")
        let layout = size.isAccessibilitySize || detailed
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title2).foregroundStyle(ink).frame(width: 28)
                .accessibilityHidden(true)
            layout {
                VStack(alignment: .leading, spacing: 5) {
                    Text(domain.isEmpty ? "—" : domain).font(.subheadline.weight(.medium))
                        .lineLimit(detailed || size.isAccessibilitySize ? nil : 2)
                        .truncationMode(.middle)
                    Text(line).font(.footnote)
                        .foregroundStyle(record.state == .valid ? Color.secondary : ink)
                    if detailed, record.state == .failed || record.state == .pending || record.state == .unknown {
                        if !record.rawStatus.isEmpty && record.rawStatus != status {
                            Text(record.rawStatus).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let text = remaining(record) {
                    Text(text).font(.footnote.monospacedDigit())
                        .foregroundStyle(record.state == .soon ? ink : Color.secondary)
                        .fixedSize(horizontal: !size.isAccessibilitySize, vertical: true)
                }
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}
