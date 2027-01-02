// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI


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
    static let monitorBlue = monitorColor(0x136AC4, 0x39A5FF, increased: (0x214E8B, 0xACCBFF))
    static let monitorViolet = monitorColor(0x7644BE, 0xBD82FF, increased: (0x53387B, 0xD4C4F5))
    static let monitorOchre = monitorColor(0xA9560B, 0xFF983F, increased: (0x734307, 0xF8CE96))
    static let monitorJade = monitorColor(0x087A61, 0x26D3A0, increased: (0x0C5A48, 0x99DFC8))
    static let monitorOnline = monitorColor(0x399A79, 0x69BE9F, increased: (0x0C5A48, 0x99DFC8))
    static let monitorSpark = monitorColor(0x337DC8, 0x5CB5FF, increased: (0x214E8B, 0xACCBFF))
    static let monitorCyan = monitorColor(0x007687, 0x25CBE3, increased: (0x00535B, 0x7DEEFF))
    static let monitorRose = monitorColor(0xC52858, 0xFF577E, increased: (0xA01D48, 0xFF97AC))
    static let monitorCard = monitorColor(0xFFFFFF, 0x191C25, increased: (0xFFFFFF, 0x212632))
    static let monitorPaper = monitorColor(0xF2F3F7, 0x080A10, increased: (0xE7EAF0, 0x000000))

}

enum MonitorKind: String, Identifiable, CaseIterable {
    case cpu, memory, disk, download, upload, swap
    var id: Self { self }
    var label: LocalizedStringKey {
        switch self {
        case .cpu: "CPU"
        case .memory: "内存"
        case .disk: "磁盘"
        case .download: "下载"
        case .upload: "上传"
        case .swap: "交换空间"
        }
    }
    var ink: Color {
        switch self {
        case .cpu: .monitorBlue
        case .memory: .monitorViolet
        case .disk: .monitorCyan
        case .upload: .monitorJade
        case .download: .monitorCyan
        case .swap: .monitorOchre
        }
    }
    var symbol: String {
        switch self {
        case .cpu: "cpu"
        case .memory: "memorychip.fill"
        case .swap: "arrow.triangle.2.circlepath"
        case .disk: "internaldrive.fill"
        case .upload: "arrow.up.circle.fill"
        case .download: "arrow.down.circle.fill"
        }
    }
    var isRate: Bool { self == .download || self == .upload }
    var comparison: Self? {
        switch self {
        case .cpu: .memory
        case .memory: .cpu
        case .download: .upload
        case .upload: .download
        case .disk, .swap: nil
        }
    }
    func reading(_ sample: SysSample) -> Double? {
        switch self {
        case .cpu: sample.cpu
        case .memory: sample.memory
        case .disk: sample.disk
        case .download: sample.received
        case .upload: sample.sent
        case .swap: sample.swap
        }
    }
}

enum MonitorNumber {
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

    static func text(_ value: Double?, rate: Bool = false, compact: Bool = false) -> String {
        let pair = parts(value, rate: rate, compact: compact)
        return pair.0 + (rate && !pair.1.isEmpty ? " " : "") + pair.1
    }

    static func bytes(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0 else { return "—" }
        let pair = parts(value, rate: true)
        return pair.0 + " " + String(pair.1.dropLast(2))
    }
}

struct MonitorBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    var body: some View {
        Color.monitorPaper.overlay(alignment: .topTrailing) {
            if !solid {
                RadialGradient(colors: [Color.monitorCyan.opacity(scheme == .dark ? 0.145 : 0.085), .clear],
                               center: .topTrailing, startRadius: 0, endRadius: 395)
            }
        }.ignoresSafeArea()
    }
}

private struct MonitorSurface: ViewModifier {
    var ink: Color
    var amount: Double
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 19, style: .continuous)
        content.frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    Color.monitorCard
                    if !solid {
                        LinearGradient(colors: [.clear, ink.opacity(amount * (scheme == .dark ? 1.0 : 0.58))],
                                       startPoint: .bottomLeading, endPoint: .topTrailing)
                    }
                }.clipShape(shape)
            }
            .overlay { shape.strokeBorder(Color.primary.opacity(contrast == .increased ? 0.23 : 0.065), lineWidth: 0.75) }
            .contentShape(shape)
    }
}

extension View {
    func monitorSurface(_ ink: Color, wash: Double = 0.04) -> some View {
        modifier(MonitorSurface(ink: ink, amount: wash))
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
        case "terminal", "bolt.fill", "key.horizontal", "app.badge": return .monitorRose
        case "circle.lefthalf.filled", "widget.small", "arrow.triangle.2.circlepath.circle.fill": return .monitorViolet
        case "timer", "rectangle.grid.1x2", "clock.arrow.circlepath": return .monitorOchre
        case "arrow.clockwise", "language", "globe.asia.australia": return .monitorJade
        default: return .monitorBlue
        }
    }

    var body: some View {
        Image(systemName: name)
            .font(.system(size: size * 0.57, weight: .medium))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(ink)
            .frame(width: size, height: size)
            .background(ink.opacity(0.115), in: RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct PanelDestination: View {
    let title: LocalizedStringKey
    let symbol: String
    var body: some View {
        HStack(spacing: 12) {
            PanelSymbol(name: symbol, size: 29)
            Text(title).font(.subheadline).foregroundStyle(.primary)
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
