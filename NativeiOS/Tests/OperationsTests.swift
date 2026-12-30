import Foundation
// SPDX-License-Identifier: GPL-3.0-only
import XCTest

@testable import MonoNative

private final class OperationsURLFixture: URLProtocol {
  static var reply: ((URLRequest) -> (Int, [String: Any]))?
  override class func canInit(with request: URLRequest) -> Bool {
    request.url?.host == "mono-operations.invalid"
  }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    let (status, obj) = Self.reply?(request) ?? (500, [:])
    let r = HTTPURLResponse(
      url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
      headerFields: ["Content-Type": "application/json"])!
    client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: obj))
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}
final class OperationsTests: XCTestCase {
  func api() -> PanelAPI {
    let c = URLSessionConfiguration.ephemeral
    c.protocolClasses = [OperationsURLFixture.self]
    return PanelAPI(
      server: PanelServer(
        name: "不使用真实服务器", baseURL: URL(string: "https://mono-operations.invalid")!),
      key: "fixture-only", configuration: c)
  }
  func testCompatDoesNotTreatAuthAsLegacyOrWrite() async throws {
    let f = OpFirewall(api: api())
    var paths = [String]()
    OperationsURLFixture.reply = { r in
      paths.append(r.url!.path)
      return (401, ["code": 401])
    }
    do {
      _ = try await f.verified(false, "port", [:])
      XCTFail("must not write")
    } catch let e as PanelAPIError { XCTAssertEqual(e.status, 401) }
    XCTAssertEqual(paths, ["/api/v2/hosts/firewall/settings"])
  }
  func testCompatStopsWrongMutationAfterUpgrade() async throws {
    let f = OpFirewall(api: api())
    var paths = [String]()
    OperationsURLFixture.reply = { r in
      paths.append(r.url!.path)
      return (200, ["code": 200, "data": [:]])
    }
    do {
      _ = try await f.verified(false, "port", [:])
      XCTFail("must not apply old semantics to new route")
    } catch is OpError {}
    XCTAssertEqual(paths.count, 1)
  }
  func testLegacyReadOnlyProbeAndCorrectDeleteEndpoint() async throws {
    let f = OpFirewall(api: api())
    var paths = [String]()
    OperationsURLFixture.reply = { r in
      let p = r.url!.path
      paths.append(p)
      if p.hasSuffix("settings") { return (404, ["code": 404]) }
      return (200, ["code": 200, "data": NSNull()])
    }
    _ = try await f.verified(
      false, "batch",
      [
        "type": "port",
        "rules": [
          opLegacy(
            ["address": "Anywhere", "port": "443", "protocol": "tcp", "strategy": "accept"], "port",
            "remove")
        ],
      ])
    XCTAssertEqual(paths, ["/api/v2/hosts/firewall/settings", "/api/v2/hosts/firewall/batch"])
    XCTAssertEqual(opLegacy(["address": "Anywhere"], "port", "remove")["address"] as? String, "")
  }
  func testUnifiedTaskRequiresQueuedID() async throws {
    let f = OpFirewall(api: api())
    var paths = [String]()
    OperationsURLFixture.reply = { r in
      paths.append(r.url!.path)
      return (200, ["code": 200, "data": [:]])
    }
    do {
      _ = try await f.verified(true, "rules", ["items": []])
      XCTFail("must not report accepted without queued ID")
    } catch is OpError {}
    XCTAssertEqual(paths, ["/api/v2/hosts/firewall/settings", "/api/v2/hosts/firewall/rules"])
  }
  func testContainerRefreshCannotApplyLateOrHiddenReplies() throws {
    let visible = OpRecordScope(page: 1, query: "", foreground: true)
    let hidden = OpRecordScope(page: 1, query: "", foreground: false)
    let search = OpRecordScope(page: 1, query: "new", foreground: true)
    var gate = OpRecordRefreshGate()
    XCTAssertNil(gate.begin(hidden, quiet: false))
    let poll = try XCTUnwrap(gate.begin(visible, quiet: true))
    XCTAssertNil(gate.begin(visible, quiet: true))
    XCTAssertFalse(gate.accepts(poll, in: search))
    let manual = try XCTUnwrap(gate.begin(visible, quiet: false))
    XCTAssertFalse(gate.accepts(poll, in: visible))
    gate.finish(poll)
    XCTAssertEqual(gate.active, manual)
    gate.invalidate()
    XCTAssertFalse(gate.accepts(manual, in: visible))
    XCTAssertNotEqual(try XCTUnwrap(gate.begin(visible, quiet: false)), manual)
  }
  func testImageMultiPickerRetainsCommaPathsAndSpaces() throws {
    let original = "/server/has,comma.tar\n/server/space separated.tar"
    XCTAssertEqual(OpServerPathSelection.pickerValue(original), "/server/space separated.tar")
    XCTAssertEqual(OpServerPathSelection.applyingPicker("/server/new.tar", to: original),
      "/server/has,comma.tar\n/server/new.tar")
    let added = OpServerPathSelection.adding("/server/new,archive.tar", to: original)
    XCTAssertEqual(try OpServerPathSelection.lines(added).map { try FilePaths.absolute($0) },
      ["/server/has,comma.tar", "/server/space separated.tar", "/server/new,archive.tar"])
  }
  func testJobLogCompatibilityFallsBackOnlyOnMissingPath() async throws {
    let api = api()
    var paths = [String]()
    var nodes = [String]()
    OperationsURLFixture.reply = { r in
      let p = r.url!.path
      paths.append(p)
      nodes.append(
        URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems?.first(where: {
          $0.name == "operateNode"
        })?.value ?? "")
      return p.hasSuffix("/task")
        ? (405, ["code": 405]) : (200, ["code": 200, "data": ["lines": ["fixture"]]])
    }
    let log = opMap(try await opReadJob(api, id: "fixture", unifiedFirewall: false))
    XCTAssertEqual(opLines(log, "lines"), ["fixture"])
    XCTAssertEqual(paths, ["/api/v2/files/read/task", "/api/v2/files/read"])
    XCTAssertEqual(nodes, ["local", "local"])
    paths = []
    OperationsURLFixture.reply = { r in
      paths.append(r.url!.path)
      return (401, ["code": 401])
    }
    do {
      _ = try await opReadJob(api, id: "fixture", unifiedFirewall: false)
      XCTFail("Auth error should stop without probing alternative URLs")
    } catch let e as PanelAPIError { XCTAssertEqual(e.status, 401) }
    XCTAssertEqual(paths, ["/api/v2/files/read/task"])
  }
  func testScopeAndLogicalRuleExpansion() throws {
    XCTAssertEqual(try OpFirewallRules.scopes("nftables").count, 6)
    XCTAssertEqual(try OpFirewallRules.scopes("ufw").count, 1)
    let d: OpMap = [
      "sourceAddress": "192.0.2.1/32,2001:db8::/64", "destinationPort": "443,8000:8080",
      "protocol": "tcp/udp", "action": "accept",
    ]
    let rules = try OpFirewallRules.expand(d, "iptables")
    XCTAssertEqual(rules.count, 8)
    XCTAssertTrue(
      rules.contains {
        opText(opMap($0["scope"]), "family") == "ipv6"
          && opText($0, "destinationPort") == "8000-8080"
      })
    XCTAssertThrowsError(
      try OpFirewallRules.expand(["sourceAddress": "", "destinationPort": ""], "ufw"))
    XCTAssertThrowsError(
      try OpFirewallRules.expand(
        ["sourceAddress": "2001:db8::1/130", "destinationPort": "443"], "ufw"))
    XCTAssertThrowsError(try OpFirewallRules.ports("443-80"))
    XCTAssertThrowsError(try OpFirewallRules.ports("65536"))
    XCTAssertThrowsError(try OpFirewallRules.scope("unknown", "ipv4"))
  }
  func testProtectionGates() throws {
    let scope = try OpFirewallRules.scope("nftables", "ipv4")
    var r: OpMap = [
      "state": "managed", "rule": ["scope": scope], "desired": ["uuid": "x", "origin": "adopted"],
      "observed": [:],
    ]
    XCTAssertTrue(OpRuleCapabilities(row: r).edit)
    r["state"] = "drifted"
    XCTAssertFalse(OpRuleCapabilities(row: r).delete)
    r["match"] = "missing"
    XCTAssertTrue(OpRuleCapabilities(row: r).delete)
    r["observed"] = ["protected": true]
    XCTAssertFalse(OpRuleCapabilities(row: r).managed)
    r = [
      "state": "external", "desired": [:],
      "observed": ["parseStatus": "supported", "instanceKey": "instance"], "rule": ["scope": scope],
    ]
    XCTAssertTrue(OpRuleCapabilities(row: r).adopt)
    r["rule"] = ["scope": try OpFirewallRules.scope("nftables", "ipv4", "1PANEL_BASIC_BEFORE")]
    XCTAssertFalse(OpRuleCapabilities(row: r).adopt)
    XCTAssertTrue(OpRuleCapabilities(row: r).deleteBefore)
  }
  func testQueuedJobIsNotReportedAsCompleted() async throws {
    let api = api()
    OperationsURLFixture.reply = { r in (200, ["code": 200, "data": NSNull()]) }
    let outcome = try await opJob(
      api, "containers/operate", ["names": ["fixture"], "operation": "start"])
    let receipt = try XCTUnwrap(outcome as? OpJobReceipt)
    XCTAssertNotNil(UUID(uuidString: receipt.id))
  }
  func testListValidationAndEncoding() throws {
    XCTAssertThrowsError(try opItems(["unexpected": "data"]))
    XCTAssertEqual(try opItems(["items": NSNull(), "total": 0]).count, 0)
    XCTAssertEqual(try opHref("x/y"), "x%2Fy")
    XCTAssertThrowsError(try opHref(".."))
  }
}
