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
    @State private var tab:PanelTab = .overview
    var body:some View{
        TabView(selection:$tab){
            Tab("概览",systemImage:"gauge.with.dots.needle.50percent",value:.overview){navigation{DashboardHome(api:api)}}
            Tab("网站",systemImage:"globe",value:.sites){navigation{WebsiteHome(api:api)}}
            Tab("文件",systemImage:"folder",value:.files){navigation{FilesHome(api:api)}}
            Tab("容器",systemImage:"shippingbox",value:.containers){navigation{ContainersHome(api:api)}}
            Tab("更多",systemImage:"ellipsis",value:.more){navigation{more}}
        }.tabBarMinimizeBehavior(.onScrollDown)
    }
    func navigation<Content:View>(@ViewBuilder _ content:()->Content)->some View {
        NavigationStack{
            content().toolbar{
                ToolbarItem(placement:.topBarLeading){
                    Button("切换服务器",systemImage:"server.rack",action:exit).accessibilityIdentifier("workspace.exit")
                }
            }
        }
    }
    var more:some View {
        List {
            Section("服务"){ entries([.apps,.certificates,.runtimes,.databases]) }
            Section("主机"){entries([.terminal,.process,.supervisor,.firewall,.ssh,.disks,.toolbox])}
            Section("运维"){entries([.cron,.backup,.snapshots,.logs,.panel])}
        }
        .navigationTitle("更多")
        .navigationDestination(for:PanelRoute.self){$0.screen(api)}
    }
    private func entries(_ routes:[PanelRoute])->some View {
        ForEach(routes){route in
            NavigationLink(value:route){Label(route.label,systemImage:route.symbol)}.accessibilityIdentifier("route.\(route.rawValue)")
        }
    }
}
