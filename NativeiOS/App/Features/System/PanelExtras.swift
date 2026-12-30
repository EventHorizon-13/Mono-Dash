// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SysPanelAPIInfo:View{
    let api:PanelAPI
    @State private var masked="",err:String?,copied=false,pending:SysConfirmation?
    var body:some View{Form{
        if let err{SysNotice(message:err)}
        Section{LabeledContent("API 密钥",value:masked.isEmpty ? "—":masked)
            Button(copied ? "已复制到本机剪贴板":"复制密钥"){pending=SysConfirmation(title:"复制面板密钥？",details:"仅复制到本机剪贴板，60 秒后过期。不要发送给别人。",destructive:false){
                let key=try ServerStore().key(for:api.server.id)
                UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier:key]],options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(60)]);copied=true
            }}.disabled(masked.isEmpty)
        } header:{Text("本机凭据")} footer:{Text("密钥和权限由服务器管理。此处不会重置远程密钥。")}
    }.privacySensitive().navigationTitle("API 接口").sysActions($pending).task{do{
        let key=try ServerStore().key(for:api.server.id);masked=key.count>8 ? "\(key.prefix(3))••••\(key.suffix(3))":"••••••••";err=nil
    }catch{err=error.localizedDescription}}}
}
struct SysPanelAbout:View{
    var body:some View{List{
        Section{VStack(alignment:.leading,spacing:6){Label("1Panel",systemImage:"server.rack").font(.title.bold());Text("Linux 服务器管理面板").foregroundStyle(.secondary)}.padding(.vertical,6)}
        Section("官方资源"){
            Link("文档",destination:URL(string:"https://docs.1panel.pro")!)
            Link("开源项目",destination:URL(string:"https://github.com/1Panel-dev/1Panel")!)
            Link("社区讨论",destination:URL(string:"https://github.com/1Panel-dev/1Panel/discussions")!)
            Link("问题反馈",destination:URL(string:"https://github.com/1Panel-dev/1Panel/issues")!)
        }
    }.navigationTitle("关于 1Panel")}
}

