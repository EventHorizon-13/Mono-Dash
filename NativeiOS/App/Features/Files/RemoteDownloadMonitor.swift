// SPDX-License-Identifier: GPL-3.0-only
import Foundation
extension FileDesk {
    func remoteProgress(keys:[String],yield:@escaping @MainActor ([String:RemoteProgress])->Void) async throws {
        guard !keys.isEmpty else{return}
        let r=try PanelPTY.webSocketRequest(api.signedRequest("GET","/api/v2/files/wget/process",query:["operateNode":"local"]))
        let socket=api.session.webSocketTask(with:r)
        let bytes=try JSONSerialization.data(withJSONObject:["type":"wget","keys":keys]), frame=String(decoding:bytes,as:UTF8.self)
        socket.maximumMessageSize=4*1024*1024;socket.resume()
        try await withTaskCancellationHandler {
            defer{socket.cancel(with:.normalClosure,reason:nil)}
            while !Task.isCancelled{
                try await socket.send(.string(frame));let msg=try await socket.receive(), data:Data
                switch msg {case .data(let d):data=d;case .string(let s):data=Data(s.utf8);@unknown default:return}
                if let json=try? JSONSerialization.jsonObject(with:data,options:.fragmentsAllowed) {
                    let values=(json as? [Any]) ?? (json as? [String:Any])?["data"] as? [Any] ?? []
                    var out=[String:RemoteProgress]()
                    for (k,entry) in zip(keys,values) {if let i=entry as? [String:Any] {out[k]=RemoteProgress(i)}}
                    await yield(out)
                }
                try await Task.sleep(for:.seconds(1))
            }
        }onCancel:{socket.cancel(with:.goingAway,reason:nil)}
    }
}

