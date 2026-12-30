// SPDX-License-Identifier: GPL-3.0-only
import XCTest
@testable import MonoNative

final class SystemFeaturesTests:XCTestCase {
    func testPagesRejectMalformedServerAnswers() throws {
        XCTAssertThrowsError(try sysRows(["unexpected":true]))
        XCTAssertEqual(try sysRows(["total":0,"items":NSNull()]).count,0)
        XCTAssertEqual(sysInt(try sysRows(["items":[["id":12]],"total":1]).first?["id"]),12)
        XCTAssertThrowsError(try sysObj(["not","object"]))
    }
    func testTreeWithoutUncheckingProtectedNodeOrLosingServerMetadata(){
        let tree:[SysObject]=[["id":"base","isDisable":true,"isCheck":true,"label":"面板","opaque":"unchanged","children":[["id":"app","label":"应用","isCheck":false]]]]
        let flat=SysTree.flatten(tree);XCTAssertEqual(flat.map(\.id),["base","app"]);XCTAssertTrue(flat[0].disabled);XCTAssertEqual(flat[1].depth,1)
        let final=SysTree.apply(tree,["app"])
        XCTAssertEqual(final[0]["isCheck"] as? Bool,true);XCTAssertEqual(final[0]["opaque"] as? String,"unchanged")
        let children=final[0]["children"] as? [SysObject];XCTAssertEqual(children?.first?["isCheck"] as? Bool,true)
    }
    func testBackupCredentialsAndServerExtensions() throws{
        let d=["name":" 测试 ","address":"synthetic.example.invalid","port":"22","accessKey":"用户","credential":"示例","authMode":"password"]
        let p=try SysAccount.payload("SFTP",d,["id":3,"vars":["extensionFlag":true,"passPhrase":"obsolete"] as SysObject])
        XCTAssertEqual(p["id"] as? Int,3);XCTAssertEqual(p["name"] as? String,"测试");XCTAssertEqual(p["accessKey"] as? String,Data("用户".utf8).base64EncodedString())
        let v=SysAccount.object(p["vars"]);XCTAssertEqual(v["port"] as? Int,22);XCTAssertEqual(v["extensionFlag"] as? Bool,true);XCTAssertNil(v["passPhrase"])
        var invalid=d;invalid["port"]="99999";XCTAssertThrowsError(try SysAccount.payload("SFTP",invalid,[:]))
        let wd=try SysAccount.payload("WebDAV",d,[:]);XCTAssertEqual(SysAccount.object(wd["vars"])["address"] as? String,d["address"])
    }
    func testTemporaryCounterResetAndTypeValidation(){
        XCTAssertEqual(SysCounters.rate(previous:100,current:500,seconds:2),200);XCTAssertNil(SysCounters.rate(previous:500,current:20,seconds:1));XCTAssertNil(SysCounters.rate(previous:100,current:200,seconds:0));
        XCTAssertNil(sysNum("NaN"));XCTAssertNil(sysNum(Double.infinity));XCTAssertEqual(sysNum("34.25%"),34.25)
        XCTAssertEqual(sysText(NSNull()),"—");XCTAssertEqual(sysText(["one","two"]),"one, two");XCTAssertEqual(SysJob.parseIDs("8,9,wrong,-1,0"),[8,9])
    }
    func testBackupUsesExistingVarsJsonInsteadOfErasingProviderSettings() throws {
        let original:SysObject=["id":7,"varsJson":["endpointItem":"old.example.invalid","providerExtension":"keep"]]
        let input=["name":" Cloud ","accessKey":" key ","credential":"opaque","endpoint":"new.example.invalid","region":"cn-east"]
        try SysAccount.validateSave("S3",input)
        let result=try SysAccount.payload("S3",input,original);let parsed=SysAccount.object(result["vars"])
        XCTAssertEqual(parsed["endpoint"] as? String,input["endpoint"]);XCTAssertEqual(parsed["providerExtension"] as? String,"keep")
        XCTAssertEqual(result["accessKey"] as? String,Data("key".utf8).base64EncodedString())
        XCTAssertThrowsError(try SysAccount.validateSave("OneDrive",["name":"no token"]))
        XCTAssertNoThrow(try SysAccount.validateSave("LOCAL",["name":"local"]))
    }
    func testAllSevenSelectableSchedulesPreserveWireExpressions() throws {
        let examples=["0 2 * * *","23 15 * * 0","59 23 31 * *","12 * * * *","24 5 */3 * *","9 */6 * * *","@every 8m"]
        for expr in examples {let parsed=SysSchedule.read(expr,custom:false);XCTAssertNotEqual(parsed.0,"自定义");XCTAssertEqual(try SysSchedule.expression(parsed.0,parsed.1),expr)}
        let custom="0 1 * * MON-FRI";let parsed=SysSchedule.read(custom,custom:false);XCTAssertEqual(parsed.0,"自定义");XCTAssertEqual(try SysSchedule.expression(parsed.0,parsed.1),custom)
        let forced=SysSchedule.read(examples[0],custom:true);XCTAssertEqual(forced.0,"自定义")
        XCTAssertThrowsError(try SysSchedule.expression("每隔 N 小时",["minute":"2","interval":"25"]))
    }
    func testSnapshotSelectParentCascadesOnlyToEditableChildren(){
        let roots:[SysObject]=[["id":"root","children":[["id":"a"],["id":"required","isDisable":true,"isCheck":true],["id":"b","children":[["id":"c"]]]]]]
        let selected=SysTree.toggle("root",on:true,in:roots,checked:["required"])
        XCTAssertEqual(selected,["root","a","required","b","c"])
        let final=SysTree.toggle("root",on:false,in:roots,checked:selected)
        XCTAssertEqual(final,["required"])
    }
    func testSecurityEntranceEnforcesSourceUICharacterAndLengthPolicy(){
        XCTAssertTrue(SysPanelSettings.validEntrance("test123"));XCTAssertFalse(SysPanelSettings.validEntrance("1234"))
        XCTAssertFalse(SysPanelSettings.validEntrance("/secure"));XCTAssertFalse(SysPanelSettings.validEntrance("汉字12345"))
        XCTAssertTrue(SysPanelSettings.validEntrance(String(repeating:"a",count:116)));XCTAssertFalse(SysPanelSettings.validEntrance(String(repeating:"a",count:117)))
    }
    func testAuthorizedServiceRequestOnSyntheticURLSession()async throws{
        let config=URLSessionConfiguration.ephemeral;config.protocolClasses=[SysTestTransport.self]
        let api=PanelAPI(server:PanelServer(name:"Fixture",baseURL:try XCTUnwrap(URL(string:"https://system-fixture.invalid"))),key:"synthetic-local-only",configuration:config)
        let page=try await sysPath("POST","cronjobs/search",api,["page":1,"pageSize":30]);let rows=try sysRows(page)
        XCTAssertEqual(rows.first?["name"] as? String,"synthetic task")
        do{_=try await sysPath("GET","logs/system/files",api);XCTFail("403 should not become an empty list")}catch let e as PanelAPIError{XCTAssertEqual(e.status,403)}
    }
}
private final class SysTestTransport:URLProtocol {
    override class func canInit(with request:URLRequest)->Bool{request.url?.host=="system-fixture.invalid"}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading() {
        guard let url=request.url else{return}
        let ok=url.path=="/api/v2/cronjobs/search" && request.httpMethod=="POST" && request.value(forHTTPHeaderField:"1Panel-Token") != nil
        let status=ok ? 200:403
        let data=Data((ok ? "{\"code\":200,\"data\":{\"total\":1,\"items\":[{\"name\":\"synthetic task\"}]}}" : "{}").utf8)
        if let response=HTTPURLResponse(url:url,statusCode:status,httpVersion:"HTTP/1.1",headerFields:["Content-Type":"application/json"]){client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)}
        client?.urlProtocol(self,didLoad:data);client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading(){}
}
