// SPDX-License-Identifier: GPL-3.0-only
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@main struct PortableContracts {
    static func main() throws {
        var count = 0
        func verify(_ ok: Bool, _ label: String) throws {
            guard ok else { throw NSError(domain:"Contract \(label)",code:1) }
            count += 1
        }
        func fails(_ f: () throws -> Void) -> Bool { do { try f(); return false } catch { return true } }
        try verify(FilePaths.absolute("/srv//./中文") == "/srv/中文","directory normalization")
        try verify(fails{_=try FilePaths.absolute("/srv/../other")},"path traversal")
        try verify(fails{_=try FilePaths.leaf("a\r\nb")},"multipart controls")
        let spec=FileSearchSpec(path:"/tmp",query:"ab",hidden:false,recursive:true,sort:"size",descending:true)
        let body=spec.body(page:3)
        try verify(body["page"] as? Int == 3 && body["pageSize"] as? Int == 100 && body["sortOrder"] as? String == "descending","file paging")
        let raw=Data([0x00,0xff,0x11])
        let payload=try FileTransferWire.multipart(raw,name:"x.bin",directory:"/srv",index:1,chunks:3,chunked:true,boundary:"Fixture-Boundary")
        try verify(payload.range(of:raw) != nil,"preserve binary")
        try verify(payload.range(of:Data("name=\"chunkIndex\"".utf8)) != nil && payload.range(of:Data("name=\"chunkCount\"".utf8)) != nil,"multipart field names")
        let response=HTTPURLResponse(url:URL(string:"https://fixture.invalid")!,statusCode:200,httpVersion:nil,headerFields:nil)!
        try verify(fails{try FileTransferWire.validate(response,uploadJSON:Data(#"{"code":500}"#.utf8))},"business errors")
        try FileTransferWire.validate(response,uploadJSON:Data(#"{"code":200}"#.utf8))
        let m=PanelPTY.command(Data("✓".utf8))
        try verify(m["data"] as? String == Data("✓".utf8).base64EncodedString(),"UTF-8 PTY")
        try verify(PanelTerminalTarget.container(id:"demo",user:"nobody",command:"/bin/sh").query(cols:0,rows:2)["cols"] == "2","terminal dimension floor")
        try verify(PanelTerminalTarget.database(type:"mysql",name:"demo").query(cols:80,rows:24)["database"]=="demo","database PTY target")
        try verify(SysCounters.rate(previous:0,current:1024,seconds:0.5)==2048,"monotonic bytes/sec")
        try verify(SysCounters.rate(previous:100,current:1,seconds:2)==nil,"reset does not become a negative bitrate")
        try verify(sysNum(Double.infinity)==nil && sysNum("NaN")==nil,"non-finite measurements")
        try verify(SysJob.parseIDs("12,-1,0,wat,4")==[12,4],"backup targets")
        let snapshot=ProfileSnapshot.parse(["websiteNumber":0,"appInstalledNumber":"8","currentInfo":["cpuUsedPercent":"9","diskData":[["path":"/boot","usedPercent":20],["path":"/","usedPercent":63]]]])
        try verify(snapshot.disk == 63 && snapshot.cpu == 9,"dashboard numbers and system disk")
        try verify(snapshot.counts[.websites] == 0 && snapshot.counts[.apps] == 8,"quick links use source counts")
        try verify(snapshot.counts[.databases] == nil && snapshot.counts[.tasks] == nil,"missing is not zero")
        try verify(ProfileSnapshot.parse(["currentInfo":["diskData":[["path":"/mnt","usedPercent":"7"]]]]).disk == 7,"single drive fallback")
        let host = URL(string: "https://fixture.invalid")!
        let start = Date(timeIntervalSince1970: 1000)
        var trace = ProfileTrace()
        for n in 0..<45 {
            trace.append(Double(n), for: host, at: start.addingTimeInterval(Double(n)), interval: 1)
        }
        try verify(trace.points(for: host).count == 32 && trace.points(for: host).first?.percent == 13, "bounded CPU history")
        try verify(trace.points(for: host.appendingPathComponent("other")).isEmpty, "profiles never share history")
        trace.append(0, for: host, at: start.addingTimeInterval(80), interval: 1)
        try verify(trace.points(for: host).count == 1 && trace.points(for: host).last?.percent == 0, "gap splits the trace, zero remains valid")
        trace.append(nil, for: host, at: start.addingTimeInterval(81), interval: 1)
        try verify(trace.points(for: host).isEmpty, "missing data breaks the trace")
        let now = try Date.ISO8601FormatStyle().parse("2027-01-02T02:00:00Z")
        var local = Calendar(identifier: .gregorian)
        local.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        func cert(_ expiry: String, _ status: String = "ready") -> CertificateValidity {
            CertificateValidity(status: status, expiry: expiry, now: now, calendar: local)
        }
        try verify(cert("2027-02-06T09:02:25Z").state == .valid, "ready certificate")
        try verify(cert("2027-01-15T23:30:00.123Z").days == 14, "UTC to local day with fractional seconds")
        try verify(cert("2027-01-16T08:00:00+08:00").state == .soon, "two week reminder")
        try verify(cert("2027-01-02T11:30:00+08:00").state == .soon, "same day still active")
        try verify(cert("2027-01-02T02:00:00Z").state == .expired, "exact expiration instant")
        try verify(cert("0001-01-01T00:00:00Z").state == .unknown, "absent expiry is not valid")
        try verify(cert("2027-02-01T00:00:00Z", "failed").state == .failed, "server error wins")
        try verify(cert("", "pending").state == .pending, "pending without date")
        try verify(AppSummary.description(["description":"English","shortDescZh":" 中文 "], chinese:true)=="中文","prefer localized store copy")
        try verify(AppSummary.description(["description":"English","shortDescZh":" "], chinese:true)=="English","fallback to single description")
        // The status field can itself be an entire host record, including a private host ID.
        let hostRecord = #"{"hostname":"private-name","hostId":"private-token","virtualizationSystem":"","virtualizationRole":""}"#
        func hostValue(_ raw: Any) -> String {
            let result = PanelHostFields.normalized(["virtualizationSystem":raw])
            return sysText(result["virtualizationSystem"])
        }
        try verify(hostValue(hostRecord) == "—", "empty host virtualization does not reveal the record")
        try verify(hostValue("kvm") == "KVM", "scalar provider")
        try verify(hostValue(["virtualizationSystem":"docker","hostId":"hidden"]) == "Docker", "nested provider")
        try verify(hostValue(#"{"virtualizationSystem":"kvm","virtualizationRole":"guest","hostId":"private-token"}"#).hasPrefix("KVM · "), "role")
        try verify(hostValue("{\"hostname\":\"private-name\"") == "—", "broken JSON never becomes a label")
        try verify(hostValue(["hostname":"private-name","hostId":"private-token"]) == "—", "unknown object")
        try verify(hostValue("[\"private-token\"]") == "—" && hostValue(NSNull()) == "—", "array and null")
        try verify(hostValue(UUID().uuidString) == "—", "bare device id is not a hypervisor")
        try verify(hostValue("\"{\\\"virtualizationSystem\\\":\\\"qemu\\\"}\"") == "QEMU", "twice encoded host")
        try verify(PanelHostFields.virtualization(["virtualizationSystem":"", "virtualizationRole":"guest"]) != nil, "role alone")
        try verify(MonitorValues.memory(["swapMemoryTotal":0,"swapMemoryUsedPercent":0], swap:true) == nil, "disabled swap")
        try verify(MonitorValues.memory(["memoryUsed":65,"memoryTotal":100]) == 65, "memory ratio")
        try verify(MonitorValues.disk(["used":0,"total":100]) == 0, "true zero disk")
        var flow = ProfileTrace()
        func readRate(_ sent:Int, _ uptime:Int, _ delta:Double, _ url:URL) -> Double? {
            let reading = ProfileSnapshot.parse(["currentInfo":["netBytesSent":sent, "uptime":uptime, "cpuUsedPercent":1]])
            return flow.observe(reading, for:url, at:start.addingTimeInterval(delta), interval:5).speed.sent
        }
        try verify(readRate(100, 10, 0, host) == nil, "first sample")
        try verify(readRate(200, 15, 5, host) == 20, "real time rate")
        try verify(readRate(300, 1, 10, host) == nil, "reboot")
        try verify(readRate(400, 31, 40, host) == nil, "background gap")
        try verify(readRate(450, 36, 45, host.appendingPathComponent("elsewhere")) == nil, "different endpoint")
        print("PASS: \(count) file/terminal/monitor/profile/catalog/certificate contracts (production Swift, no real host).")
    }
}
