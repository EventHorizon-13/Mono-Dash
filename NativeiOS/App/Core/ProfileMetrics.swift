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
    var counts: [ProfileShortcut:Int] = [:]
    var error: String?
    static func parse(_ base: [String:Any]) -> Self {
        let current = base["currentInfo"] as? [String:Any] ?? [:]
        let disks = current["diskData"] as? [[String:Any]] ?? []
        let primary = disks.first { $0["path"] as? String == "/" } ?? disks.first
        let counts = Dictionary(uniqueKeysWithValues: ProfileShortcut.allCases.compactMap { item in
            sysInt(base[item.countKey]).flatMap { $0 >= 0 ? (item,$0) : nil }
        })
        return Self(host:base["hostname"] as? String ?? "", distro:(base["prettyDistro"] as? String) ?? (base["os"] as? String) ?? "", uptime:current["timeSinceUptime"] as? String ?? "", ip:base["ipV4Addr"] as? String ?? "", processes:sysInt(current["procs"]), cpu:sysNum(current["cpuUsedPercent"]), ram:sysNum(current["memoryUsedPercent"]), disk:sysNum(primary?["usedPercent"]), counts:counts)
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
    private var values: [ProfilePoint] = []
    func points(for url: URL) -> [ProfilePoint] { endpoint == url ? values : [] }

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
