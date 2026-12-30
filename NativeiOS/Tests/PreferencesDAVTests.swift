// SPDX-License-Identifier: GPL-3.0-only
import XCTest
import Foundation
@testable import MonoNative

private final class DAVFixture:URLProtocol {
    private static let lock=NSLock()
    private static var handler:((URLRequest)->(Int,[String:String],Data))?
    static func set(_ block:@escaping(URLRequest)->(Int,[String:String],Data)){lock.lock();handler=block;lock.unlock()}
    override class func canInit(with request:URLRequest)->Bool{request.url?.host=="dav-fixture.invalid"}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){
        Self.lock.lock();let response=Self.handler?(request);Self.lock.unlock()
        guard let(code,fields,data)=response,let url=request.url,let http=HTTPURLResponse(url:url,statusCode:code,httpVersion:"HTTP/1.1",headerFields:fields) else {client?.urlProtocol(self,didFailWithError:URLError(.badServerResponse));return}
        client?.urlProtocol(self,didReceive:http,cacheStoragePolicy:.notAllowed)
        if !data.isEmpty{client?.urlProtocol(self,didLoad:data)}
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading(){}
}
final class PreferencesDAVTests:XCTestCase {
    func testConditionalReadWriteThenConcurrentFailure() async throws {
        let source=NativeSnapshot(updatedAt:"2026-12-01T00:00:00.000Z",servers:[],tombstones:[:])
        let initial=try source.data()
        let dav=try NativeDAV(base:"https://dav-fixture.invalid/root",path:"folder/data.json",username:"test",password:"synthetic") {
            let c=URLSessionConfiguration.ephemeral;c.protocolClasses=[DAVFixture.self];return c
        }
        let expectation=expectation(description:"GET, PUT, stale PUT");expectation.expectedFulfillmentCount=3
        var calls=0
        DAVFixture.set{r in
            calls += 1;defer{expectation.fulfill()}
            XCTAssertEqual(r.url?.path,"/root/folder/data.json")
            XCTAssertEqual(r.value(forHTTPHeaderField:"Authorization"),"Basic "+Data("test:synthetic".utf8).base64EncodedString())
            if calls==1 {XCTAssertEqual(r.httpMethod,"GET");return (200,["ETag":"\"revision1\""],initial)}
            XCTAssertEqual(r.httpMethod,"PUT");XCTAssertEqual(r.value(forHTTPHeaderField:"If-Match"),"\"revision1\"")
            return (calls==2 ? 204:412,[:],Data())
        }
        let(snapshot,condition)=try await dav.read();XCTAssertEqual(snapshot,source);XCTAssertEqual(condition?.0,"If-Match")
        try await dav.write(source,condition:condition)
        do{try await dav.write(source,condition:condition);XCTFail("must report a concurrent revision")}catch{XCTAssertTrue(error.localizedDescription.contains("未覆盖"))}
        await fulfillment(of:[expectation],timeout:2)
    }
    func testMissingFileGetsIfNoneMatchAndNoUnsafeOverwrite() async throws {
        let dav=try NativeDAV(base:"https://dav-fixture.invalid",path:"data.json",username:"",password:""){
            let c=URLSessionConfiguration.ephemeral;c.protocolClasses=[DAVFixture.self];return c}
        DAVFixture.set{_ in (404,[:],Data())}
        let(snapshot,condition)=try await dav.read();XCTAssertNil(snapshot);XCTAssertEqual(condition?.0,"If-None-Match")
        do {try await dav.write(.empty,condition:nil);XCTFail("unconditional overwrite")}catch{XCTAssertTrue(error.localizedDescription.contains("ETag"))}
    }
}
