// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import MonoNative

final class FilesProtocolTests:XCTestCase {
    func testAbsolutePathsAndNames() throws {
        XCTAssertEqual(try FilePaths.join("/", "带 空格.txt"), "/带 空格.txt")
        XCTAssertEqual(try FilePaths.join("//var//www/./", "配置.json"), "/var/www/配置.json")
        XCTAssertEqual(FilePaths.parent("/one"), "/")
        for bad in ["../outside","..",".","nested/file","x\r\nheader",""] { XCTAssertThrowsError(try FilePaths.leaf(bad)) }
        for bad in ["relative/a","/tmp/../outside","/tmp/\0x"] {XCTAssertThrowsError(try FilePaths.absolute(bad))}
    }
    func testDynamicFileDataAndNoUntrustedLeafTraversal() throws {
        let f=try PanelFile(["name":"log.txt","isDir":false,"isSymlink":true,"size":320,"shareCode":"demo","favoriteID":42],in:"/data")
        XCTAssertEqual(f.path,"/data/log.txt");XCTAssertEqual(f.favorite,42);XCTAssertTrue(f.isText);XCTAssertTrue(f.symlink)
        XCTAssertThrowsError(try PanelFile(["name":"../bad"],in:"/var/www"))
    }
    func testPagedSearchDoesNotChangeFileSortParameters() {
        var s=FileSearchSpec();s.query="日志";s.hidden=false;s.recursive=true;s.sort="modTime";s.descending=true
        let b=s.body(page:2);XCTAssertEqual(b["page"] as? Int,2);XCTAssertEqual(b["pageSize"] as? Int,100)
        XCTAssertEqual(b["showHidden"] as? Bool,false);XCTAssertEqual(b["sortOrder"] as? String,"descending");XCTAssertEqual(b["containSub"] as? Bool,true)
    }
    func testMultipartUsesV2FieldsPreservesOpaqueBytesAndPreventsHeaderInjection() throws {
        let bytes=Data([0,34,0xff]),boundary="abc"
        let small=try FileTransferWire.multipart(bytes,name:"1.txt",directory:"/tmp",index:0,chunks:1,chunked:false,boundary:boundary)
        XCTAssertNotNil(small.range(of:bytes));let text=String(decoding:small,as:UTF8.self)
        XCTAssertTrue(text.contains("name=\"file\"; filename=\"1.txt\""));XCTAssertTrue(text.contains("\"overwrite\"\r\n\r\nfalse\r\n"))
        let chunk=String(decoding:try FileTransferWire.multipart(bytes,name:"测\"试",directory:"/",index:1,chunks:3,chunked:true,boundary:boundary),as:UTF8.self)
        XCTAssertTrue(chunk.contains("\"chunkIndex\"\r\n\r\n1\r\n"));XCTAssertTrue(chunk.contains("\"chunkCount\"\r\n\r\n3\r\n"));XCTAssertTrue(chunk.contains("name=\"chunk\"; filename=\"测\\\"试\""))
        XCTAssertThrowsError(try FileTransferWire.multipart(bytes,name:"aa\r\nX: secret",directory:"/",index:0,chunks:1,chunked:false,boundary:boundary))
    }
    func testNoSilentUploadOrRedirectSuccess() throws {
        let url=URL(string:"https://unit.invalid")!
        func response(_ code:Int)->HTTPURLResponse{HTTPURLResponse(url:url,statusCode:code,httpVersion:"HTTP/1.1",headerFields:nil)!}
        XCTAssertThrowsError(try FileTransferWire.validate(response(302)));XCTAssertThrowsError(try FileTransferWire.validate(response(403)))
        XCTAssertThrowsError(try FileTransferWire.validate(response(200),uploadJSON:Data(#"{"code":500,"message":"quota"}"#.utf8)))
        XCTAssertThrowsError(try FileTransferWire.validate(response(200),uploadJSON:Data("not json".utf8)))
        XCTAssertThrowsError(try FileTransferWire.validate(response(200),uploadJSON:Data()))
        XCTAssertNoThrow(try FileTransferWire.validate(response(200),uploadJSON:Data(#"{"code":200}"#.utf8)))
    }
    func testFileTypesAndConditionalRecursion() throws {
        for name in ["authorized_keys",".profile","index.php","makefile"] {XCTAssertTrue(try PanelFile(["name":name],in:"/srv").isText)}
        let image=try PanelFile(["name":"drawing.svg","mimeType":"text/xml"],in:"/srv")
        XCTAssertTrue(image.isImage);XCTAssertFalse(image.isText)
        let fifo=try PanelFile(["name":"pipe.txt","mimeType":"text/plain","type":"fifo"],in:"/srv")
        XCTAssertTrue(fifo.special);XCTAssertFalse(fifo.isText)
        var search=FileSearchSpec();search.recursive=true
        XCTAssertEqual(search.body(page:1)["containSub"] as? Bool,false)
        search.query="x";XCTAssertEqual(search.body(page:1)["containSub"] as? Bool,true)
        XCTAssertEqual(FilePaths.sumSizes([1,2,Int64.max]),Int64.max)
    }
    func testExplicitOverwriteFlagAndQuotedTerminalDirectory()throws {
        let bytes=try FileTransferWire.multipart(Data([1]),name:"file",directory:"/a",index:0,chunks:1,chunked:false,boundary:"test",overwrite:true)
        let text=String(decoding:bytes,as:UTF8.self)
        XCTAssertTrue(text.contains("\"overwrite\"\r\n\r\ntrue\r\n"))
        let path="/srv/hello's $(touch injected)"
        let route=PanelTerminalTarget.hostDirectory(path:path)
        XCTAssertEqual(route.routes.first,"/api/v2/hosts/terminal/local")
        XCTAssertEqual(route.query(cols:80,rows:24)["command"],"clear && cd "+FilePaths.shellQuote(path))
        XCTAssertEqual(FilePaths.shellQuote("a'b"),"'a'\\''b'")
    }
    func testTerminalRoutingAndResize() throws {
        XCTAssertEqual(PanelTerminalTarget.host.routes.first,"/api/v2/hosts/terminal/local")
        let container=PanelTerminalTarget.container(id:"abc",user:"nobody",command:"/bin/sh").query(cols:80,rows:24)
        XCTAssertEqual(container["source"],"container");XCTAssertEqual(container["containerid"],"abc");XCTAssertEqual(container["user"],"nobody")
        let db=PanelTerminalTarget.database(type:"mysql",name:"db").query(cols:2,rows:2)
        XCTAssertEqual(db["source"],"database");XCTAssertEqual(db["databaseType"],"mysql")
        let redis=PanelTerminalTarget.database(type:"redis",name:"cache").query(cols:1,rows:0)
        XCTAssertEqual(redis["from"],"local");XCTAssertEqual(redis["name"],"cache");XCTAssertEqual(redis["cols"],"2")
        XCTAssertEqual(PanelPTY.resize(cols:120,rows:40)["rows"] as? Int,40)
    }
    func testTerminalFragmentRoundTripPreservesUTF8BoundariesAndANSI() throws {
        for chunk in [Data([0xe5,0xb7]),Data([0xa5,0x1b,0x5b,0x32,0x4a]),Data([0,255])] {
            let encoded=try JSONSerialization.data(withJSONObject:PanelPTY.command(chunk))
            XCTAssertEqual(PanelPTY.output(encoded),chunk)
        }
        XCTAssertNil(PanelPTY.output(Data(#"{"type":"heartbeat"}"#.utf8)))
        XCTAssertNil(PanelPTY.output(Data(#"{"type":"cmd","data":"**bad**"}"#.utf8)))
        XCTAssertEqual(PanelPTY.output(Data("ready\r\n".utf8)),Data("ready\r\n".utf8))
    }
    func testWebsocketSignedHeadersAndNoHostChange()throws{
        var input=URLRequest(url:URL(string:"https://unit.invalid:8181/prefix/api/v2/files/wget/process?operateNode=local")!)
        input.setValue("test-value",forHTTPHeaderField:"1Panel-Token")
        let r=try PanelPTY.webSocketRequest(input)
        XCTAssertEqual(r.url?.scheme,"wss");XCTAssertEqual(r.url?.host,"unit.invalid");XCTAssertEqual(r.url?.port,8181)
        XCTAssertEqual(r.url?.path,input.url?.path);XCTAssertEqual(r.url?.query,input.url?.query)
        XCTAssertEqual(r.value(forHTTPHeaderField:"1Panel-Token"),"test-value");XCTAssertEqual(r.value(forHTTPHeaderField:"CurrentNode"),"local")
        XCTAssertThrowsError(try PanelPTY.webSocketRequest(URLRequest(url:URL(string:"file:///private/test")!)))
    }
    func testFileDirectoryToEditorAgainstSignedHTTPFixture() async throws {
        let cfg=URLSessionConfiguration.ephemeral
        cfg.protocolClasses=[FilesFixtureProtocol.self]
        let api=PanelAPI(server:PanelServer(name:"Fake",baseURL:URL(string:"https://files.invalid/prefix")!),key:"fixture-only",configuration:cfg)
        let desk=FileDesk(api:api)
        var search=FileSearchSpec();search.path="/srv"
        let (files,total)=try await desk.items(search,page:1)
        XCTAssertEqual(total,1);XCTAssertEqual(files.first?.path,"/srv/中文.txt")
        let result=try await desk.content("/srv/中文.txt")
        XCTAssertEqual(result,"first line\n第二行")
        do {try await desk.verifyAvailable("/srv/中文.txt");XCTFail("Existing target should not be overwritten")}
        catch {XCTAssertTrue(error.localizedDescription.contains("已经存在"))}
    }
    func testShareURLUsesBasePathOnlyNoCredentialsOrServerSuppliedRedirect()throws{
        let server=PanelServer(name:"fake",baseURL:URL(string:"https://example.invalid/pre")!)
        let desk=FileDesk(api:PanelAPI(server:server,key:"test-only"))
        let url=try desk.shareURL("c123")
        XCTAssertEqual(url.absoluteString,"https://example.invalid/pre/s/c123")
        XCTAssertThrowsError(try desk.shareURL("evil.com/path"))
        XCTAssertThrowsError(try desk.shareURL(""))
    }
}


private final class FilesFixtureProtocol:URLProtocol {
    override class func canInit(with request:URLRequest)->Bool{request.url?.host=="files.invalid"}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){
        let input:Data
        if let d=request.httpBody{input=d}
        else if let st=request.httpBodyStream{st.open();defer{st.close()};var v=[UInt8](repeating:0,count:4096),d=Data()
            while true {let n=st.read(&v,maxLength:v.count);if n<=0{break};d.append(contentsOf:v.prefix(n))};input=d
        }else{input=Data()}
        let b=(try? JSONSerialization.jsonObject(with:input)) as? [String:Any] ?? [:]
        let data:Any,code:Int
        if request.value(forHTTPHeaderField:"1Panel-Token")==nil {data=[:];code=401}
        else if request.url?.path=="/prefix/api/v2/files/search",b["path"] as? String == "/srv" {data=["items":[["path":"/srv/中文.txt","name":"中文.txt","size":20]],"itemTotal":1] as [String:Any];code=200}
        else if request.url?.path=="/prefix/api/v2/files/content",b["isDetail"] as? Bool == false {data=["content":"first line\n第二行"];code=200}
        else if request.url?.path=="/prefix/api/v2/files/check",b["withInit"] as? Bool == false {data=true;code=200}
        else {data=[:];code=400}
        let response=HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:"HTTP/1.1",headerFields:["Content-Type":"application/json"])!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:(try? JSONSerialization.data(withJSONObject:["code":code,"data":data])) ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading(){}
}
