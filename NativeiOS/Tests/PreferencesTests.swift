// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import MonoNative

final class PreferencesTests:XCTestCase {
    private let id=UUID().uuidString.lowercased()
    private let t0="2026-06-15T02:00:00.000000Z"
    private let t1="2026-06-16T02:00:00.125Z"
    func upstreamRow(_ date:String,secret:String?=nil)->NativeSyncRow {
        .init(syncId:id,name:"测试",host:"example.invalid",port:8443,isHttps:true,allowInsecureConnections:false,sortIndex:0,createdAt:t0,updatedAt:date,apiKey:secret)
    }
    func testMultiServerImportAndMergeDoNotDependOnStoreProducts() throws {
        let entries: [[String:Any]] = (1...6).map {
            ["name":"Machine \($0)", "host":"node-\($0).invalid", "port":443, "isHttps":true]
        }
        let input = try JSONSerialization.data(withJSONObject: entries)
        let imported = try NativeSnapshot.readPortable(input)
        let original = NativeSnapshot(updatedAt:t0,servers:[upstreamRow(t0)],tombstones:[:])
        let combined = original.merged(imported)
        XCTAssertEqual(combined.servers.count, 7)
        XCTAssertEqual(try NativeSnapshot.read(combined.scrub().data()).servers.count, 7)
        XCTAssertEqual(combined.merged(imported).servers.count, 7)
    }

    func testUpstreamPayloadRoundtripAndScrub() throws {
        let snap=NativeSnapshot(updatedAt:t1,servers:[upstreamRow(t1,secret:"synthetic-not-a-key")],tombstones:[:])
        XCTAssertEqual(try NativeSnapshot.read(snap.data()),snap)
        let scrubbed=try snap.scrub().data()
        XCTAssertFalse(String(decoding:scrubbed,as:UTF8.self).contains("synthetic-not-a-key"))
        XCTAssertNil(try NativeSnapshot.read(scrubbed).servers.first?.apiKey)
    }
    func testLocalArrayMigrationKeepsStableIdentity() throws {
        let raw=Data(#"[{"id":2,"host":"legacy.invalid","port":9999,"isHttps":true,"name":"Legacy"}]"#.utf8)
        let first=try NativeSnapshot.readPortable(raw),again=try NativeSnapshot.readPortable(raw)
        XCTAssertEqual(first.servers.first?.id,again.servers.first?.id)
        XCTAssertEqual(first.servers.first?.url?.host,"legacy.invalid")
        XCTAssertNil(first.servers.first?.apiKey)
        XCTAssertThrowsError(try NativeSnapshot.read(raw)) // local JSON cannot replace a remote vault.
    }
    func testTombstoneWinsTieAndNewerResurrectionSurvives() {
        let base=NativeSnapshot(updatedAt:t0,servers:[upstreamRow(t0)],tombstones:[:])
        let gone=NativeSnapshot(updatedAt:t0,servers:[],tombstones:[id:t0])
        XCTAssertTrue(base.merged(gone).servers.isEmpty); XCTAssertTrue(gone.merged(base).servers.isEmpty)
        let newer=NativeSnapshot(updatedAt:t1,servers:[upstreamRow(t1)],tombstones:[:])
        XCTAssertEqual(gone.merged(newer).servers.count,1)
        XCTAssertEqual(newer.merged(gone).servers.count,1)
    }
    func testMetadataChangeDoesNotDiscardKeyForEquivalentEndpoint() throws {
        let first=upstreamRow(t0,secret:"synthetic-key")
        var newer=upstreamRow(t1);newer.name="Renamed"
        let a=NativeSnapshot(updatedAt:t0,servers:[first],tombstones:[:])
        let b=NativeSnapshot(updatedAt:t1,servers:[newer],tombstones:[:])
        let merged=try XCTUnwrap(a.merged(b).servers.first)
        XCTAssertEqual(merged.name,"Renamed")
        XCTAssertEqual(merged.apiKey,"synthetic-key")
        var changed=newer;changed.host="different.invalid"
        let different=NativeSnapshot(updatedAt:t1,servers:[changed],tombstones:[:])
        XCTAssertNil(a.merged(different).servers.first?.apiKey)
        XCTAssertTrue(NativeSyncRow.equivalentEndpoint(URL(string:"https://EXAMPLE.invalid/")!,URL(string:"https://example.invalid:443")!))
        XCTAssertFalse(NativeSyncRow.equivalentEndpoint(URL(string:"https://example.invalid/path")!,URL(string:"https://example.invalid/other")!))
        XCTAssertFalse(NativeSyncRow.equivalentEndpoint(URL(string:"https://example.invalid")!,URL(string:"http://example.invalid")!))
    }
    func testBadSchemasAndOriginRejected() throws {
        var item=upstreamRow(t0);item.host="user@host.invalid/path"
        let invalid=NativeSnapshot(updatedAt:t1,servers:[item],tombstones:[:])
        XCTAssertThrowsError(try NativeSnapshot.read(invalid.data()))
        XCTAssertThrowsError(try NativeSnapshot.read(Data("{}".utf8)))
        let repeated=NativeSnapshot(updatedAt:t1,servers:[upstreamRow(t0),upstreamRow(t0)],tombstones:[:])
        XCTAssertThrowsError(try NativeSnapshot.read(repeated.data()))
    }
    func testDAVBuildsScopedURLAndRejectsInsecureOrEscapedPaths() throws {
        let dav=try NativeDAV(base:"https://dav.example.invalid/dav",path:"/mono-dash/data.json",username:"",password:"")
        XCTAssertEqual(dav.target.absoluteString,"https://dav.example.invalid/dav/mono-dash/data.json")
        XCTAssertThrowsError(try NativeDAV(base:"http://dav.example.invalid",path:"file",username:"u",password:"p"))
        XCTAssertThrowsError(try NativeDAV(base:"https://dav.example.invalid",path:"../file",username:"",password:""))
        XCTAssertThrowsError(try NativeDAV(base:"https://u:p@dav.example.invalid",path:"file",username:"",password:""))
    }
    @MainActor func testLockAcceptsOnlySixASCIIDigits() {
        XCTAssertTrue(MonoLock.isPIN("019276"));XCTAssertFalse(MonoLock.isPIN("11111"));XCTAssertFalse(MonoLock.isPIN("１２３４５６"));XCTAssertFalse(MonoLock.isPIN("123.56"))
    }
    func testUntrustedTransportHeadersRejectedBeforeKeychainWrite() {
        XCTAssertThrowsError(try NativeRequestPrefs.putHeaders("1Panel-Token: test"))
        XCTAssertThrowsError(try NativeRequestPrefs.putHeaders("Connection: keep-alive"))
        XCTAssertThrowsError(try NativeRequestPrefs.putHeaders("A: x\na: y"))
    }
}
