// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// Fixed slots keep the newest sample on the right. Missing data leaves a gap.
struct MiniHistory: View {
    let values: [Double?]
    let ink: Color
    var slots = 24
    var line = false
    var percent = false

    var body: some View {
        let numbers = Array(values.suffix(slots))
        let maximum = percent ? 100.0 : max(0.01, (numbers.compactMap { $0 }.max() ?? 0) * 1.08)
        Canvas { context, size in
            let step = size.width / CGFloat(slots)
            let bottom = max(2, size.height - 2)
            let offset = slots - numbers.count
            let color = GraphicsContext.Shading.color(ink)
            if line {
                var grid = Path()
                for i in 0...4 {
                    let y = bottom * CGFloat(i) / 4
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: size.width, y: y))
                }
                for i in 0...7 {
                    let x = size.width * CGFloat(i) / 7
                    grid.move(to: CGPoint(x: x, y: 0))
                    grid.addLine(to: CGPoint(x: x, y: bottom))
                }
                context.stroke(grid, with: .color(.secondary.opacity(0.17)), style: StrokeStyle(lineWidth: 0.6, dash: [3, 3]))
            }
            var previous: CGPoint?
            for i in 0..<slots {
                let x = (CGFloat(i) + 0.5) * step
                let width = max(1, min(9, step * 0.65))
                if !line {
                    let slot = CGRect(x: x - width/2, y: 1, width: width, height: bottom)
                    context.fill(Path(roundedRect: slot, cornerRadius: width/2), with: .color(ink.opacity(0.09)))
                }
                guard i >= offset, let v = numbers[i - offset], v.isFinite, v >= 0 else {
                    previous = nil
                    continue
                }
                let height = max(1.8, CGFloat(min(1, v / maximum)) * (bottom - 1))
                let point = CGPoint(x: x, y: bottom - height + 1)
                if line {
                    if let previous {
                        var edge = Path()
                        edge.move(to: previous)
                        edge.addLine(to: point)
                        var area = edge
                        area.addLine(to: CGPoint(x: point.x, y: bottom))
                        area.addLine(to: CGPoint(x: previous.x, y: bottom))
                        area.closeSubpath()
                        context.fill(area, with: .linearGradient(Gradient(colors: [ink.opacity(0.27), ink.opacity(0.015)]),
                                                             startPoint: .zero, endPoint: CGPoint(x: 0, y: bottom)))
                        context.stroke(edge, with: color, style: StrokeStyle(lineWidth: 1.9, lineCap: .round))
                    }
                    if previous == nil || i == slots - 1 {
                        context.fill(Path(ellipseIn: CGRect(x: x - 2, y: point.y - 2, width: 4, height: 4)), with: color)
                    }
                    previous = point
                } else {
                    let bar = CGRect(x: x - width/2, y: point.y, width: width, height: height)
                    context.fill(Path(roundedRect: bar, cornerRadius: width/2), with: color)
                }
            }
        }.accessibilityHidden(true)
    }
}

struct MetricTiles: View {
    let history: [SysSample]
    let current: SysObject
    let disk: SysObject?
    @Binding var focus: MonitorKind
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    private var stack: AnyLayout {
        type >= .xxLarge ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
    }

    var body: some View {
        VStack(spacing: 12) {
            stack {
                network(.upload, total: "netBytesSent")
                network(.download, total: "netBytesRecv")
            }
            stack {
                memory(.memory, key: "memory")
                memory(.swap, key: "swapMemory")
            }
            if ["load1", "load5", "load15"].contains(where: { sysNum(current[$0]) != nil }) { loads }
            storage
        }.buttonStyle(.plain)
    }

