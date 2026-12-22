import SwiftUI
import ClipCore
import NetCore

/// Dedicated in-notch Network Speed & Bandwidth dashboard (replaces the standalone Control Center Network view).
struct NotchNetworkView: View {
    @ObservedObject private var speed = SpeedMeterViewModel.shared
    @ObservedObject private var clipVM = ClipBarViewModel.shared
    @State private var downloadHistory: [Double] = Array(repeating: 0, count: 40)
    @State private var uploadHistory: [Double] = Array(repeating: 0, count: 40)
    @State private var confirmResetMonth = false
    @State private var confirmResetAll = false

    private var statusColor: Color {
        if !speed.isSpeedMeterEnabled { return .orange }
        if speed.samplingError != nil { return .red }
        return speed.interfaceInfo.isConnected ? .mint : .secondary
    }

    var body: some View {
        let formatted = FluxSpeedMenuBarRenderer.format(
            uploadBytes: Double(speed.currentSpeed.bytesOutPerSec),
            downloadBytes: Double(speed.currentSpeed.bytesInPerSec),
            useBits: clipVM.settings.networkUseBits
        )

        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 12) {
                // Header status strip
                HStack(spacing: 8) {
                    Label(speed.interfaceInfo.isConnected ? speed.interfaceInfo.typeName : "No active connection",
                          systemImage: speed.interfaceInfo.isConnected ? "wifi" : "wifi.slash")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                    if !speed.interfaceInfo.name.isEmpty {
                        Text(speed.interfaceInfo.name)
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.06), in: Capsule())
                    }
                    Spacer()
                    HStack(spacing: 5) {
                        Circle().fill(statusColor).frame(width: 6, height: 6)
                        Text(speed.statusText)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(statusColor)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(statusColor.opacity(0.14), in: Capsule())
                }
                .padding(.horizontal, 2)

                // Hero Download / Upload rate cards
                HStack(spacing: 12) {
                    rateCard(
                        title: "Download",
                        symbol: "arrow.down",
                        value: formatted.downloadValue,
                        unit: formatted.downloadUnit,
                        tint: .mint
                    )
                    rateCard(
                        title: "Upload",
                        symbol: "arrow.up",
                        value: formatted.uploadValue,
                        unit: formatted.uploadUnit,
                        tint: .cyan
                    )
                }

