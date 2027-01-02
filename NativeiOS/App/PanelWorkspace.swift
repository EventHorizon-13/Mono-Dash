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
    var symbol: MonoIcon {switch self{
        case .apps:.app;case .certificates:.shield;case .runtimes:.box;case .databases:.db;case .terminal:.terminal;case .supervisor:.wave;case .cron:.clock;case .backup:.disk;case .snapshots:.snap;case .panel:.tune;case .logs:.listBox;case .firewall:.shieldOutline;case .process:.cpu;case .ssh:.key;case .disks:.disk;case .toolbox:.tools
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
            Tab("概览",image: MonoIcon.wave.asset,value:.overview){navigation{DashboardHome(api:api,isActive:tab == .overview)}}
            Tab("网站",image: MonoIcon.globe.asset,value:.sites){navigation{WebsiteHome(api:api)}}
            Tab("文件",image: MonoIcon.folder.asset,value:.files){navigation{FilesHome(api:api)}}
            Tab("容器",image: MonoIcon.box.asset,value:.containers){navigation{ContainersHome(api:api)}}
            Tab("更多",image: MonoIcon.more.asset,value:.more){
                NavigationStack(path:$morePath) { more.toolbar { exitToolbar } }.tint(Color.monitorBlue)
            }
        }.tabBarMinimizeBehavior(.never).tint(Color.monitorRose)
    }
    func navigation<Content:View>(@ViewBuilder _ content:()->Content)->some View {
        NavigationStack{
            content().toolbar { exitToolbar }
        }.tint(Color.monitorBlue)
    }
    @ToolbarContentBuilder private var exitToolbar:some ToolbarContent {
        ToolbarItem(placement:.topBarLeading) {
            Button("切换服务器",image: MonoIcon.back.resource,action:exit)
                .tint(Color.monitorNavigation)
                .accessibilityIdentifier("workspace.exit")
        }
    }
    @Environment(\.dynamicTypeSize) private var type
    private var more: some View {
        List {
            destinations("常用", [.terminal, .process, .disks, .logs])
            destinations("服务", [.apps, .certificates, .runtimes, .databases])
            destinations("主机", [.supervisor, .firewall, .ssh, .toolbox])
            destinations("运维", [.cron, .backup, .snapshots, .panel])
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(18)
        .contentMargins(.top, 8, for: .scrollContent)
        .navigationTitle("更多")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: PanelRoute.self) { $0.screen(api) }
    }

    private func destinations(_ title: LocalizedStringKey, _ routes: [PanelRoute]) -> some View {
        let count = type.isAccessibilitySize ? 1 : (type > .large ? 2 : 4)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: count)
        return Section {
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(routes) { route in
                    Button { morePath.append(route) } label: {
                        if type.isAccessibilitySize {
                            PanelDestination(title: route.label, symbol: route.symbol)
                                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        } else {
                            VStack(spacing: 8) {
                                PanelSymbol(name: route.symbol, size: 37)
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
            .padding(.vertical, 6)
            .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
        } header: {
            Text(title).textCase(nil)
        }
    }
}
