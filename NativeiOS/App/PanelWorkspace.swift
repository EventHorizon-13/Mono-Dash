// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
private enum PanelTab:Hashable {case overview,sites,files,containers,more}
private enum PanelRoute:String, CaseIterable, Identifiable {
    case apps,certificates,runtimes,databases,terminal,supervisor,cron,backup,snapshots,panel,logs,firewall,process,ssh,disks,toolbox
    var id:Self{self}
    var label:LocalizedStringKey {
        switch self {
        case .apps:"应用商店"; case .certificates:"证书"; case .runtimes:"运行环境"; case .databases:"数据库"; case .terminal:"终端";case .supervisor:"进程守护";case .cron:"计划任务";case .backup:"备份账号";case .snapshots:"快照";case .panel:"面板设置";case .logs:"日志";case .firewall:"防火墙";case .process:"进程";case .ssh:"SSH";case .disks:"磁盘";case .toolbox:"工具箱"
        }
    }
    var symbol:String {switch self{
        case .apps:"square.grid.2x2";case .certificates:"checkmark.seal";case .runtimes:"shippingbox";case .databases:"cylinder";case .terminal:"terminal";case .supervisor:"waveform.path.ecg";case .cron:"clock";case .backup:"externaldrive";case .snapshots:"camera.viewfinder";case .panel:"switch.2";case .logs:"list.bullet.rectangle";case .firewall:"shield.lefthalf.filled";case .process:"cpu";case .ssh:"key.horizontal";case .disks:"internaldrive";case .toolbox:"wrench.adjustable"
    }}
    @ViewBuilder func screen(_ api:PanelAPI)->some View {
        switch self {
        case .apps: AppsHome(api:api); case .certificates: SSLHome(api:api);case .runtimes: RuntimeHome(api:api);case .databases: DatabaseHome(api:api);case .terminal:TerminalHome(api:api);case .supervisor: SupervisorHome(api:api);case .cron:CronHome(api:api);case .backup:BackupHome(api:api);case .snapshots:SnapshotHome(api:api);case .panel:PanelHome(api:api);case .logs:LogsHome(api:api);case .firewall:FirewallHome(api:api);case .process:ProcessHome(api:api);case .ssh:SSHHome(api:api);case .disks:DiskHome(api:api);case .toolbox:ToolboxHome(api:api)
        }
    }
}
struct PanelWorkspace:View {
    let api:PanelAPI; let exit:()->Void
    @State private var tab:PanelTab
    @State private var morePath:[PanelRoute]
    init(api:PanelAPI, shortcut:ProfileShortcut? = nil, exit:@escaping () -> Void) {
        self.api=api; self.exit=exit
        let firstTab:PanelTab
        let route:PanelRoute?
        switch shortcut {
        case .websites: firstTab = .sites; route=nil
        case .apps: firstTab = .more; route = .apps
        case .databases: firstTab = .more; route = .databases
        case .tasks: firstTab = .more; route = .cron
        case nil: firstTab = .overview; route=nil
        }
        _tab=State(initialValue:firstTab)
        _morePath=State(initialValue:route.map{[$0]} ?? [])
    }
    var body:some View{
        TabView(selection:$tab){
            Tab("概览",systemImage:"waveform.path.ecg",value:.overview){navigation{DashboardHome(api:api,isActive:tab == .overview)}}
            Tab("网站",systemImage:"globe",value:.sites){navigation{WebsiteHome(api:api)}}
            Tab("文件",systemImage:"folder",value:.files){navigation{FilesHome(api:api)}}
            Tab("容器",systemImage:"shippingbox",value:.containers){navigation{ContainersHome(api:api)}}
            Tab("更多",systemImage:"ellipsis",value:.more){
                NavigationStack(path:$morePath) { more.toolbar { exitToolbar } }.tint(Color.monitorBlue)
            }
        }.tabBarMinimizeBehavior(.onScrollDown).tint(Color.primary)
    }
    func navigation<Content:View>(@ViewBuilder _ content:()->Content)->some View {
        NavigationStack{
            content().toolbar { exitToolbar }
        }.tint(Color.monitorBlue)
    }
    @ToolbarContentBuilder private var exitToolbar:some ToolbarContent {
        ToolbarItem(placement:.topBarLeading) {
            Button("切换服务器",systemImage:"chevron.left",action:exit).accessibilityIdentifier("workspace.exit")
        }
    }
    @Environment(\.dynamicTypeSize) private var type
    private var more: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                destinations("常用", [.terminal, .process, .disks, .logs])
                destinations("服务", [.apps, .certificates, .runtimes, .databases])
                destinations("主机", [.supervisor, .firewall, .ssh, .toolbox])
                destinations("运维", [.cron, .backup, .snapshots, .panel])
            }
            .frame(maxWidth: 720)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .frame(maxWidth: .infinity)
        }
        .background(Color.monitorPaper)
        .navigationTitle("更多")
        .navigationDestination(for: PanelRoute.self) { $0.screen(api) }
    }

    private func destinations(_ title: LocalizedStringKey, _ routes: [PanelRoute]) -> some View {
        let count = type.isAccessibilitySize ? 1 : (type > .large ? 2 : 4)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: count)
        return VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline).foregroundStyle(.secondary).padding(.leading, 4).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(routes) { route in
                    NavigationLink(value: route) {
                        if type.isAccessibilitySize {
                            PanelDestination(title: route.label, symbol: route.symbol)
                                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        } else {
                            VStack(spacing: 8) {
                                PanelSymbol(name: route.symbol, size: 42)
                                Text(route.label).font(.footnote.weight(.medium)).foregroundStyle(.primary)
                                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, minHeight: 72)
                            .contentShape(Rectangle())
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("route.\(route.rawValue)")
                }
            }
            .padding(.bottom, 16)
            .overlay(alignment: .bottom) { Divider() }
        }
    }
}
