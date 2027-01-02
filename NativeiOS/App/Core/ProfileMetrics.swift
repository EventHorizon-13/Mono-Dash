// SPDX-License-Identifier: GPL-3.0-only
import Foundation

enum ProfileShortcut: String, CaseIterable, Identifiable {
    case websites, databases, apps, tasks
    var id: Self { self }
    var countKey: String {
        switch self { case .websites: "websiteNumber"; case .databases: "databaseNumber"; case .apps: "appInstalledNumber"; case .tasks: "cronjobNumber" }
    }
}

struct ProfileSnapshot {
    var host = ""
    var distro = ""
    var uptime = ""
    var ip = ""
    var processes:Int?
    var latency:Int?
    var cpu: Double?
    var ram: Double?
    var disk: Double?
    var swap: Double?
    var uptimeSeconds: Int?
    var totals = ProfileTraffic()
    var speed = ProfileTraffic()
    var counts: [ProfileShortcut:Int] = [:]
    var error: String?
    static func parse(_ base: [String:Any]) -> Self {
        let current = base["currentInfo"] as? [String:Any] ?? [:]
        let disks = current["diskData"] as? [[String:Any]] ?? []
        let primary = disks.first { $0["path"] as? String == "/" } ?? disks.first
        let counts = Dictionary(uniqueKeysWithValues: ProfileShortcut.allCases.compactMap { item in
            sysInt(base[item.countKey]).flatMap { $0 >= 0 ? (item,$0) : nil }
        })
        return Self(host:base["hostname"] as? String ?? "", distro:(base["prettyDistro"] as? String) ?? (base["os"] as? String) ?? "", uptime:current["timeSinceUptime"] as? String ?? "", ip:base["ipV4Addr"] as? String ?? "", processes:sysInt(current["procs"]), cpu:sysNum(current["cpuUsedPercent"]), ram: MonitorValues.memory(current),
                    disk: MonitorValues.disk(primary), swap: MonitorValues.memory(current, swap: true),
                    uptimeSeconds: sysInt(current["uptime"]), totals: ProfileTraffic(current), counts: counts)
    }
}

struct ProfileTraffic {
    var sent: Double?
    var received: Double?
    var read: Double?
    var written: Double?
    init(_ data: SysObject = [:]) {
        sent = sysNum(data["netBytesSent"])
        received = sysNum(data["netBytesRecv"])
        read = sysNum(data["ioReadBytes"])
        written = sysNum(data["ioWriteBytes"])
    }
    func rates(since before: Self, seconds: Double) -> Self {
        var result = Self()
        result.sent = SysCounters.rate(previous: before.sent, current: sent, seconds: seconds)
        result.received = SysCounters.rate(previous: before.received, current: received, seconds: seconds)
        result.read = SysCounters.rate(previous: before.read, current: read, seconds: seconds)
        result.written = SysCounters.rate(previous: before.written, current: written, seconds: seconds)
        return result
    }
}

/// Short, in-memory history from the existing list polling loop. No extra requests.
struct ProfilePoint: Identifiable {
    var id: Date { time }
    let time: Date
    let percent: Double
}

struct ProfileTrace {
    private var endpoint: URL?
    private var lastTotals: (time: Date, totals: ProfileTraffic, uptime: Int?)?
    private var values: [ProfilePoint] = []
    func points(for url: URL) -> [ProfilePoint] { endpoint == url ? values : [] }

    mutating func observe(_ raw: ProfileSnapshot, for url: URL, at time: Date, interval: Int) -> ProfileSnapshot {
        var snapshot = raw
        if raw.error != nil {
            self = Self()
            return snapshot
        }
        if let last = lastTotals, endpoint == url {
            let elapsed = time.timeIntervalSince(last.time)
            let restarted = (raw.uptimeSeconds ?? Int.max) < (last.uptime ?? 0)
            if !restarted, elapsed > 0, elapsed <= Double(max(1, min(interval, 300))) * 2.5 {
                snapshot.speed = raw.totals.rates(since: last.totals, seconds: elapsed)
            } else {
                values.removeAll()
            }
        }
        append(raw.cpu, for: url, at: time, interval: interval)
        lastTotals = (time, raw.totals, raw.uptimeSeconds)
        return snapshot
    }

    mutating func append(_ value: Double?, for url: URL, at time: Date, interval: Int) {
        if url != endpoint {
            values.removeAll()
            endpoint = url
        }
        guard let value, value.isFinite, value >= 0 else {
            values.removeAll()
            return
        }
        if let last = values.last {
            let elapsed = time.timeIntervalSince(last.time)
            if elapsed <= 0 || elapsed > Double(max(1, min(interval, 300))) * 2.5 {
                values.removeAll()
            }
        }
        values.append(ProfilePoint(time: time, percent: value))
        if values.count > 32 { values.removeFirst(values.count - 32) }
    }
}