                // Live dual-series sparkline chart
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Live Throughput")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.82))
                        Spacer()
                        HStack(spacing: 12) {
                            legendDot("Down", color: .mint)
                            legendDot("Up", color: .cyan)
                        }
                    }
                    ThroughputChart(downloads: downloadHistory, uploads: uploadHistory)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Live throughput")
                        .accessibilityValue("Download \(formatted.downloadValue) \(formatted.downloadUnit), upload \(formatted.uploadValue) \(formatted.uploadUnit)")
                        .frame(height: 82)
                }
                .padding(14)
                .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75))

                // Usage totals grid
                HStack(spacing: 10) {
                    usageCard(title: "Session", usage: speed.sessionUsage, tint: .white)
                    usageCard(title: "Today", usage: speed.todayUsage, tint: .mint)
                    usageCard(title: "This Month", usage: speed.monthUsage, tint: .cyan)
                }

                // Compact controls + resets
                HStack(spacing: 14) {
                    Toggle("Menu bar", isOn: fluxSetting(\.networkMeterVisible))
                    .toggleStyle(.switch)
                    .controlSize(.small)

                    Toggle("Monitor", isOn: fluxSetting(\.isSpeedMeterEnabled))
                    .toggleStyle(.switch)
                    .controlSize(.small)

                    Toggle("Bits per second", isOn: fluxSetting(\.networkUseBits))
                    .toggleStyle(.switch)
                    .controlSize(.small)

                    Spacer(minLength: 4)

                    Button("Reset Month") { confirmResetMonth = true }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("Reset All", role: .destructive) { confirmResetAll = true }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .font(.system(size: 11.5))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.7))

                NetworkPersistenceNotice(speed: speed)
                if let error = speed.samplingError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 14)
        }
        .onReceive(speed.$currentSpeed) { sample in
            downloadHistory.append(Double(sample.bytesInPerSec))
            if downloadHistory.count > 40 { downloadHistory.removeFirst() }
            uploadHistory.append(Double(sample.bytesOutPerSec))
            if uploadHistory.count > 40 { uploadHistory.removeFirst() }
        }
        .confirmationDialog("Reset this month's bandwidth total?", isPresented: $confirmResetMonth) {
            Button("Reset Month", role: .destructive) { speed.resetMonthUsage() }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Reset all recorded bandwidth history?", isPresented: $confirmResetAll) {
            Button("Reset All", role: .destructive) { speed.resetAllUsage() }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func rateCard(title: String, symbol: String, value: String, unit: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
            }
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(value)
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(unit)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(tint)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [tint.opacity(0.11), Color.white.opacity(0.03)], startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(tint.opacity(0.24), lineWidth: 0.75)
        )
    }

    private func usageCard(title: String, usage: BandwidthUsage, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(usage.formattedTotal)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint == .white ? .white : tint)
                .lineLimit(1)
            HStack(spacing: 8) {
                Text("↓ \(Self.shortBytes(usage.bytesIn))")
                    .foregroundStyle(.mint.opacity(0.9))
                Text("↑ \(Self.shortBytes(usage.bytesOut))")
                    .foregroundStyle(.cyan.opacity(0.9))
            }
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.7))
    }

    private func legendDot(_ title: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(title).font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
    }

    private static func shortBytes(_ bytes: UInt64) -> String {
        let value = Double(bytes)
        if value < 1024 { return String(format: "%.0f B", value) }
        if value < 1024 * 1024 { return String(format: "%.0f KB", value / 1024) }
        if value < 1024 * 1024 * 1024 { return String(format: "%.1f MB", value / (1024 * 1024)) }
        return String(format: "%.2f GB", value / (1024 * 1024 * 1024))
    }
}

private struct ThroughputChart: View {
    let downloads: [Double]
    let uploads: [Double]

    var body: some View {
        Canvas { context, size in
            let maxVal = max(1024, (downloads + uploads).max() ?? 1024)
            // Subtle horizontal guide lines
            for frac in [0.25, 0.5, 0.75] {
                let y = size.height * frac
                var grid = Path()
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(grid, with: .color(.white.opacity(0.06)), lineWidth: 0.75)
            }
            drawSeries(uploads, maxVal: maxVal, color: .cyan, fillOpacity: 0.14, in: &context, size: size)
            drawSeries(downloads, maxVal: maxVal, color: .mint, fillOpacity: 0.18, in: &context, size: size)
        }
    }

    private func drawSeries(_ values: [Double], maxVal: Double, color: Color, fillOpacity: Double, in context: inout GraphicsContext, size: CGSize) {
        guard values.count > 1 else { return }
        let stepX = size.width / CGFloat(values.count - 1)
        var line = Path()
        for (idx, val) in values.enumerated() {
            let x = CGFloat(idx) * stepX
            let y = size.height - CGFloat(min(1, max(0, val / maxVal))) * (size.height - 4) - 2
            if idx == 0 { line.move(to: CGPoint(x: x, y: y)) }
            else { line.addLine(to: CGPoint(x: x, y: y)) }
        }
        var area = line
        area.addLine(to: CGPoint(x: size.width, y: size.height))
        area.addLine(to: CGPoint(x: 0, y: size.height))
        area.closeSubpath()
        context.fill(area, with: .color(color.opacity(fillOpacity)))
        context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }
}

struct NetworkPersistenceNotice: View {
    @ObservedObject var speed: SpeedMeterViewModel
    var body: some View {
        if let error = speed.persistenceError {
            HStack {
                Label(error.message, systemImage: "externaldrive.badge.exclamationmark")
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if case .write = error { Button("Retry save", action: speed.retryPersistence) }
            }
            .padding(10).notchSurface(radius: 12)
        }
    }
}