    private func tile<Content: View>(_ kind: MonitorKind, value: Double?,
                                    @ViewBuilder body: () -> Content) -> some View {
        let text = MonitorNumber.text(value, rate: kind.isRate)
        let active = focus == kind
        return Button {
            focus = active ? .cpu : kind
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        heading(kind, active: active).fixedSize()
                        Spacer(minLength: 0)
                        amount(text, kind).fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        heading(kind, active: active)
                        amount(text, kind)
                    }
                }
                body()
            }
            .padding(13)
            .monitorSurface(kind.ink)
            .overlay {
                if active { RoundedRectangle(cornerRadius: 19, style: .continuous).strokeBorder(kind.ink.opacity(0.78), lineWidth: 1.25) }
            }
        }
        .accessibilityLabel(Text(kind.label))
        .accessibilityValue(Text(verbatim: text))
        .accessibilityHint(active ? Text("返回 CPU 趋势") : Text("查看趋势"))
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("metric." + kind.rawValue)
    }

    private func heading(_ kind: MonitorKind, active: Bool) -> some View {
        HStack(spacing: 5) {
            MonoGlyph(active && differentiate ? .checked : kind.symbol, size: 16)
                .foregroundStyle(kind.ink)
            Text(kind.label).foregroundStyle(.primary)
        }.font(.footnote.weight(.semibold))
    }
    private func amount(_ text: String, _ kind: MonitorKind) -> some View {
        Text(text).font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(kind.ink)
    }
    private func network(_ kind: MonitorKind, total: String) -> some View {
        let values = history.map { kind.reading($0) }
        return tile(kind, value: values.last ?? nil) {
            MiniHistory(values: values, ink: kind.ink, slots: 36, line: true).frame(height: 53)
            HStack(spacing: 5) {
                Text("累计")
                Text(MonitorNumber.bytes(sysNum(current[total]))).monospacedDigit()
            }.font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.83)
        }
    }
    private func memory(_ kind: MonitorKind, key: String) -> some View {
        let total = sysNum(current[key + "Total"])
        let used = sysNum(current[key + "Used"])
        let value = MonitorValues.memory(current, swap: kind == .swap)
        return tile(kind, value: value) {
            MiniHistory(values: history.map { kind.reading($0) }, ink: kind.ink, percent: true)
                .frame(height: 38)
            if total == 0 && kind == .swap {
                Text("未启用").font(.caption).foregroundStyle(.secondary).frame(minHeight: 30)
            } else {
                capacity(used, total)
            }
        }
    }
    private func capacity(_ used: Double?, _ total: Double?) -> some View {
        HStack(spacing: 2) {
            VStack(alignment: .leading, spacing: 1) {
                Text("已用").foregroundStyle(.secondary)
                Text(MonitorNumber.bytes(used)).fontWeight(.medium)
            }
            Spacer(minLength: 3)
            VStack(alignment: .trailing, spacing: 1) {
                Text("总计").foregroundStyle(.secondary)
                Text(MonitorNumber.bytes(total)).fontWeight(.medium)
            }
        }.font(.caption.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8)
    }
    private var loads: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) {
                MonoGlyph(.meter, size: 16).foregroundStyle(Color.monitorViolet)
                Text("平均负载").font(.subheadline.weight(.semibold))
            }
            stack {
                load(1, ink: .monitorJade)
                load(5, ink: .monitorCyan)
                load(15, ink: .monitorViolet)
            }
        }.padding(14).monitorSurface(.monitorViolet, wash: 0.025)
    }
    private func load(_ minutes: Int, ink: Color) -> some View {
        let key = "load\(minutes)"
        let values = history.map { point in
            minutes == 1 ? point.load1 : (minutes == 5 ? point.load5 : point.load15)
        }
        return VStack(spacing: 6) {
            MiniHistory(values: values, ink: ink, slots: 15).frame(height: 28)
            HStack(spacing: 2) {
                Text("\(minutes) 分钟").foregroundStyle(.secondary)
                Spacer(minLength: 1)
                Text(sysNum(current[key])?.formatted(.number.precision(.fractionLength(2))) ?? "—")
                    .fontWeight(.semibold).monospacedDigit()
            }.font(.caption).lineLimit(1).minimumScaleFactor(0.78)
        }.frame(maxWidth: .infinity)
    }
    private var storage: some View {
        let usage = MonitorValues.disk(disk)
        return tile(.disk, value: usage) {
            if let usage {
                ProgressView(value: min(100, max(0, usage)), total: 100).tint(Color.monitorCyan)
            }
            capacity(sysNum(disk?["used"]), sysNum(disk?["total"]))
        }
    }
}
