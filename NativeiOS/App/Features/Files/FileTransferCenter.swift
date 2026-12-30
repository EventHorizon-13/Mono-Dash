// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SwiftUI

struct FileTransferItem:Codable {
    let path:String, name:String, size:Int64, directory:Bool
}
struct FileTransferRecord:Codable,Identifiable {
    var id=UUID()
    let name:String, direction:String, origin:String, items:[FileTransferItem], bundle:Bool,total:Int64
    var status="传输中"
    var date=Date()
    var detail:String?
}

@MainActor final class FileTransferCenter:ObservableObject {
    private static var sessions:[UUID:FileTransferCenter]=[:]
    static func acquire(server:UUID)->FileTransferCenter {
        if let center=sessions[server] {return center}
        let center=FileTransferCenter(server:server);sessions[server]=center;return center
    }
    static func invalidate(server:UUID){sessions[server]?.cancel()}
    private let server:UUID
    @Published private(set) var history:[FileTransferRecord]=[]
    @Published private(set) var active:FileTransferRecord?
    @Published private(set) var progress=0.0
    @Published private(set) var transferred=Int64(0)
    @Published private(set) var speed=0.0
    private var task:Task<Void,Never>?, lastLive=Date.distantPast
    private var lastBytes=Int64(0),lastSample=Date.distantPast
    private var file:URL? { try? DownloadShelf.root(server).appending(path:"history.json") }
    private init(server:UUID){
        self.server=server
        if let file,let dat=try? Data(contentsOf:file),let rows=try? JSONDecoder().decode([FileTransferRecord].self,from:dat) {
            history=rows.map{r in var v=r;if v.status=="传输中" {v.status="已中断";v.detail="应用关闭，传输未完成。"};return v}
        }
    }
    private func persist(){
        if let file,let data=try? JSONEncoder().encode(history){try? data.write(to:file,options:[.atomic,.completeFileProtection])}
    }
    func clearHistory(){history.removeAll{$0.id != active?.id};persist()}
    func removeRecord(_ id:UUID){guard active?.id != id else{return};history.removeAll{$0.id==id};persist()}
    func start(_ record:FileTransferRecord,operation:@escaping @MainActor (@escaping @Sendable (Double)->Void) async throws ->Void,report:@escaping @MainActor (String)->Void)->Bool {
        guard task==nil else{return false}
        active=record;progress=0;speed=0;transferred=0;lastBytes=0;lastSample=Date();lastLive = .distantPast
        history.insert(record,at:0);if history.count>200 {history.removeLast(history.count-200)};persist()
        let id=record.id.uuidString
        task=Task {
            await NativeActivity.beginTransfer(id:id,name:record.name,direction:record.direction)
            var result=record
            do {
                // Enter the operation even if cancellation arrived during ActivityKit startup;
                // its first cancellation check runs after its local staging cleanup is installed.
                try await operation{f in Task{@MainActor [weak self] in
                    guard let self,self.active?.id==record.id else{return}
                    guard f.isFinite else{return};let value=min(1,max(0,f));guard value>=self.progress else{return}
                    self.progress=value
                    let now=Date(),done=value>=1 ? record.total:Int64(value*Double(record.total)),elapsed=now.timeIntervalSince(self.lastSample)
                    self.transferred=done
                    if elapsed>=0.35 {self.speed=min(Double(Int64.max)/2,Double(max(0,done-self.lastBytes))/elapsed);self.lastSample=now;self.lastBytes=done}
                    if now.timeIntervalSince(self.lastLive)>=1 && record.total>0 {self.lastLive=now;await NativeActivity.updateTransfer(id:id,transferred:done,total:record.total,speed:self.speed)}
                }}
                result.status="已完成"
            }catch {
                result.status=Task.isCancelled ? "已取消":"失败"
                result.detail=Task.isCancelled ? "部分项目可能已完成，服务器未确认的部分请刷新目录核对。":error.localizedDescription
                if !Task.isCancelled{report(error.localizedDescription)}
            }
            if let index=history.firstIndex(where:{$0.id==record.id}){history[index]=result};persist()
            active=nil;task=nil
            await NativeActivity.endTransfer(id:id,failed:result.status != "已完成")
        }
        return true
    }
    func cancel(){task?.cancel()}
}
