// SPDX-License-Identifier: GPL-3.0-only
// Linux-only executable smoke test against the same Swift used in the iOS target.
// swiftc OperationsContracts.swift OperationsContractProbe.swift -o /tmp/op-probe && /tmp/op-probe
#if os(Linux)
  import Foundation

  @main struct OperationsContractProbe {
    static func main() throws {
      var checks = 0
      func check(_ value: Bool, _ message: String) {
        precondition(value, message)
        checks += 1
      }
      func rejects(_ f: () throws -> Void) -> Bool {
        do {
          try f()
          return false
        } catch { return true }
      }
      let scopes = try OpFirewallRules.scopes("iptables")
      check(scopes.count == 6, "expected v4/v6 plus before/base/after")
      check(opText(scopes[3], "family") == "ipv6", "IPv6 missing")
      check((try OpFirewallRules.scopes("ufw")).count == 1, "UFW requires single scope")
      check(rejects { _ = try OpFirewallRules.scopes("unsupported") }, "unknown backend accepted")
      for p in ["0", "65536", "443-80", "3:3:3", "-1", "xx"] {
        check(rejects { _ = try OpFirewallRules.ports(p) }, "invalid port accepted")
      }
      check(try OpFirewallRules.ports("10:21") == "10-21", "range normalization")
      check(try OpFirewallRules.family("192.0.2.0/24") == "ipv4", "IPv4")
      check(try OpFirewallRules.family("2001:db8:1::/64") == "ipv6", "IPv6")
      for ip in ["::/129", "192.0.2.1/33", "bad.addr", "1.2.3.4/", "192.0.2.1/1/1"] {
        check(rejects { _ = try OpFirewallRules.family(ip) }, "invalid address accepted")
      }
      let v: OpMap = [
        "sourceAddress": "192.0.2.0/24,2001:db8::1", "destinationPort": "443,444-445",
        "protocol": "tcp/udp", "action": "accept",
      ]
      check(try OpFirewallRules.expand(v, "nftables").count == 8, "unified expansion count")
      let ufw = try OpFirewallRules.expand(
        ["destinationPort": "443", "protocol": "tcp/udp"], "ufw")
      check(ufw.count == 1 && opText(ufw[0], "protocol") == "all", "ufw single port both protocols")
      check(rejects { _ = try OpFirewallRules.expand([:], "ufw") }, "empty rule accepted")
      check(
        rejects {
          _ = try OpFirewallRules.expand(
            ["destinationPort": Array(repeating: "443", count: 501).joined(separator: ",")],
            "iptables")
        }, "expansion limit")
      let scope = try OpFirewallRules.scope("nftables", "ipv4")
      var r: OpMap = [
        "state": "managed", "rule": ["scope": scope],
        "desired": ["uuid": "x", "origin": "adopted"],
      ]
      check(OpRuleCapabilities(row: r).edit && OpRuleCapabilities(row: r).delete, "owned rule")
      r["observed"] = ["protected": true]
      check(
        !OpRuleCapabilities(row: r).managed && !OpRuleCapabilities(row: r).delete,
        "protected observed object")
      r["observed"] = [:] as OpMap
      r["state"] = "drifted"
      check(!OpRuleCapabilities(row: r).delete && !OpRuleCapabilities(row: r).edit, "drifted rule")
      r["match"] = "missing"
      check(OpRuleCapabilities(row: r).delete, "missing managed rule")
      r = [
        "state": "external", "rule": ["scope": scope],
        "observed": ["parseStatus": "supported", "instanceKey": "sample"],
      ]
      check(OpRuleCapabilities(row: r).adopt, "adopt supported rule")
      r["observed"] = ["parseStatus": "supported"]
      check(!OpRuleCapabilities(row: r).adopt, "nft cannot adopt absent locator")
      check(try opItems(["items": NSNull(), "total": 0]).isEmpty, "legacy empty page")
      check(rejects { _ = try opItems(["nonsense": true]) }, "invalid envelope")
      check(try opHref("容器-1").contains("%"), "escaped name")
      check(rejects { _ = try opHref("..") }, "invalid path")
      let legacyRules: [Any] = [
        ["address": "Anywhere", "port": "443", "protocol": "tcp", "strategy": "accept"],
        ["address": "::/0", "port": "443", "protocol": "tcp", "strategy": "drop"],
        ["port": "443", "protocol": "udp", "strategy": "drop"],
        ["port": "443", "protocol": "udp", "strategy": "drop"],
        ["port": "65536", "protocol": "tcp", "strategy": "accept"], "bad",
      ]
      let cases = try LegacyImportRule.preview(
        legacyRules, existing: [["port": "443", "protocol": "tcp", "strategy": "accept"]])
      check(
        cases.map(\.state) == [.duplicate, .conflict, .new, .duplicate, .invalid, .invalid],
        "legacy import reconciliation")
      check(
        cases.map(\.enabled) == [false, true, true, false, false, false], "legacy selection safety")
      check(
        try LegacyImportRule.preview(
          [["address": "bad address", "port": "80", "strategy": "accept", "protocol": "tcp"]],
          existing: [])[0].state == .invalid, "legacy address")
      check(
        rejects {
          _ = try LegacyImportRule.preview(Array(repeating: "a", count: 501), existing: [])
        }, "legacy safety limit")
      let counts = OpComposeData.counts([
        "containerNumber": 4, "containers": [["state": "RUNNING"], ["state": "exited"]],
      ])
      check(counts.running == 1 && counts.total == 4, "legacy compose data")
      check(
        OpComposeData.env(["b": "x=y", "a": "1"]) == ["a=1", "b=x=y"],
        "compose map environment stays intact")
      check(OpComposeData.env("ONE=1\nTWO=2") == ["ONE=1", "TWO=2"], "compose string environment")
      let search: OpMap = ["total": 34, "items": [["containerID": "b"], ["containerID": "a"], ["containerID": "c"]]]
      let stats: [OpMap] = [["containerID": "a", "cpuPercent": 30, "memoryUsage": 1024], ["containerID": "b", "cpuPercent": 2.5, "memoryUsage": 4096]]
      let cpuSorted = try OpContainerData.annotate(search, stats: stats, sort: "cpuPercent")
      check(opNumber(cpuSorted, "total") == 34, "annotated pagination remains authoritative")
      check(try opItems(cpuSorted).map {opText($0,"containerID")} == ["a","b","c"], "CPU sorting uses live metrics")
      let memorySorted = try OpContainerData.annotate(search, stats: stats, sort: "memoryUsage")
      check(try opItems(memorySorted).map {opText($0,"containerID")} == ["b","a","c"], "memory sorting uses bytes")
      let noStats = try OpContainerData.annotate(search, stats: nil, sort: "cpuPercent")
      check(try opItems(noStats).map {opText($0,"containerID")} == ["b","a","c"], "stats unavailable keeps original order")
      check(try opItems(noStats).allSatisfy { $0["__stats"] == nil }, "missing stats remain absent")
      check(OpFirewallData.noticeCodes([["code": "default_policy"], ["unexpected": true]]) == ["default_policy"], "unified notices from upstream object DTO")
      check(OpFirewallData.noticeCodes(["runtime_permanent_mismatch"]) == ["runtime_permanent_mismatch"], "legacy string notices")
      check(OpFirewallData.serviceActions(["name":"nftables", "isActive":true, "pingStatus":"None"], unified:true).isEmpty, "direct unified lifecycle uses rules chains")
      check(OpFirewallData.serviceActions(["name":"ufw", "isActive":false, "pingStatus":"None"], unified:true).map { $0.1 } == ["start"], "only available start for inactive firewall")

      let pageOne = OpRecordScope(page: 1, query: "", foreground: true)
      let pageTwo = OpRecordScope(page: 2, query: "", foreground: true)
      let searched = OpRecordScope(page: 2, query: "worker", foreground: true)
      let background = OpRecordScope(page: 1, query: "", foreground: false)
      var gate = OpRecordRefreshGate()
      check(gate.begin(background, quiet: false) == nil, "background may not start")
      let initial = gate.begin(pageOne, quiet: false)!
      check(gate.accepts(initial, in: pageOne), "initial foreground load accepted")
      check(gate.begin(pageOne, quiet: true) == nil, "poll does not replace active load")
      check(!gate.accepts(initial, in: pageTwo), "page changed invalidates old reply")
      let nextPage = gate.begin(pageTwo, quiet: false)!
      check(!gate.accepts(initial, in: pageOne), "late generation rejected")
      check(gate.accepts(nextPage, in: pageTwo), "new page accepted")
      gate.finish(initial)
      check(gate.active == nextPage, "late finish does not clear new request")
      check(!gate.accepts(nextPage, in: searched), "late query reply rejected")
      gate.finish(nextPage)
      let poll = gate.begin(pageTwo, quiet: true)!
      let explicit = gate.begin(pageTwo, quiet: false)!
      check(!gate.accepts(poll, in: pageTwo), "manual refresh supersedes poll")
      check(!gate.accepts(explicit, in: background), "inactive scene rejects completion")
      gate.invalidate()
      check(!gate.accepts(explicit, in: pageTwo) && gate.active == nil, "hidden scene invalidates pending response")
      let reopened = gate.begin(pageTwo, quiet: false)!
      check(reopened != explicit && gate.accepts(reopened, in: pageTwo), "reopen uses fresh generation")
      let importPaths = "/images/first.tar\n/images/has,comma.tar\n/images/has space.tar\n/images/first.tar\n"
      check(OpServerPathSelection.lines(importPaths) == ["/images/first.tar","/images/has,comma.tar","/images/has space.tar"], "manual archive list deduplicated without losing comma or spaces")
      check(OpServerPathSelection.pickerValue(importPaths) == "/images/first.tar,/images/has space.tar", "shared multi-picker avoids ambiguous comma paths")
      check(OpServerPathSelection.applyingPicker("/images/has space.tar,/images/next.tar", to: importPaths) == "/images/has,comma.tar\n/images/has space.tar\n/images/next.tar", "deselect normal path while preserving manual comma path")
      check(OpServerPathSelection.applyingPicker("", to: importPaths) == "/images/has,comma.tar", "clear picker values only")
      check(OpServerPathSelection.adding("/images/another,comma.tar", to: importPaths).hasSuffix("/images/another,comma.tar"), "single-file picker adds comma path")
      check(OpServerPathSelection.adding("/images/first.tar", to: importPaths).split(separator:"\n").count == 3, "single-file duplicate ignored")
      check(OpServerPathSelection.adding("bad\npath", to: importPaths) == importPaths, "newline path cannot enter multiline archive list")
      print("PASS: \(checks) operations contract checks (real Swift, no live server)")
    }
  }
#endif
