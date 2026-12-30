// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import Charts

struct SysSample:Identifiable {
    let id = UUID(); let time:Date; let cpu:Double?; let memory:Double?; let received:Double?; let sent:Double?
}
struct DashboardHome:View {
    let api:PanelAPI
    var isActive=true
    @Environment(\.scenePhase) private var phase
    @State private var base:SysObject=[:]
    @State private var current:SysObject=[:]
    @State private var history:[SysSample]=[]
    @State private var prev:SysObject=[:]
    @State private var stamp:Date?
    @State private var prevStamp:Date?
    @State private var fail:String?
    @State private var io="all"
    @State private var net="all"
    @State private var ios:[String]=[]
    @State private var nets:[String]=[]
    @State private var reset=0
    @State private var running=true
    @State private var serial=0
    @State private var networkChart=false
    @State private var interval=1
    @State private var fetchMillis:Int?
    var body:some View { List {
        if current.isEmpty && fail==nil { ProgressView("连接面板…") }
        if let fail { SysNotice(message:fail){reset+=1} }
        if !base.isEmpty || !current.isEmpty {
            overviewSection
            chartsSection
            ioSection
            resourcesSection
            hostSection
            devicesSection
        }
    }.navigationTitle("概览").toolbar { ToolbarItem(placement:.topBarTrailing){
        Button { running.toggle() } label:{ Image(systemName:running ? "pause.circle":"play.circle") }.accessibilityLabel(running ? "暂停刷新":"继续刷新")
        Menu {Picker("刷新频率",selection:$interval){ForEach([1,3,5,10],id:\.self){Text("\($0) 秒").tag($0)}}} label:{Image(systemName:"clock.arrow.2.circlepath")}.accessibilityLabel("采样间隔")
    } }.task { await readOptions() }.task(id:"\(io)-\(net)-\(reset)-\(phase == .active)-\(isActive)-\(running)-\(interval)") {
        guard phase == .active,isActive else {return}
        history=[]; prev=[:]; prevStamp=nil; stamp=nil
        await fetch(baseAlso:true)
        guard running else {return}
        while !Task.isCancelled {
            do { try await Task.sleep(for:.seconds(interval)); try Task.checkCancellation() } catch {break}
            await fetch(baseAlso:base.isEmpty)
        }
    }.refreshable { await fetch(baseAlso:true) }
    }
    @ViewBuilder private var overviewSection:some View {
        Section {
            VStack(alignment:.leading,spacing:6) { Label(sysText(base["hostname"]),systemImage:"server.rack").font(.title2.bold())
                if !api.server.name.isEmpty,api.server.name != sysText(base["hostname"]){Text(api.server.name).font(.subheadline).foregroundStyle(.secondary)}
                Text(sysText(base["prettyDistro"],sysText(base["os"],sysText(base["platform"])))).foregroundStyle(.secondary)
                if let up=sysInt(current["uptime"]),up>=0 {Text("已运行 \(up/86400) 天 \((up%86400)/3600) 小时").font(.caption).foregroundStyle(.secondary)}
                if let fetchMillis {Text("请求耗时 \(fetchMillis) ms").font(.caption.monospacedDigit()).foregroundStyle(.secondary)}
                if let stamp { Text("更新于 \(stamp.formatted(date:.omitted,time:.standard))").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
            }.padding(.vertical,5)
            SysMetric(label:"CPU",value:sysNum(current["cpuUsedPercent"]));SysMetric(label:"系统负载",value:sysNum(current["loadUsagePercent"]),detail:["load1","load5","load15"].map{sysText(current[$0])}.joined(separator:" / "))
            SysMetric(label:"内存",value:sysNum(current["memoryUsedPercent"]),detail:"\(sysBytes(current["memoryUsed"])) / \(sysBytes(current["memoryTotal"]))")
            if (sysNum(current["swapMemoryTotal"]) ?? 0)>0 {SysMetric(label:"交换空间",value:sysNum(current["swapMemoryUsedPercent"]),detail:"\(sysBytes(current["swapMemoryUsed"])) / \(sysBytes(current["swapMemoryTotal"]))")}
            if let disks=current["diskData"] as? [SysObject],let root=(disks.first{sysText($0["path"])=="/"} ?? disks.first){SysMetric(label:"主磁盘",value:sysNum(root["usedPercent"]),detail:"\(sysBytes(root["used"])) / \(sysBytes(root["total"]))")}
            if let perCPU=current["cpuPercent"] as? [Any],!perCPU.isEmpty{
                DisclosureGroup("每核 CPU"){ForEach(perCPU.indices,id:\.self){i in SysMetric(label:"CPU \(i)",value:sysNum(perCPU[i]))}}
            }
        }
    }
    @ViewBuilder private var chartsSection:some View {
        Section("最近趋势") {
            Picker("图表",selection:$networkChart){Text("资源").tag(false);Text("网速").tag(true)}.pickerStyle(.segmented)
            if networkChart { Chart(history) { sample in
                if let v=sample.received {LineMark(x:.value("时间",sample.time),y:.value("KiB/s",v/1024)).foregroundStyle(by:.value("方向","下载"))}
                if let v=sample.sent {LineMark(x:.value("时间",sample.time),y:.value("KiB/s",v/1024)).foregroundStyle(by:.value("方向","上传"))}
            }.chartXScale(domain:window).chartForegroundStyleScale(["下载":Color.accentColor,"上传":Color.secondary]).chartYAxisLabel("KiB/s").frame(height:148).accessibilityLabel("收发流量速率") }
            else {Chart(history) { sample in
                if let v=sample.cpu { LineMark(x:.value("时间",sample.time),y:.value("占用",v)).foregroundStyle(by:.value("资源","CPU")) }
                if let v=sample.memory { LineMark(x:.value("时间",sample.time),y:.value("占用",v)).foregroundStyle(by:.value("资源","内存")) }
            }.chartXScale(domain:window).chartYScale(domain:0.0...100.0).chartForegroundStyleScale(["CPU":Color.accentColor,"内存":Color.secondary]).frame(height:148).accessibilityLabel("最近的 CPU 和内存占用百分比") }
        }
    }
    @ViewBuilder private var ioSection:some View {
        Section("网络与磁盘 I/O") {
            Picker("网卡",selection:$net){ ForEach(Array(Set(["all"]+nets)).sorted(),id:\.self){ Text($0 == "all" ? "全部" : $0).tag($0) } }
            LabeledContent("接收 / 发送",value:rate("netBytesRecv")+" / "+rate("netBytesSent"))
            LabeledContent("已接收 / 已发送",value:sysBytes(current["netBytesRecv"])+" / "+sysBytes(current["netBytesSent"]))
            Picker("磁盘",selection:$io){ ForEach(Array(Set(["all"]+ios)).sorted(),id:\.self){ Text($0 == "all" ? "全部" : $0).tag($0) } }
            LabeledContent("读取 / 写入",value:rate("ioReadBytes")+" / "+rate("ioWriteBytes"))
            LabeledContent("每秒 I/O 次数",value:counterRate("ioCount").map{String(format:"%.1f",$0)} ?? "—"); LabeledContent("平均 I/O 延迟",value:latency)
            NavigationLink("磁盘管理"){ DiskHome(api:api) }
        }
    }
    @ViewBuilder private var resourcesSection:some View {
        Section("资源") { SysFacts(obj:base,keys:[("websiteNumber","网站"),("databaseNumber","数据库"),("cronjobNumber","计划任务"),("appInstalledNumber","已安装应用"),("agentNumber","节点")]) }
    }
    @ViewBuilder private var hostSection:some View {
        Section("主机") {
            SysFacts(obj:base,keys:[("ipV4Addr","IPv4"),("kernelArch","架构"),("cpuModelName","处理器"),("cpuCores","物理核"),("cpuLogicalCores","逻辑核"),("kernelVersion","内核"),("virtualizationSystem","虚拟化"),("cpuMhz","CPU MHz"),("systemProxy","系统代理")]); SysFacts(obj:current,keys:[("timeSinceUptime","启动时间"),("procs","进程数"),("load1","1 分钟负载"),("load5","5 分钟负载"),("load15","15 分钟负载"),("cpuTotal","CPU 总数"),("memoryFree","空闲内存（字节）"),("memoryAvailable","可用内存（字节）"),("memoryCache","缓存（字节）")])
        }
    }
    @ViewBuilder private var devicesSection:some View {
        ForEach(["topCPUItems","topMemItems","gpuData","xpuData","diskData"],id:\.self) { key in
            if let arr=current[key] as? [SysObject], !arr.isEmpty {
                Section(["topCPUItems":"CPU 占用排行","topMemItems":"内存占用排行","gpuData":"GPU","xpuData":"XPU","diskData":"文件系统"][key] ?? "") {
                    ForEach(arr.indices,id:\.self){ i in deviceRow(arr[i],key) }
                }
            }
        }
    }
    @ViewBuilder private func deviceRow(_ d:SysObject,_ key:String)->some View {
        switch key {
        case "diskData":
            VStack(alignment:.leading,spacing:6){SysMetric(label:sysText(d["path"]),value:sysNum(d["usedPercent"]),detail:"\(sysBytes(d["used"])) / \(sysBytes(d["total"]))")
                Text([sysText(d["device"],""),sysText(d["type"] ?? d["fsType"],"")].filter{!$0.isEmpty}.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)
                SysMetric(label:"Inode 使用率",value:sysNum(d["inodesUsedPercent"]),detail:"可用 \(sysText(d["inodesFree"]))")
            }
        case "topCPUItems","topMemItems": LabeledContent { Text(key == "topCPUItems" ? "\(sysText(d["percent"]))%" : sysBytes(d["memory"])).monospacedDigit() } label:{
            SysListLabel(title:sysText(d["name"]),detail:"PID \(sysText(d["pid"])) · \(sysText(d["user"]))")
        }
        default: VStack(alignment:.leading,spacing:4) {
            Text("#\(sysText(d["index"] ?? d["deviceID"])) \(sysText(d["productName"] ?? d["deviceName"]))").font(.headline)
            if key=="gpuData"{SysMetric(label:"GPU 使用率",value:sysNum(d["gpuUtil"]));SysMetric(label:"显存占用",value:sysNum(d["memoryUsage"]),detail:"\(sysText(d["memUsed"])) / \(sysText(d["memTotal"]))")}
            else{SysMetric(label:"显存占用",value:sysNum(d["memoryUtil"]),detail:"\(sysText(d["memoryUsed"])) / \(sysText(d["memory"]))")}
            SysFacts(obj:d,keys:[("temperature","温度"),("powerUsage","功耗"),("power","功耗"),("fanSpeed","风扇转速")])
        }
        }
    }
    private var window:ClosedRange<Date>{let end=stamp ?? Date();return end.addingTimeInterval(-65)...end}
    private func counterRate(_ key:String)->Double?{
        guard let stamp,let prevStamp else{return nil};return SysCounters.rate(previous:prev[key],current:current[key],seconds:stamp.timeIntervalSince(prevStamp))
    }
    private func rate(_ key:String)->String {counterRate(key).map {sysBytes($0)+"/s"} ?? "—"}
    private var latency:String {
        guard let reads=counterRate("ioReadTime"),let writes=counterRate("ioWriteTime"),let ops=counterRate("ioCount"),ops>0 else{return "—"}
        return String(format:"%.2f ms",(reads+writes)/ops)
    }
    @MainActor private func readOptions()async {
        if let a=try? await sysPath("GET","hosts/monitor/iooptions",api) as? [String] { ios=a }
        if let a=try? await sysPath("GET","hosts/monitor/netoptions",api) as? [String] { nets=a }
    }
    @MainActor private func fetch(baseAlso:Bool)async {
        serial+=1; let num=serial
        let esc=CharacterSet.alphanumerics.union(CharacterSet(charactersIn:"-_.~"))
        let tail=(io.addingPercentEncoding(withAllowedCharacters:esc) ?? "all")+"/"+(net.addingPercentEncoding(withAllowedCharacters:esc) ?? "all")
        do {
            if baseAlso { let data=try sysObj(await sysPath("GET","dashboard/base/"+tail,api)); try Task.checkCancellation(); guard num==serial else{return}; base=data; if current.isEmpty,let cached=data["currentInfo"] as? SysObject { current=cached } }
            let began=ContinuousClock.now; let fresh=try sysObj(await sysPath("GET","dashboard/current/"+tail,api)); try Task.checkCancellation(); guard num==serial else{return}
            let span=began.duration(to:.now).components;fetchMillis=Int(span.seconds*1000 + span.attoseconds/1_000_000_000_000_000);prev=current; prevStamp=stamp; let now=Date(); current=fresh; stamp=now; fail=nil
            if let prevStamp,now.timeIntervalSince(prevStamp)>Double(max(2,interval*2)){history=[]}
            history.removeAll{now.timeIntervalSince($0.time)>65}
            history.append(SysSample(time:now,cpu:sysNum(fresh["cpuUsedPercent"]),memory:sysNum(fresh["memoryUsedPercent"]),received:counterRate("netBytesRecv"),sent:counterRate("netBytesSent")))
            if history.count>75 { history.removeFirst(history.count-75) }
        } catch { if !Task.isCancelled && num==serial {fail=error.localizedDescription} }
    }
}

struct DiskHome:View {
    let api:PanelAPI
    @State private var data:SysObject=[:]
    @State private var fail:String?
    @State private var revision=0
    @State private var pending:SysConfirmation?
    var body:some View {
        List {
            if let fail { SysNotice(message:fail) {revision+=1} }
            else if data.isEmpty { ProgressView("读取磁盘…") }
            if !data.isEmpty {
                Section("总览"){LabeledContent("磁盘数",value:sysText(data["totalDisks"])); LabeledContent("总容量",value:sysBytes(data["totalCapacity"]))}
                ForEach(["disks","unpartitionedDisks"],id:\.self){k in
                    if let list=data[k] as? [SysObject],!list.isEmpty {
                        Section(k=="disks" ? "磁盘":"未分区磁盘") {
                            ForEach(list.indices,id:\.self){i in
                                let disk=list[i]
                                NavigationLink {
                                    List {
                                        info(disk)
                                        if let parts=disk["partitions"] as? [SysObject] { ForEach(parts.indices,id:\.self){j in Section("分区 \(j+1)"){info(parts[j])}} }
                                    }.navigationTitle(sysText(disk["device"])).sysActions($pending)
                                } label:{ SysListLabel(title:sysText(disk["device"] ?? disk["name"]),detail:[sysText(disk["size"],""),sysText(disk["mountPoint"],"")].filter{!$0.isEmpty}.joined(separator:" · "),symbol:"internaldrive") }
                            }
                        }
                    }
                }
            }
        }.navigationTitle("磁盘").refreshable{await load()}.task(id:revision){await load()}
    }
    @ViewBuilder private func info(_ o:SysObject)->some View {
        SysFacts(obj:o,keys:[("device","设备"),("size","容量"),("used","已用"),("avail","可用"),("mountPoint","挂载点"),("filesystem","文件系统")])
        if let n=sysNum(o["usePercent"]) {SysMetric(label:"占用",value:n)}
        let point=sysText(o["mountPoint"],"")
        if o["isMounted"] as? Bool == true && o["isSystem"] as? Bool == false && point.hasPrefix("/") && point != "/" {
            Button("卸载卷",role:.destructive){ pending=SysConfirmation(title:"卸载 \(point)？",details:"此卷将不再可用。请先停止使用它的任务。"){
                _=try await sysPath("POST","hosts/disks/unmount",api,["mountPoint":point]); await load()
            }}
        }
    }
    @MainActor private func load() async { do {data=try sysObj(await sysPath("GET","hosts/disks",api));fail=nil} catch{if !Task.isCancelled{fail=error.localizedDescription}} }
}
