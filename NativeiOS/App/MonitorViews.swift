// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import Charts

extension Color {
    // Light and dark values are paired by meaning rather than the current screen.
    fileprivate static func monitorColor(_ light: UInt32, _ dark: UInt32,
                                         increased: (UInt32, UInt32)) -> Color {
        Color(uiColor: UIColor { traits in
            let pair = traits.accessibilityContrast == .high ? increased : (light, dark)
            let rgb = traits.userInterfaceStyle == .dark ? pair.1 : pair.0
            return UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
    static let monitorBlue = monitorColor(0x3866A7, 0x91B8F5, increased: (0x214E8B, 0xACCBFF))
    static let monitorViolet = monitorColor(0x775B9E, 0xBDABE5, increased: (0x53387B, 0xD4C4F5))
    static let monitorOchre = monitorColor(0x906120, 0xE6BB82, increased: (0x734307, 0xF8CE96))
    static let monitorJade = monitorColor(0x16765F, 0x79C9B0, increased: (0x0C5A48, 0x99DFC8))
    static let monitorOnline = monitorColor(0x399A79, 0x69BE9F, increased: (0x0C5A48, 0x99DFC8))
    static let monitorSpark = monitorColor(0x5B7FB6, 0x8FADE2, increased: (0x214E8B, 0xACCBFF))

    static let monitorPaper = Color(uiColor: UIColor { traits in
        if traits.accessibilityContrast == .high { return .systemBackground }
        return traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.051, green: 0.059, blue: 0.067, alpha: 1)
            : UIColor(red: 0.992, green: 0.992, blue: 0.988, alpha: 1)
    })
}

enum MonitorKind: String, Identifiable, CaseIterable {
    case cpu, memory, disk, download, upload
    var id: Self { self }
    var label: LocalizedStringKey {
        switch self {
        case .cpu: "CPU"
        case .memory: "内存"
        case .disk: "磁盘"
        case .download: "下载"
        case .upload: "上传"
        }
    }
    var ink: Color {
        switch self {
        case .cpu: .monitorBlue
        case .memory: .monitorViolet
        case .disk, .upload: .monitorOchre
        case .download: .monitorJade
        }
    }
    var isRate: Bool { self == .download || self == .upload }
    var comparison: Self? {
        switch self {
        case .cpu: .memory
        case .memory: .cpu
        case .download: .upload
        case .upload: .download
        case .disk: nil
        }
    }
    func reading(_ sample: SysSample) -> Double? {
        switch self {
        case .cpu: sample.cpu
        case .memory: sample.memory
        case .disk: sample.disk
        case .download: sample.received
        case .upload: sample.sent
        }
    }
}

/// Use a smaller unit on the same baseline. Keep missing data distinct from zero.
struct MonitorNumber: View {
    let value: Double?
    var rate = false
    var compact = false
    var terminal = false
    var emphasis: Color? = nil
    @ScaledMetric(relativeTo: .title) private var large: CGFloat = 31
    @ScaledMetric(relativeTo: .body) private var small: CGFloat = 19
    @ScaledMetric(relativeTo: .title2) private var medium: CGFloat = 24

    static func parts(_ value: Double?, rate: Bool, compact: Bool = false) -> (String, String) {
        guard let value, value.isFinite, value >= 0 else { return ("—", "") }
        if !rate { return (value.formatted(.number.precision(.fractionLength(compact ? 0 : 1))), "%") }
        let names = ["B/s", "KB/s", "MB/s", "GB/s", "TB/s"]
        var number = value
        var unit = 0
        while number >= 1024 && unit < names.count - 1 {
            number /= 1024
            unit += 1
        }
        return (number.formatted(.number.precision(.fractionLength(0...(number < 10 ? 2 : 0)))), names[unit])
    }

    var body: some View {
        let (digits, suffix) = Self.parts(value, rate: rate, compact: compact)
        let size = compact ? small : (rate ? medium : large)
        HStack(alignment: .firstTextBaseline, spacing: rate ? 4 : 1) {
            Text(digits)
                .font(.system(size: size, weight: .medium, design: terminal ? .monospaced : .default))
                .monospacedDigit()
                .foregroundStyle(emphasis ?? Color.primary)
            if !suffix.isEmpty {
                Text(suffix).font(.system(size: size * (compact ? 0.72 : 0.60)))
                    .foregroundStyle(emphasis ?? Color.secondary)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
    }
}

struct ProfileReadings: View {
    let snapshot: ProfileSnapshot
    let terminal: Bool
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        if type.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) { readings(stacked: false) }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { readings(stacked: false) }
                HStack(spacing: 12) { readings(stacked: true) }
            }
        }
    }

    private func readings(stacked: Bool) -> some View {
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 7))
        return ForEach([MonitorKind.cpu, .memory, .disk]) { item in
            let number = item == .cpu ? snapshot.cpu : (item == .memory ? snapshot.ram : snapshot.disk)
            layout {
                HStack(spacing: 4) {
                    Circle().fill(item.ink).frame(width: 6, height: 6).accessibilityHidden(true)
                    Text(item.label).font(.footnote).foregroundStyle(.secondary)
                }.fixedSize()
                MonitorNumber(value: number, compact: true, terminal: terminal)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct ProfileSparkline: View {
    let points: [ProfilePoint]
    var body: some View {
        if points.count >= 2 {
            Chart(points) { point in
                AreaMark(x: .value("时间", point.time), y: .value("CPU", point.percent))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(LinearGradient(colors: [Color.monitorSpark.opacity(0.105), .clear],
                                                    startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("时间", point.time), y: .value("CPU", point.percent))
                    .interpolationMethod(.monotone).foregroundStyle(Color.monitorSpark)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
            .chartXAxis(.hidden).chartYAxis(.hidden).chartLegend(.hidden)
            .chartYScale(domain: 0.0...max(10, (points.map(\.percent).max() ?? 0) * 1.10))
            .frame(width: 108, height: 38)
            .accessibilityHidden(true)
        }
    }
}

struct PanelSymbol: View {
    let name: String
    var size: CGFloat = 40
    private var ink: Color {
        switch name {
        case "lock.shield", "lock.fill", "checkmark.seal", "shield.lefthalf.filled",
             "arrow.triangle.2.circlepath", "chart.xyaxis.line", "waveform.path.ecg",
             "bubble.left.and.bubble.right": return .monitorJade
        case "cylinder", "square.3.layers.3d", "square.stack.3d.up", "tray.2",
             "square.grid.2x2", "list.bullet.rectangle", "cpu", "network": return .monitorViolet
        case "clock", "archivebox", "externaldrive", "chart.pie", "internaldrive",
             "camera.viewfinder", "wrench.adjustable": return .monitorOchre
        case "terminal", "key.horizontal", "switch.2": return .secondary
        default: return .monitorBlue
        }
    }

    var body: some View {
        Image(systemName: name)
            .font(.system(size: size * 0.52, weight: .medium))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(ink)
            .frame(width: size, height: size)
            .background(ink.opacity(0.115), in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct PanelDestination: View {
    let title: LocalizedStringKey
    let symbol: String
    var body: some View {
        HStack(spacing: 12) {
            PanelSymbol(name: symbol, size: 30)
            Text(title).foregroundStyle(.primary)
        }.padding(.vertical, 2)
    }
}

struct PanelStatus: View {
    let title: LocalizedStringKey
    let active: Bool
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: active ? "circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: active ? 7 : 12))
                .foregroundStyle(active ? Color.monitorOnline : .orange).accessibilityHidden(true)
            Text(title).font(.subheadline)
        }
    }
}
