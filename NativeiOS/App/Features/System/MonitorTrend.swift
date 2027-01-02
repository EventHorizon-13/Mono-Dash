// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import Charts

/// Default to one trace. A second, dashed series is available for pairwise comparisons.
struct MonitorTrend: View {
    let history: [SysSample]
    let window: ClosedRange<Date>
    let metric: MonitorKind
    let compare: Bool
    @State private var inspection: Date?

    private var other: MonitorKind? { compare ? metric.comparison : nil }

    private var ceiling: Double? {
        let readings = history.flatMap { sample in
            [metric.reading(sample), other?.reading(sample)].compactMap { $0 }
        }
        guard let high = readings.max() else { return nil }
        if metric.isRate { return max(1, high * 1.08) }
        return max(10, ceil(high / 10) * 10)
    }

    private var selected: SysSample? {
        guard let inspection, window.contains(inspection) else { return nil }
        return history.min { abs($0.time.timeIntervalSince(inspection)) < abs($1.time.timeIntervalSince(inspection)) }
    }

    private func formatted(_ value: Double?) -> String {
        let (number, unit) = MonitorNumber.parts(value, rate: metric.isRate)
        return number + (metric.isRate && !unit.isEmpty ? " " : "") + unit
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let ceiling {
                plot(ceiling)
                    .frame(height: 170)
                    .chartXSelection(value: $inspection)
                    .accessibilityLabel(Text(metric.label))
                    .accessibilityIdentifier("trend." + metric.rawValue)
                HStack {
                    time(window.lowerBound)
                    Spacer(minLength: 2)
                    if let selected {
                        VStack(spacing: 2) {
                            time(selected.time)
                            Text(formatted(metric.reading(selected))).foregroundStyle(metric.ink)
                            if let other { Text(formatted(other.reading(selected))).foregroundStyle(other.ink) }
                        }
                    }
                    Spacer(minLength: 2)
                    time(window.upperBound)
                }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                if let other {
                    HStack(spacing: 16) {
                        legend(metric, dashed: false)
                        legend(other, dashed: true)
                    }.font(.caption)
                }
            } else {
                Text("暂无采样数据").font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).frame(height: 194)
            }
        }
        .onChange(of: metric) { _, _ in inspection = nil }
    }

    private func legend(_ kind: MonitorKind, dashed: Bool) -> some View {
        HStack(spacing: 6) {
            Path { path in
                path.move(to: CGPoint(x: 1, y: 2))
                path.addLine(to: CGPoint(x: 14, y: 2))
            }
            .stroke(kind.ink, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: dashed ? [3, 4] : []))
            .frame(width: 15, height: 4).accessibilityHidden(true)
            Text(kind.label).foregroundStyle(.secondary)
        }
    }

    private func time(_ date: Date) -> some View {
        Text(date.formatted(date: .omitted, time: .standard))
    }

    private func plot(_ maximum: Double) -> some View {
        Chart {
            ForEach(history) { point in
                if let value = metric.reading(point) {
                    AreaMark(x: .value("时间", point.time), y: .value("读数", value))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(LinearGradient(colors: [metric.ink.opacity(0.16), .clear],
                                                        startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("时间", point.time), y: .value("读数", value),
                             series: .value("指标", metric.rawValue))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(metric.ink)
                        .lineStyle(StrokeStyle(lineWidth: 2.1, lineCap: .round, lineJoin: .round))
                }
                if let other, let secondary = other.reading(point) {
                    LineMark(x: .value("时间", point.time), y: .value("读数", secondary),
                             series: .value("指标", other.rawValue))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(other.ink.opacity(0.88))
                        .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [4, 4]))
                }
            }
            if let selected {
                RuleMark(x: .value("时间", selected.time)).foregroundStyle(Color.secondary.opacity(0.5))
            }
            if let point = selected ?? history.last, let value = metric.reading(point) {
                PointMark(x: .value("时间", point.time), y: .value("读数", value))
                    .foregroundStyle(metric.ink.opacity(0.18)).symbolSize(185)
                PointMark(x: .value("时间", point.time), y: .value("读数", value))
                    .foregroundStyle(metric.ink).symbolSize(36)
            }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: window)
        .chartYScale(domain: 0.0...maximum)
        .chartYAxis {
            AxisMarks(values: [0.0, maximum / 2, maximum]) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6, dash: [2, 4]))
            }
        }
        .chartXAxis(.hidden)
        .padding(.horizontal, 5)
        .overlay(alignment: .topLeading) {
            Text(metric.isRate ? formatted(maximum) : (maximum / 100).formatted(.percent.precision(.fractionLength(0))))
                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                .padding(.trailing, 8).background(Color(uiColor: .secondarySystemGroupedBackground)).offset(y: -7)
        }
    }
}
