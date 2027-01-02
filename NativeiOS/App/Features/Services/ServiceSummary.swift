// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Calendar days are local. Expiration itself always uses the exact instant.
struct CertificateValidity {
    enum State: Equatable { case valid, soon, expired, failed, pending, unknown }
    let state: State
    let expiration: Date?
    let days: Int?
    let rawStatus: String

    init(status: String, expiry: String, now: Date = Date(), calendar: Calendar = .current) {
        let normalized = status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        rawStatus = status.trimmingCharacters(in: .whitespacesAndNewlines)
        let end = Self.parse(expiry, calendar: calendar)
        expiration = end
        let remaining = end.flatMap { calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                                            to: calendar.startOfDay(for: $0)).day }
        days = remaining
        if ["error","failed","failure","fail","invalid","revoked"].contains(normalized) {
            state = .failed
        } else if ["expired","expire"].contains(normalized) || end.map({ $0 <= now }) == true {
            state = .expired
        } else if ["pending","applying","processing","waiting","renewing","init","creating"].contains(normalized) {
            state = .pending
        } else if let remaining, (0...14).contains(remaining) {
            state = .soon
        } else if ["ready","valid","issued","success","active","normal"].contains(normalized), end != nil {
            state = .valid
        } else {
            state = .unknown
        }
    }

    private static func parse(_ input: String, calendar: Calendar) -> Date? {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.hasPrefix("0001-"), !s.hasPrefix("0000-") else { return nil }
        if s.count == 10 || s.count == 13, let t = Int64(s), t > 0 {
            return Date(timeIntervalSince1970: Double(t) / (s.count == 13 ? 1000 : 1))
        }
        if let date = try? Date.ISO8601FormatStyle().parse(s) { return date }
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(s) { return date }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = calendar.timeZone
        format.dateFormat = s.count == 10 ? "yyyy-MM-dd" : "yyyy-MM-dd HH:mm:ss"
        return format.date(from: s)
    }
}

enum AppSummary {
    static func description(_ row: [String:Any], chinese: Bool) -> String {
        let zh = ["shortDescZh","shortDescZH","descriptionZh","descriptionZH"]
        let en = ["shortDescEn","shortDescEN","descriptionEn","descriptionEN"]
        let fields = chinese ? zh + ["description","shortDesc"] + en : en + ["description","shortDesc"] + zh
        for key in fields {
            let text: String?
            if let map = row[key] as? [String:String] {
                let order = chinese ? ["zh","zh-CN","zh-Hans","cn","en"] : ["en","en-US","zh","zh-CN"]
                text = order.compactMap { map[$0] }.first { !$0.isEmpty }
            } else { text = row[key] as? String }
            if let text {
                let clean = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
                if !clean.isEmpty { return clean }
            }
        }
        return ""
    }
}
