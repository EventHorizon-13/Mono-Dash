// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import MonoNative
private final class FixtureProtocol:URLProtocol {
    static var route:(URLRequest)->(Int,[String:Any]) = {_ in (200,["code":200,"data":["hostname":"Fixture"]])}
    override class func canInit(with request:URLRequest)->Bool{true}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){
        let (status, envelope)=Self.route(request)
        let r=HTTPURLResponse(url:request.url!,statusCode:status,httpVersion:"HTTP/1.1",headerFields:["Content-Type":"application/json"])!
        client?.urlProtocol(self,didReceive:r,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:try! JSONSerialization.data(withJSONObject:envelope));client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading(){}
}
final class PanelCoreTests:XCTestCase {
    private func client() -> PanelAPI {
        let cfg=URLSessionConfiguration.ephemeral;cfg.protocolClasses=[FixtureProtocol.self]
        let s=PanelServer(name:"Fixture",baseURL:URL(string:"https://panel.invalid/prefix")!)
        return PanelAPI(server:s,key:"public-unit-fixture",configuration:cfg,now:{Date(timeIntervalSince1970:1700000000)})
    }
    func testSignerAgainstIndependentVectorAndQueryEncoding() throws {
        let r=try client().signedRequest("get","/api/v2/files/read",query:["path":"/tmp/a + 中文"])
        XCTAssertEqual(r.value(forHTTPHeaderField:"1Panel-Timestamp"),"1700000000")
        XCTAssertEqual(r.value(forHTTPHeaderField:"1Panel-Token"),"b4e14d12fcb2a626f0adff3069e8de6a")
        XCTAssertEqual(r.url?.host,"panel.invalid");XCTAssertEqual(r.url?.path,"/prefix/api/v2/files/read")
        XCTAssertTrue(r.url!.absoluteString.contains("%2B"))
        XCTAssertFalse(r.url!.absoluteString.contains("public-unit-fixture"))
        for bad in ["https://evil.invalid/api/v2","//evil.invalid","/api/../x","/api/%2e%2e/x","/api/v2?a=1"]{XCTAssertThrowsError(try client().signedRequest("GET",bad))}
        for bad in ["ftp://invalid","https://someone:password@domain.invalid","https://domain.invalid?secret=1"]{XCTAssertThrowsError(try PanelAPI.endpoint(bad))}
    }
    func testEnvelopeAndFailuresWithoutReplay() async throws {
        let api=client()
        FixtureProtocol.route={_ in (200,["code":200,"data":["hostname":"local"]])}
        let v=try await api.request("GET","/api/v2/dashboard") as? [String:Any];XCTAssertEqual(v?["hostname"] as? String,"local")
        FixtureProtocol.route={_ in (200,["code":503,"message":"demo failure"])}
        do{_=try await api.request("POST","/api/v2/status");XCTFail("must not accept business failure")}catch let PanelAPIError.business(n,_){XCTAssertEqual(n,503)}
        FixtureProtocol.route={_ in (401,["code":401])}
        do{_=try await api.request("POST","/api/v2/status");XCTFail("must not accept 401")}catch let PanelAPIError.http(n,_){XCTAssertEqual(n,401)}
        FixtureProtocol.route={_ in (200,["unexpected":"payload"])}
        do{_=try await api.request("GET","/api/v2/status");XCTFail("must reject an unrecognised response")}catch PanelAPIError.invalidResponse{}
    }
    func testAppBundleShipsBothNativeLocalizations() throws {
        for tag in ["en","zh-Hans"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource:tag,ofType:"lproj"))
            let localized = try XCTUnwrap(Bundle(path:path))
            XCTAssertEqual(localized.localizedString(forKey:"API 密钥",value:nil,table:nil), tag == "en" ? "API Key":"API 密钥")
        }
    }
    func testRemoteMemoFallbackIsOnlyForMissingRoute() async throws {
        let api=client()
        var fallback=""
        FixtureProtocol.route={request in
            XCTAssertEqual(request.url?.path, "/prefix/api/v2/core/settings/memo")
            return (200,["code":200,"data":"remote memo"])
        }
        let remote=try await ProfileMemoTransport.load(api) { "local memo" }
        XCTAssertEqual(remote.text,"remote memo"); XCTAssertFalse(remote.local)
        FixtureProtocol.route={_ in (404,["code":404])}
        let legacy=try await ProfileMemoTransport.load(api) { "local memo" }
        XCTAssertEqual(legacy.text,"local memo"); XCTAssertTrue(legacy.local)
        let wroteLocally=try await ProfileMemoTransport.save("old panel",api:api,local:false){fallback=$0}
        XCTAssertTrue(wroteLocally);XCTAssertEqual(fallback,"old panel")
        FixtureProtocol.route={_ in (403,["code":403])}
        do {
            _ = try await ProfileMemoTransport.save("must not save",api:api,local:false){fallback=$0}
            XCTFail("A denied remote save must remain an error")
        } catch let PanelAPIError.http(code,_) { XCTAssertEqual(code,403) }
        XCTAssertEqual(fallback,"old panel")
        FixtureProtocol.route={_ in (200,["code":200,"data":NSNull()])}
        let storedOnServer=try await ProfileMemoTransport.save("reported by server",api:api,local:false){fallback=$0}
        XCTAssertFalse(storedOnServer);XCTAssertEqual(fallback,"old panel")
    }

    func testProfileMetricsChooseRootDiskAndDoNotInventMissingCounts() {
        let s=ProfileSnapshot.parse(["hostname":"test","websiteNumber":0,"databaseNumber":"3","currentInfo":["cpuUsedPercent":"9","diskData":[["path":"/boot","usedPercent":20],["path":"/","usedPercent":63]]]])
        XCTAssertEqual(s.host,"test"); XCTAssertEqual(s.disk,63); XCTAssertEqual(s.cpu,9)
        XCTAssertEqual(s.counts[.websites],0); XCTAssertEqual(s.counts[.databases],3); XCTAssertNil(s.counts[.apps])
    }
    @MainActor func testProfilePersistsWithoutSecretAndSeparatesEndpoint() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let service="tests.\(UUID().uuidString)"
        let file=root.appendingPathComponent("profiles.json")
        let store=ServerStore(file:file,keychainService:service)
        var s=PanelServer(name:"Test",baseURL:URL(string:"https://panel.invalid")!)
        try store.save(s,key:"fixture-not-a-real-key");defer{try? store.remove(s.id)}
        XCTAssertFalse(try String(contentsOf:file,encoding:.utf8).contains("fixture-not-a-real-key"))
        let read=ServerStore(file:file,keychainService:service);XCTAssertEqual(try read.key(for:s.id),"fixture-not-a-real-key")
        s.name="Renamed";try read.importMetadata(s,key:nil);XCTAssertEqual(try read.key(for:s.id),"fixture-not-a-real-key")
        s.baseURL=URL(string:"https://other.invalid")!;try read.importMetadata(s,key:nil)
        XCTAssertThrowsError(try read.key(for:s.id))
        try read.remove(s.id);XCTAssertEqual(read.servers.count,0)
    }
}
