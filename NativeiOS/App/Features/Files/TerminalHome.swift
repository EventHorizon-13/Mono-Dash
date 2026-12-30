// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SwiftUI
import SwiftTerm
import UIKit

@MainActor
final class PanelTTYSession:NSObject,ObservableObject,TerminalViewDelegate {
    enum Status: Equatable {case idle,connecting,connected,disconnected(String)}
    let api:PanelAPI,target:PanelTerminalTarget
    lazy var canvas:TerminalView = {
        let v=TerminalView(frame:.zero,font:.monospacedSystemFont(ofSize:14,weight:.regular))
        v.terminalDelegate=self;v.nativeForegroundColor = .white;v.nativeBackgroundColor = .black
        return v
    }()
    @Published private(set) var status=Status.idle
    @Published var caption:String
    let id=UUID().uuidString
    var pinned=false
    private(set) var retired=false
    private var socket:URLSessionWebSocketTask?, reader:Task<Void,Never>?,writer:Task<Void,Never>?,cols=80,rows=24
    private var generation=UUID()
    init(api:PanelAPI,target:PanelTerminalTarget){self.api=api;self.target=target;caption=target.title}
    func start(){
        guard !retired, !MonoLock.shared.locked else { status = .disconnected("会话已锁定或服务器凭据已改变，请重新打开终端。");return }
        guard socket==nil && status != .connecting else{return}
        generation=UUID();let gen=generation;status = .connecting
        reader=Task {
            // The first real response (or authenticated pong) confirms the WebSocket, not a timer or display state.
            for (idx,route) in target.routes.enumerated() {
                guard gen==generation && !Task.isCancelled else{return}
                do {
                    let req=try PanelPTY.webSocketRequest(api.signedRequest("GET",route,query:target.query(cols:cols,rows:rows)))
                    let ws=api.session.webSocketTask(with:req);ws.maximumMessageSize=4*1024*1024;socket=ws;ws.resume()
                    ws.sendPing { [weak self,weak ws] err in Task { @MainActor in
                        guard err == nil,let self,let ws,self.socket===ws, self.generation==gen else{return}
                        await self.opened()
                    }}
                    while !Task.isCancelled && gen==generation {
                        let msg=try await ws.receive()
                        guard gen==generation else{return};await opened()
                        let bytes:Data
                        switch msg {case .string(let s):bytes=Data(s.utf8);case .data(let d):bytes=d;@unknown default:continue}
                        if let data=PanelPTY.output(bytes){let array=Array(data);canvas.feed(byteArray:array[...])}
                    }
                    return
                }catch {
                    guard gen==generation && !Task.isCancelled else{return}
                    let response=(socket?.response as? HTTPURLResponse)?.statusCode, neverOpened = status == .connecting
                    socket?.cancel(with:.goingAway,reason:nil);socket=nil
                    // Retry a legacy path only when the panel actually returned 404 / 405.
                    if idx+1<target.routes.count && neverOpened && [404,405].contains(response ?? 0){continue}
                    let msg=response.map{"HTTP \($0)"} ?? error.localizedDescription
                    status = .disconnected(msg);await NativeActivity.endTerminal(id:id);return
                }
            }
        }
    }
    private func opened() async {
        guard status == .connecting else{return};status = .connected
        await NativeActivity.beginTerminal(id:id,title:target.title)
    }
    func retire(){retired=true;close();status = .disconnected("服务器配置已更改，请重新打开终端。")}
    func close(){generation=UUID();reader?.cancel();reader=nil;writer?.cancel();writer=nil;socket?.cancel(with:.normalClosure,reason:nil);socket=nil;status = .idle;pinned=false
        let key=id;Task {await NativeActivity.endTerminal(id:key)}
    }
    func transmit(_ payload:[String:Any]) {
        guard status == .connected,let socket,let bytes=try? JSONSerialization.data(withJSONObject:payload),let frame=String(data:bytes,encoding:.utf8) else{return}
        // Serialize writes from the keyboard, split pastes and resize events to preserve PTY order.
        let before=writer,gen=generation
        writer=Task {await before?.value;guard !Task.isCancelled && gen==generation else{return};do{try await socket.send(.string(frame))}catch{guard gen==generation else{return};close();status = .disconnected(error.localizedDescription)}}
    }
    func send(source:TerminalView,data:ArraySlice<UInt8>){transmit(PanelPTY.command(Data(data)))}
    func sizeChanged(source:TerminalView,newCols:Int,newRows:Int){cols=newCols;rows=newRows;transmit(PanelPTY.resize(cols:cols,rows:rows))}
    func setTerminalTitle(source:TerminalView,title:String){caption=String(title.prefix(120))}
    func hostCurrentDirectoryUpdate(source:TerminalView,directory:String?){}
    func scrolled(source:TerminalView,position:Double){}
    func rangeChanged(source:TerminalView,startY:Int,endY:Int){}
    // Never let escape sequences from an untrusted server read/write the owner's clipboard or open URLs.
    func clipboardRead(source:TerminalView)->Data?{nil}
    func clipboardCopy(source:TerminalView,content:Data){}
    func kittyClipboardCapabilities(source:TerminalView)->KittyClipboardCapabilities{[]}
    func requestOpenLink(source:TerminalView,link:String,params:[String:String]){}
    func requestOpenLink(source:TerminalView,request:TerminalLinkRequest){}
}
@MainActor
private final class PinnedTerminals {
    struct Key:Hashable {let server:UUID; let target:PanelTerminalTarget}
    final class WeakSession { weak var value:PanelTTYSession?;init(_ value:PanelTTYSession){self.value=value} }
    static let shared=PinnedTerminals()
    var sessions:[Key:PanelTTYSession]=[:]
    private var all=[WeakSession]()
    func acquire(_ api:PanelAPI,_ target:PanelTerminalTarget)->PanelTTYSession{
        let k=Key(server:api.server.id,target:target)
        if let prior=sessions.removeValue(forKey:k){
            if !prior.retired && prior.api.server.baseURL == api.server.baseURL {prior.pinned=false;return prior}
            prior.retire()
        }
        let fresh=PanelTTYSession(api:api,target:target)
        all=all.filter{$0.value != nil};all.append(WeakSession(fresh));return fresh
    }
    func pin(_ s:PanelTTYSession){let k=Key(server:s.api.server.id,target:s.target);if let old=sessions[k],old !== s{old.close()};s.pinned=true;sessions[k]=s}
    func end(server:UUID?) {
        let alive=all.compactMap(\.value).filter{server == nil || $0.api.server.id == server}
        for s in alive {if server == nil {s.close()}else{s.retire()}}
        sessions=sessions.filter{server != nil && $0.key.server != server}
        all=all.filter{$0.value != nil && (server == nil || $0.value?.api.server.id != server)}
    }
    func available(_ server:UUID)->[PanelTerminalTarget]{sessions.keys.filter{$0.server==server}.map(\.target).sorted{$0.title<$1.title}}
}
@MainActor enum NativeTerminalSessions {
    static func end(server:UUID){PinnedTerminals.shared.end(server:server);FileTransferCenter.invalidate(server:server)}
    static func endAll(){PinnedTerminals.shared.end(server:nil)}
}
private struct PanelTerminalView:UIViewRepresentable {
    let tty:PanelTTYSession
    func makeUIView(context:Context)->TerminalView {tty.canvas}
    func updateUIView(_ uiView:TerminalView,context:Context){}
}
struct TerminalHome:View {
    @StateObject private var tty:PanelTTYSession
    @State private var confirmClose=false
    @State private var others:[PanelTerminalTarget]=[]
    @Environment(\.dismiss) private var dismiss
    init(api:PanelAPI,target:PanelTerminalTarget = .host) {
        _tty=StateObject(wrappedValue:PinnedTerminals.shared.acquire(api,target))
    }
    private var shortcutBar:some View {
        let keys:[(String,UInt8)]=[("Enter",13),("Esc",27),("Tab",9),("Ctrl+C",3),("Ctrl+D",4),("Ctrl+L",12)]
        return ScrollView(.horizontal,showsIndicators:false){
            HStack(spacing:12){
                Button{tty.canvas.copy(nil)}label:{Image(systemName:"document.on.document")}.accessibilityLabel("复制选中文字")
                Button{tty.canvas.paste(nil)}label:{Image(systemName:"document.on.clipboard")}.accessibilityLabel("粘贴到终端")
                ForEach(Array(keys.enumerated()),id:\.offset){_,entry in Button(entry.0){tty.transmit(PanelPTY.command(Data([entry.1])))}.font(.callout.monospaced())}
                Button{tty.canvas.sendKeyLeft()}label:{Image(systemName:"arrow.left")}.accessibilityLabel("左")
                Button{tty.canvas.sendKeyDown()}label:{Image(systemName:"arrow.down")}.accessibilityLabel("下")
                Button{tty.canvas.sendKeyUp()}label:{Image(systemName:"arrow.up")}.accessibilityLabel("上")
                Button{tty.canvas.sendKeyRight()}label:{Image(systemName:"arrow.right")}.accessibilityLabel("右")
            }.buttonStyle(.borderless).padding(.horizontal,14).padding(.vertical,8)
        }.background(.bar)
    }
    var body:some View {
        VStack(spacing:0){
            if case .connected = tty.status {} else {
                switch tty.status {
                case .connecting:HStack{ProgressView();Text("正在连接…")}.padding(8)
                case .disconnected(let detail):VStack {Text("终端已断开").font(.headline);Text(detail).font(.caption).foregroundStyle(.secondary);Button("重新连接"){tty.start()}}.padding(8)
                case .idle:Button("连接终端"){tty.start()}.padding(8)
                default:EmptyView()
                }
            }
            PanelTerminalView(tty:tty).frame(maxWidth:.infinity,maxHeight:.infinity)
            if tty.status == .connected {shortcutBar}

        }.navigationTitle(tty.caption.isEmpty ? tty.target.title:tty.caption).navigationBarTitleDisplayMode(.inline)
        .toolbar {ToolbarItem(placement:.topBarTrailing){Menu{
            Button("显示键盘",systemImage:"keyboard"){_ = tty.canvas.becomeFirstResponder()}
            if tty.status == .connected {
                Button("最小化并保留会话",systemImage:"rectangle.compress.vertical"){PinnedTerminals.shared.pin(tty);dismiss()}
                Button("断开连接",systemImage:"xmark.circle",role:.destructive){confirmClose=true}
            }
            if !others.isEmpty {Section("其他会话"){ForEach(others,id:\.self){t in NavigationLink(t.title){TerminalHome(api:tty.api,target:t)}}}}
        } label:{Image(systemName:"ellipsis.circle").accessibilityLabel("终端选项")}}}
        .onAppear {others=PinnedTerminals.shared.available(tty.api.server.id).filter{$0 != tty.target};if tty.status == .idle {tty.start()}}
        .onDisappear {if !tty.pinned{tty.close()}}
        .confirmationDialog("断开当前会话？",isPresented:$confirmClose,titleVisibility:.visible){Button("断开",role:.destructive){tty.close()};Button("取消",role:.cancel){}}
    }
}
