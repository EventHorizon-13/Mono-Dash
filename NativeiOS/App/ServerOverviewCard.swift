// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct ServerOverviewCard: View {
    let server: PanelServer
    let snapshot: ProfileSnapshot?
    let history: [ProfilePoint]
    @AppStorage("mono.cardStyle") private var style = "simple"
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    private var terminal: Bool { style == "terminal" }

    private var accent: Color {
        if snapshot?.error != nil { return .secondary }
        let system = (snapshot?.distro ?? "").lowercased()
        if system.contains("debian") || system.contains("armbian") { return .monitorRose }
        if system.contains("ubuntu") { return .monitorOchre }
        if system.contains("alpine") { return .monitorCyan }
        if system.contains("rocky") { return .monitorJade }
        return .monitorBlue
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            header
            if let snapshot {
                if let error = snapshot.error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                } else {
                    if terminal {
                        Text([snapshot.host, snapshot.distro, snapshot.ip].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                        if let processes = snapshot.processes {
                            LabeledContent("进程", value: String(processes)).font(.caption)
                        }
                    }
                    gauges(snapshot)
                    VStack(spacing: 7) {
                        speedLine("网络", first: snapshot.speed.sent, second: snapshot.speed.received,
                                  up: "arrow.up.right", down: "arrow.down.right")
                        speedLine("I/O", first: snapshot.speed.written, second: snapshot.speed.read,
                                  up: "arrow.up", down: "arrow.down")
                    }
                    cpuStrip
                }
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).frame(height: 60)
            }
        }
        .padding(15)
        .monitorSurface(accent, wash: 0.15)
    }

    private var header: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) :
            AnyLayout(HStackLayout(alignment: .center, spacing: 6))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "server.rack").foregroundStyle(accent)
                    Text(server.name).lineLimit(type.isAccessibilitySize ? nil : 2)
                }.font(.subheadline.weight(.semibold))
                Text(server.baseURL.host() ?? server.baseURL.absoluteString)
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            if !type.isAccessibilitySize { Spacer(minLength: 0) }
            if let snapshot {
                if snapshot.error != nil {
                    Label("连接失败", systemImage: "exclamationmark.circle.fill")
                        .foregroundStyle(Color.monitorRose).font(.caption.weight(.medium))
                } else {
                    HStack(spacing: 8) {
                        if let duration = snapshot.uptimeSeconds, duration >= 0 {
                            HStack(spacing: 3) {
                                Image(systemName: "clock")
                                if duration >= 86_400 { Text("\(duration / 86_400) 天") }
                                else if duration >= 3600 { Text("\(duration / 3600) 小时") }
                                else { Text("\(duration / 60) 分钟") }
                            }.foregroundStyle(.secondary)
                        }
                        if let ms = snapshot.latency {
                            HStack(spacing: 4) {
                                Image(systemName: differentiate ? "checkmark.circle" : "circle.fill")
                                    .font(differentiate ? .caption : .system(size: 5))
                                Text("\(ms) ms").fontWeight(.semibold)
                            }.padding(.horizontal, 7).padding(.vertical, 4)
                                .foregroundStyle(Color.monitorJade)
                                .background(Color.monitorJade.opacity(0.12), in: Capsule())
                        }
                    }.font(.caption.monospacedDigit()).fixedSize(horizontal: !type.isAccessibilitySize, vertical: true)
                }
            }
        }.padding(.trailing, 30)
    }

    private func gauges(_ data: ProfileSnapshot) -> some View {
        let count = type >= .xxLarge ? 2 : 4
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: count), spacing: 13) {
            circle(.cpu, data.cpu)
            circle(.memory, data.ram)
            circle(.swap, data.swap)
            circle(.disk, data.disk)
        }
    }
    private func circle(_ kind: MonitorKind, _ value: Double?) -> some View {
        let percent = value.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let size: CGFloat = type.isAccessibilitySize ? 78 : 50
        return VStack(spacing: 5) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.08), lineWidth: 4.5)
                if let percent, percent > 0 {
                    Circle().trim(from: 0, to: CGFloat(min(percent, 100) / 100))
                        .stroke(kind.ink, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Text(MonitorNumber.text(percent, compact: true))
                    .font(.system(.footnote, design: terminal ? .monospaced : .rounded, weight: .semibold))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.67).padding(5)
            }.frame(width: size, height: size)
            Text(kind == .swap ? LocalizedStringKey("交换") : kind.label)
                .font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
    }
    private func speedLine(_ label: LocalizedStringKey, first: Double?, second: Double?,
                           up: String, down: String) -> some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
            : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            HStack(spacing: 4) {
                Image(systemName: up).foregroundStyle(Color.monitorJade)
                Text(MonitorNumber.text(first, rate: true)).monospacedDigit()
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text(label).foregroundStyle(.secondary).font(.caption2.weight(.medium))
            HStack(spacing: 4) {
                Image(systemName: down).foregroundStyle(Color.monitorCyan)
                Text(MonitorNumber.text(second, rate: true)).monospacedDigit()
            }.frame(maxWidth: .infinity, alignment: type.isAccessibilitySize ? .leading : .trailing)
        }.font(.system(.footnote, design: terminal ? .monospaced : .default, weight: .medium))
            .lineLimit(1).minimumScaleFactor(0.78)
    }
    private var cpuStrip: some View {
        HStack(spacing: 7) {
            Text("CPU").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            MiniHistory(values: history.map { Optional($0.percent) }, ink: .monitorBlue, slots: 32, percent: true)
                .frame(height: 19)
        }.accessibilityHidden(true)
    }
}
