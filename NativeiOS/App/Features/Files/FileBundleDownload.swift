// SPDX-License-Identifier: GPL-3.0-only
import Foundation

extension FileDesk {
    /// Build a disposable archive for the explicit "download as ZIP" action. Never delete source files.
    func bundle(_ files:[PanelFile],progress:@escaping @Sendable(Double)->Void) async throws ->URL {
        try Task.checkCancellation()
        let paths=Array(Set(files.map(\.path))).sorted()
        guard !paths.isEmpty,!paths.contains("/"),!paths.contains("/tmp") else{throw FileDeskError.message("不能在归档自身所在的目录或根目录内创建临时压缩包。")}
        let name="monodash-"+UUID().uuidString+".zip",path="/tmp/"+name
        try await verifyAvailable(path)
        _=try await post("/compress",["files":paths,"type":"zip","dst":"/tmp","name":name,"replace":false,"secret":""])
        do {
            var prior:Int64 = -1
            for _ in 0..<90 {
                try Task.checkCancellation()
                if let d=try? await post("/size",["path":path]) as? [String:Any],let n=(d["size"] as? NSNumber)?.int64Value,n >= 22 {
                    if n == prior {
                        let display=files.count == 1 ? files[0].name+".zip":"文件归档.zip"
                        let item=try PanelFile(["path":path,"name":display,"size":n])
                        let local=try await download(item,progress:progress)
                        if (try? Self.finishedZIP(local)) == true {
                            do {_=try await post("/del",["path":path,"isDir":false,"forceDelete":true])}
                            catch {throw FileDeskError.message("压缩包已下载到此设备；服务器临时包未能清理：\(path)")}
                            return local
                        }
                        try DownloadShelf.remove(local,for:api.server.id)
                    }
                    prior=n
                }
                try await Task.sleep(for:.seconds(1))
            }
            throw FileDeskError.message("服务器打包尚未完成。")
        }catch{
            // The returned local download (if any) is retained. A cancelled HTTP task may not send cleanup.
            // Clearing an exact, app-created UUID path cannot touch the user's selections.
            let cleanup=Task {try? await self.post("/del",["path":path,"isDir":false,"forceDelete":true])}
            _=await cleanup.value
            throw error
        }
    }
    static func finishedZIP(_ url:URL)throws->Bool{
        let f=try FileHandle(forReadingFrom:url);defer{try? f.close()}
        let size=try f.seekToEnd();guard size>=22 else{return false}
        let length=Int(min(size,65535+22));try f.seek(toOffset:size-UInt64(length))
        let bytes=Array(try f.read(upToCount:length) ?? Data());guard bytes.count>=22 else{return false}
        for i in stride(from:bytes.count-22,through:0,by:-1) where bytes[i]==0x50 && bytes[i+1]==0x4b && bytes[i+2]==0x05 && bytes[i+3]==0x06{
            if i+22+Int(bytes[i+20])+256*Int(bytes[i+21])==bytes.count{return true}
        };return false
    }
}
