// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct SysSample:Identifiable {
    let id = UUID(); let time:Date; let cpu:Double?; let memory:Double?; let disk:Double?; let received:Double?; let sent:Double?
    var swap: Double?
    var load1: Double?
    var load5: Double?
    var load15: Double?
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
    @State private var metric: MonitorKind = .cpu
    @State private var compare = false
    @Environment(\.accessibilityDifferentiateWithoutColor) private var distinguish
    @State private var interval=1
    @State private var fetchMillis:Int?
    var body:some View { List {
        if current.isEmpty && fail==nil { ProgressView("连接面板…") }
        if let fail { SysNotice(message:fail){reset+=1} }
        if !base.isEmpty || !current.isEmpty {
            Section { overviewSection }
            Section {
                if let seconds = sysInt(current["uptime"]), seconds >= 0 {
                    LabeledContent {
                        Text("\(seconds / 86400) 天 \((seconds % 86400) / 3600) 小时")
                            .foregroundStyle(.secondary).monospacedDigit()
                    } label: { systemLabel("运行时间", "clock", .teal) }
                }
                detailsSection
                hostSection
                ioSection
            }
            resourcesSection
            devicesSection
        }
    }
    .listStyle(.insetGrouped)
    .listSectionSpacing(15)
    .font(.subheadline)
    .scrollContentBackground(.hidden)
    .background { MonitorBackdrop() }
    .contentMargins(.top, 8, for: .scrollContent)
    .navigationTitle(api.server.name)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar { ToolbarItemGroup(placement: .topBarTrailing) {
        Button { running.toggle() } label: {
            Image(systemName: running ? "pause.fill" : "play.fill")
        }
        .accessibilityLabel(running ? Text("暂停刷新") : Text("继续刷新"))
        .accessibilityIdentifier("dashboard.pause")
        Menu {
            Picker("采样间隔", selection: $interval) {
                ForEach([1, 3, 5, 10], id: \.self) { Text("\($0) 秒").tag($0) }
            }
            if metric.comparison != nil {
                Toggle("对比曲线", isOn: $compare)
            }
        } label: { Image(systemName: "ellipsis") }
        .accessibilityLabel("更多")
    } }.task { await readOptions() }.task(id:"\(io)-\(net)-\(reset)-\(phase == .active)-\(isActive)-\(running)-\(interval)") {
        guard phase == .active,isActive else {return}
        // Keep the last graph on screen while paused. Never combine counters across interfaces.
        let source = [io, net]
        if sampledSource != source {
            sampledSource = source
            history = []
            prev = [:]
            prevStamp = nil
            stamp = nil
            fetchMillis = nil
            current = [:]
            base = [:]
        }
        if !running && !current.isEmpty && fail == nil { return }
        await fetch(baseAlso:true)
        guard running else {return}
        while !Task.isCancelled {
            do { try await Task.sleep(for:.seconds(interval)); try Task.checkCancellation() } catch {break}
            await fetch(baseAlso:base.isEmpty)
        }
    }.refreshable { await fetch(baseAlso:true) }
    }
    @State private var sampledSource: [String] = []
    @Environment(\.dynamicTypeSize) private var type
    private var rootDisk: SysObject? {
        let disks = current["diskData"] as? [SysObject] ?? []
        return disks.first { sysText($0["path"]) == "/" } ?? disks.first
    }

    private var overviewSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            identity.padding(.horizontal, 3)
            VStack(alignment: .leading, spacing: 9) {
                focusHeader
                MonitorTrend(history: history, window: window, metric: metric, compare: compare)
                if metric == .cpu {
                    cpuFacts
                }
            }
            .padding(14)
            .monitorSurface(metric.ink, wash: 0.075)
            MetricTiles(history: history, current: current, disk: rootDisk, focus: $metric)
        }
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private var focusHeader: some View {
        let reading = metric == .cpu ? sysNum(current["cpuUsedPercent"]) : history.last.flatMap { metric.reading($0) }
        let text = MonitorNumber.text(reading, rate: metric.isRate)
        return HStack(spacing: 9) {
            Button {
                metric = .cpu
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: metric == .cpu ? "cpu" : "chevron.left.circle.fill").foregroundStyle(Color.monitorBlue)
                    Text("CPU").font(.subheadline.weight(.semibold))
                }
                .frame(minWidth: 48, minHeight: 38, alignment: .leading)
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel("CPU")
                .accessibilityValue(Text(verbatim: MonitorNumber.text(sysNum(current["cpuUsedPercent"]))))
                .accessibilityAddTraits(metric == .cpu ? .isSelected : [])
                .accessibilityIdentifier("metric.cpu")
            if metric != .cpu {
                Text(metric.label).font(.subheadline.weight(.medium)).foregroundStyle(metric.ink)
            }
            Spacer(minLength: 0)
            Text(text).foregroundStyle(metric.ink)
                .font(.system(metric.isRate ? .headline : .title3, design: .rounded, weight: .semibold))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
        }
    }

    @ViewBuilder private var cpuFacts: some View {
        let cores = sysInt(base["cpuLogicalCores"]) ?? sysInt(base["cpuCores"])
        let mhz = sysNum(base["cpuMhz"])
        if cores != nil || mhz != nil || sysNum(current["load1"]) != nil {
            HStack(spacing: 12) {
                if let cores { Text("\(cores) 核") }
                if let mhz, mhz > 0 {
                    Text((mhz / 1000).formatted(.number.precision(.fractionLength(0...2))) + " GHz")
                }
                if let one = sysNum(current["load1"]) {
                    Spacer(minLength: 0)
                    HStack(spacing: 4) { Text("1 分钟负载"); Text(one.formatted(.number.precision(.fractionLength(2)))) }
                }
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    private func systemLabel(_ title: LocalizedStringKey, _ symbol: String, _ ink: Color) -> some View {
        Label {
            Text(title).foregroundStyle(.primary)
        } icon: {
            Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(ink).frame(width: 29, height: 29)
                .background(ink.opacity(0.13), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
        }
        .frame(minHeight: 33)
    }

    private var identity: some View {
        let host = sysText(base["hostname"], "")
        let system = sysText(base["prettyDistro"], sysText(base["os"], sysText(base["platform"], "")))
        let layout = type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            if fail != nil {
                PanelStatus(title: "连接失败", active: false)
            } else if !running {
                Text("已暂停").foregroundStyle(.secondary)
            } else if fetchMillis != nil {
                Image(systemName: distinguish ? "checkmark.circle" : "circle.fill")
                    .font(distinguish ? .caption : .system(size: 7))
                    .foregroundStyle(Color.monitorOnline).accessibilityLabel("在线")
            } else {
                ProgressView().controlSize(.small)
            }
            if !host.isEmpty && host != api.server.name {
                Text(host).lineLimit(2).truncationMode(.middle)
            }
            if !system.isEmpty {
                if !type.isAccessibilitySize && !host.isEmpty && host != api.server.name { Text("·") }
                Text(system).lineLimit(2)
            }
            if let fetchMillis, fail == nil, running {
                if !type.isAccessibilitySize { Text("·") }
                Text("\(fetchMillis) ms").monospacedDigit().fixedSize()
                    .accessibilityLabel("请求耗时 \(fetchMillis) ms")
            }
        }.font(.caption).foregroundStyle(.secondary)
    }

    private var detailsSection: some View {
        DisclosureGroup {
            SysMetric(label:"系统负载", value:sysNum(current["loadUsagePercent"]),
                      detail:["load1","load5","load15"].map{sysText(current[$0])}.joined(separator:" / "))
            SysMetric(label:"内存",value: MonitorValues.memory(current),detail:"\(sysBytes(current["memoryUsed"])) / \(sysBytes(current["memoryTotal"]))")
            if (sysNum(current["swapMemoryTotal"]) ?? 0)>0 {
                SysMetric(label:"交换空间",value: MonitorValues.memory(current, swap: true),detail:"\(sysBytes(current["swapMemoryUsed"])) / \(sysBytes(current["swapMemoryTotal"]))")
            }
            if let root = rootDisk {
                SysMetric(label:"主磁盘",value: MonitorValues.disk(root),detail:"\(sysBytes(root["used"])) / \(sysBytes(root["total"]))")
            }
            if let perCPU=current["cpuPercent"] as? [Any], !perCPU.isEmpty {
                DisclosureGroup("每核 CPU") {
                    ForEach(perCPU.indices,id:\.self) { i in SysMetric(label:"CPU \(i)",value:sysNum(perCPU[i])) }
                }
            }
        } label: { systemLabel("资源详情", "chart.bar.fill", .blue) }
        .accessibilityIdentifier("dashboard.resources")
    }

    @ViewBuilder private var ioSection:some View {
        DisclosureGroup {
            Picker("网卡",selection:$net){ ForEach(Array(Set(["all"]+nets)).sorted(),id:\.self){ Text($0 == "all" ? "全部" : $0).tag($0) } }
            LabeledContent("接收 / 发送",value:rate("netBytesRecv")+" / "+rate("netBytesSent"))
            LabeledContent("已接收 / 已发送",value:sysBytes(current["netBytesRecv"])+" / "+sysBytes(current["netBytesSent"]))
            Picker("磁盘",selection:$io){ ForEach(Array(Set(["all"]+ios)).sorted(),id:\.self){ Text($0 == "all" ? "全部" : $0).tag($0) } }
            LabeledContent("读取 / 写入",value:rate("ioReadBytes")+" / "+rate("ioWriteBytes"))
            LabeledContent("每秒 I/O 次数",value:counterRate("ioCount").map{String(format:"%.1f",$0)} ?? "—"); LabeledContent("平均 I/O 延迟",value:latency)
            NavigationLink("磁盘管理"){ DiskHome(api:api) }
        } label: { systemLabel("网络与磁盘 I/O", "arrow.up.arrow.down", .orange) }
    }

    private func countRow(_ key: String, _ title: LocalizedStringKey, _ icon: String, _ color: Color) -> some View {
        LabeledContent {
            Text(sysText(base[key], "—")).monospacedDigit().foregroundStyle(.secondary)
        } label: {
            Label { Text(title).foregroundStyle(.primary) } icon: {
                Image(systemName: icon).foregroundStyle(color)
                    .frame(width: 29).accessibilityHidden(true)
            }
        }
        .frame(minHeight: 32)
    }

    @ViewBuilder private var resourcesSection: some View {
        Section("资源") {
            if sysInt(base["websiteNumber"]) != nil {
                NavigationLink { WebsiteHome(api: api) } label: {
                    countRow("websiteNumber", "网站", "globe", .monitorBlue)
                }
            }
            if sysInt(base["databaseNumber"]) != nil {
                NavigationLink { DatabaseHome(api: api) } label: {
                    countRow("databaseNumber", "数据库", "cylinder.split.1x2", .monitorViolet)
                }
            }
            if sysInt(base["cronjobNumber"]) != nil {
                NavigationLink { CronHome(api: api) } label: {
                    countRow("cronjobNumber", "计划任务", "calendar", .monitorOchre)
                }
            }
            if sysInt(base["appInstalledNumber"]) != nil {
                NavigationLink { AppsHome(api: api, installed: true) } label: {
                    countRow("appInstalledNumber", "已安装应用", "square.grid.2x2", .monitorBlue)
                }
            }
            if sysInt(base["agentNumber"]) != nil {
                countRow("agentNumber", "节点", "network", .monitorJade)
            }
        }
    }
    private var hostReadings: SysObject {
        var values = current
        for key in ["memoryFree", "memoryAvailable", "memoryCache"] {
            if let bytes = sysNum(current[key]) { values[key] = MonitorNumber.bytes(bytes) }
        }
        return values
    }

    private var hostSection: some View {
        DisclosureGroup {
            SysFacts(obj:PanelHostFields.normalized(base),keys:[("ipV4Addr","IPv4"),("kernelArch","架构"),("cpuModelName","处理器"),("cpuCores","物理核"),("cpuLogicalCores","逻辑核"),("kernelVersion","内核"),("virtualizationSystem","虚拟化"),("cpuMhz","CPU MHz"),("systemProxy","系统代理")])
            SysFacts(obj:hostReadings,keys:[("timeSinceUptime","启动时间"),("procs","进程数"),("load1","1 分钟负载"),("load5","5 分钟负载"),("load15","15 分钟负载"),("cpuTotal","CPU 总数"),("memoryFree","空闲内存"),("memoryAvailable","可用内存"),("memoryCache","缓存")])
        } label: { systemLabel("主机信息", "server.rack", .indigo) }
        .accessibilityIdentifier("dashboard.host")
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
            if let prior = prevStamp, now.timeIntervalSince(prior) > Double(max(3, interval * 3))
                || (sysInt(fresh["uptime"]) ?? Int.max) < (sysInt(prev["uptime"]) ?? 0) {
                history = []; prev = [:]; prevStamp = nil
            }
            history.removeAll{now.timeIntervalSince($0.time)>65}
            history.append(SysSample(time: now, cpu: sysNum(fresh["cpuUsedPercent"]),
                                     memory: MonitorValues.memory(fresh), disk: MonitorValues.disk(rootDisk),
                                     received: counterRate("netBytesRecv"), sent: counterRate("netBytesSent"),
                                     swap: MonitorValues.memory(fresh, swap: true), load1: sysNum(fresh["load1"]),
                                     load5: sysNum(fresh["load5"]), load15: sysNum(fresh["load15"])))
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
