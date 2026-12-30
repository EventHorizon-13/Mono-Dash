// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SwiftUI
import SwiftTerm
import UIKit

enum PanelTerminalTarget: Hashable {
    case host, container(id:String,user:String,command:String), database(type:String,name:String)
    var title:String {
        switch self {case .host:return "主机终端";case let .container(id,_,_):return id;case let .database(_,name):return name}
    }
    var routes:[String] {self == .host ? ["/api/v2/hosts/terminal/local","/api/v2/hosts/terminal"] : ["/api/v2/hosts/terminal/container","/api/v2/containers/exec"]}
    func query(cols:Int,rows:Int)->[String:String] {
        var q=["cols":String(max(2,cols)),"rows":String(max(2,rows)),"operateNode":"local"]
        switch self {
        case .host:q.merge(["source":"host","containerid":"","user":"root","command":"/bin/bash"]){_,n in n}
        case let .container(id,user,command):q.merge(["source":"container","containerid":id,"user":user,"command":command]){_,n in n}
        case let .database(type,name):
            if type.lowercased().contains("redis"){q.merge(["source":type,"name":name,"from":"local"]){_,n in n}}
            else {q.merge(["source":"database","databaseType":type,"database":name]){_,n in n}}
        };return q
    }
}
enum PanelPTY {
    static func command(_ input:Data)->[String:Any]{["type":"cmd","data":input.base64EncodedString()]}
    static func resize(cols:Int,rows:Int)->[String:Any] {["type":"resize","cols":max(2,cols),"rows":max(2,rows)]}
    static func output(_ data:Data)->Data? {
        // Preserve byte boundaries: a split UTF-8 glyph/ANSI sequence is reassembled by SwiftTerm.
        guard let d=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any] else{return data}
        guard d["type"] as? String == "cmd",let encoded=d["data"] as? String else{return nil};return Data(base64Encoded:encoded)
    }
    static func webSocketRequest(_ request:URLRequest)throws->URLRequest {
        guard let url=request.url,var c=URLComponents(url:url,resolvingAgainstBaseURL:false),["https","http"].contains(c.scheme) else{throw URLError(.badURL)}
        c.scheme=c.scheme == "https" ? "wss":"ws";var req=request;req.url=c.url;req.setValue("local",forHTTPHeaderField:"CurrentNode");return req
    }
}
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
    private var socket:URLSessionWebSocketTask?, reader:Task<Void,Never>?,writer:Task<Void,Never>?,cols=80,rows=24
    private var generation=UUID()
    init(api:PanelAPI,target:PanelTerminalTarget){self.api=api;self.target=target;caption=target.title}
    func start(){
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
    func requestOpenLink(source:TerminalView,link:String,params:[String:String]){}
    func requestOpenLink(source:TerminalView,request:TerminalLinkRequest){}
}
@MainActor
private final class PinnedTerminals {
    struct Key:Hashable {let server:UUID; let target:PanelTerminalTarget}
    static let shared=PinnedTerminals();var sessions:[Key:PanelTTYSession]=[:]
    func acquire(_ api:PanelAPI,_ target:PanelTerminalTarget)->PanelTTYSession{
        let k=Key(server:api.server.id,target:target)
        if let prior=sessions.removeValue(forKey:k){prior.pinned=false;return prior}
        return PanelTTYSession(api:api,target:target)
    }
    func pin(_ s:PanelTTYSession){let k=Key(server:s.api.server.id,target:s.target);if let old=sessions[k],old !== s{old.close()};s.pinned=true;sessions[k]=s}
    func available(_ server:UUID)->[PanelTerminalTarget]{sessions.keys.filter{$0.server==server}.map(\.target).sorted{$0.title<$1.title}}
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

