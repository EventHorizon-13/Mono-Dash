// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct SysTargetChoice:Identifiable {let id:String,label:String}
struct SysTargetList:View{
    let api:PanelAPI;let title:String;let kind:String;var dbType="mysql";var multiple=true;var allowAll=false
    @Binding var ids:String
    @State private var options:[SysTargetChoice]=[]
    @State private var err:String?
    @State private var busy=false
    @State private var query=""
    @State private var gen=0
    @State private var page=1
    @State private var more=false
    private var chosen:[String]{ids.split(separator:",").map{String($0).trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty}}
    private var shown:[SysTargetChoice]{options.filter{query.isEmpty || $0.label.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query)}}
    var body:some View{List{
        if let err{SysNotice(message:err){gen+=1}}
        if allowAll && query.isEmpty {selection(SysTargetChoice(id:"all",label:"全部网站"))}
        ForEach(shown){selection($0)}
        if !busy && !more && shown.isEmpty && err==nil{ContentUnavailableView("没有匹配资源",systemImage:"magnifyingglass")}
        if busy{ProgressView()}
        if more && !busy{Button("载入下一页"){page+=1}}
        if !chosen.isEmpty {Section("当前选择"){ForEach(chosen,id:\.self){id in Text(options.first(where:{$0.id==id})?.label ?? id).foregroundStyle(.secondary)}}}
    }.navigationTitle(title).searchable(text:$query,prompt:"筛选已载入资源").task(id:"\(page)-\(gen)-\(dbType)"){await load()}}
    func selection(_ x:SysTargetChoice)->some View{
        Button{var next=chosen;if !multiple{next=next==[x.id] ? []:[x.id]}else if next.contains(x.id){next.removeAll{$0==x.id}}else if x.id=="all"{next=["all"]}else{next.removeAll{$0=="all"};next.append(x.id)}
            ids=next.joined(separator:",")
        }label:{HStack{Text(x.label).foregroundStyle(.primary);Spacer();if chosen.contains(x.id){Image(systemName:"checkmark").accessibilityLabel("已选择")}}}
        .accessibilityAddTraits(chosen.contains(x.id) ? .isSelected:[])
    }
    @MainActor func load()async{
        let requestedPage=page;busy=true;err=nil
        do{
            let result:Any
            switch kind{
            case "website":result=try await sysPath("POST","websites/options",api,[:])
            case "database":let valid=["mysql","mysql-cluster","mariadb","postgresql","postgresql-cluster","mongodb"];guard valid.contains(dbType) else{throw SysError.invalid("数据库类型不支持。")};result=try await sysPath("GET","databases/db/item/"+dbType,api)
            case "app":result=try await sysPath("POST","apps/installed/search",api,["page":requestedPage,"pageSize":100,"name":"","tags":[],"update":false,"sync":true])
            case "container":result=try await sysPath("POST","containers/search",api,["state":"all","page":requestedPage,"pageSize":100,"filters":"","orderBy":"createdAt","order":"null","excludeAppStore":false,"name":""])
            case "user":result=try await sysPath("GET","toolbox/device/users",api)
            default:throw SysError.invalid("未知资源类型")
            }
            var new:[SysTargetChoice]=[]
            if kind=="user"{guard let a=result as? [String] else{throw SysError.shape}; new=a.map{SysTargetChoice(id:$0,label:$0)};more=false}
            else{
                let rows=try sysRows(result)
                for r in rows{
                    let id=kind=="container" ? sysText(r["name"] ?? r["containerName"],""):sysText(r["id"],"")
                    guard !id.isEmpty else{continue}
                    let label=kind=="website" ? sysText(r["primaryDomain"],sysText(r["alias"],id)):sysText(r["name"] ?? r["containerName"],id)
                    new.append(SysTargetChoice(id:id,label:label))
                }
                let total=(result as? SysObject).flatMap{sysInt($0["total"])};more=["container","app"].contains(kind) && (total.map{requestedPage*100<$0} ?? (rows.count==100))
            }
            try Task.checkCancellation();guard requestedPage==page else{return}
            var seen=Set<String>();options=((requestedPage==1 ? []:options)+new).filter{seen.insert($0.id).inserted}
        }catch{if !Task.isCancelled{err=error.localizedDescription}}
        if requestedPage==page{busy=false}
    }
}
