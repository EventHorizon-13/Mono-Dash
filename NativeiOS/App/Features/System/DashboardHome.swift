// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct SysSample:Identifiable {
    let id = UUID(); let time:Date; let cpu:Double?; let memory:Double?; let disk:Double?; let received:Double?; let sent:Double?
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
    .listSectionSpacing(18)
    .contentMargins(.top, 8, for: .scrollContent)
    .navigationTitle(api.server.name)
    .navigationBarTitleDisplayMode(.large)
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
        VStack(alignment: .leading, spacing: 0) {
            identity.padding(.bottom, 22)
            readings([.cpu, .memory, .disk])
            MonitorTrend(history: history, window: window, metric: metric, compare: compare)
                .padding(.top, 23).padding(.bottom, 18)
            Divider()
            readings([.download, .upload]).padding(.top, 16)
        }
        .padding(.vertical, 10)
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
    }

    private func systemLabel(_ title: LocalizedStringKey, _ symbol: String, _ ink: Color) -> some View {
        Label {
            Text(title).foregroundStyle(.primary)
        } icon: {
            Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(.white).frame(width: 29, height: 29)
                .background(ink, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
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
        }.font(.subheadline).foregroundStyle(.secondary)
    }

    private func readings(_ kinds: [MonitorKind]) -> some View {
        let layout = type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return layout {
            ForEach(kinds) { kind in
                metricButton(kind)
            }
        }
    }

    private func number(_ kind: MonitorKind) -> Double? {
        switch kind {
        case .cpu: sysNum(current["cpuUsedPercent"])
        case .memory: sysNum(current["memoryUsedPercent"])
        case .disk: sysNum(rootDisk?["usedPercent"])
        case .download: counterRate("netBytesRecv")
        case .upload: counterRate("netBytesSent")
        }
    }

    private func metricButton(_ kind: MonitorKind) -> some View {
        let active = metric == kind
        let value = number(kind)
        let (digits, unit) = MonitorNumber.parts(value, rate: kind.isRate)
        return Button {
            metric = kind
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 5) {
                    if distinguish && active {
                        Image(systemName: "checkmark").foregroundStyle(kind.ink)
                    } else if kind.isRate {
                        Image(systemName: kind == .download ? "arrow.down" : "arrow.up")
                            .foregroundStyle(kind.ink)
                    } else {
                        Image(systemName: kind == .cpu ? "cpu" : (kind == .memory ? "memorychip" : "internaldrive"))
                            .foregroundStyle(kind.ink).accessibilityHidden(true)
                    }
                    Text(kind.label).foregroundStyle(active ? kind.ink : Color.secondary)
                }
                .font(.subheadline.weight(active ? .semibold : .regular))
                MonitorNumber(value: value, rate: kind.isRate, emphasis: active ? kind.ink : nil)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(kind.label))
        .accessibilityValue(Text(verbatim: digits + unit))
        .accessibilityHint("查看趋势")
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("metric." + kind.rawValue)
    }

    private var detailsSection: some View {
        DisclosureGroup {
            SysMetric(label:"系统负载", value:sysNum(current["loadUsagePercent"]),
                      detail:["load1","load5","load15"].map{sysText(current[$0])}.joined(separator:" / "))
            SysMetric(label:"内存",value:sysNum(current["memoryUsedPercent"]),detail:"\(sysBytes(current["memoryUsed"])) / \(sysBytes(current["memoryTotal"]))")
            if (sysNum(current["swapMemoryTotal"]) ?? 0)>0 {
                SysMetric(label:"交换空间",value:sysNum(current["swapMemoryUsedPercent"]),detail:"\(sysBytes(current["swapMemoryUsed"])) / \(sysBytes(current["swapMemoryTotal"]))")
            }
            if let root = rootDisk {
                SysMetric(label:"主磁盘",value:sysNum(root["usedPercent"]),detail:"\(sysBytes(root["used"])) / \(sysBytes(root["total"]))")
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
    private var hostSection: some View {
        DisclosureGroup {
            SysFacts(obj:base,keys:[("ipV4Addr","IPv4"),("kernelArch","架构"),("cpuModelName","处理器"),("cpuCores","物理核"),("cpuLogicalCores","逻辑核"),("kernelVersion","内核"),("virtualizationSystem","虚拟化"),("cpuMhz","CPU MHz"),("systemProxy","系统代理")]); SysFacts(obj:current,keys:[("timeSinceUptime","启动时间"),("procs","进程数"),("load1","1 分钟负载"),("load5","5 分钟负载"),("load15","15 分钟负载"),("cpuTotal","CPU 总数"),("memoryFree","空闲内存（字节）"),("memoryAvailable","可用内存（字节）"),("memoryCache","缓存（字节）")])
        } label: { systemLabel("主机信息", "server.rack", .indigo) }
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
            if let prior = prevStamp, now.timeIntervalSince(prior) > Double(max(2, interval * 2)) {
                history = []; prev = [:]; prevStamp = nil
            }
            history.removeAll{now.timeIntervalSince($0.time)>65}
            history.append(SysSample(time:now,cpu:sysNum(fresh["cpuUsedPercent"]),memory:sysNum(fresh["memoryUsedPercent"]),disk:sysNum(rootDisk?["usedPercent"]),received:counterRate("netBytesRecv"),sent:counterRate("netBytesSent")))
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
