import AppKit
import SwiftUI

@MainActor
final class DashboardModel: ObservableObject {
    @Published private(set) var reading = Reading()
    @Published private(set) var warnings: Set<Metric> = []
    @Published var activity: ProcessActivity?
    var preferences = MenuPreferences.load() { didSet { preferences.save() } }
    @Published var limits = MetricLimits.load() {
        didSet {
            limits.save()
            var updated = limits.warnings(for: reading)
            updated.remove(.cpu)
            if oldValue[.cpu] != limits[.cpu] {
                warningState.resetCPU()
            } else if warnings.contains(.cpu) {
                updated.insert(.cpu)
            }
            setWarnings(updated)
        }
    }
    private var warningState = MetricWarnings()

    func update(_ reading: Reading, at time: ContinuousClock.Instant = .now) {
        if self.reading != reading {
            self.reading = reading
        }
        setWarnings(warningState.update(for: reading, limits: limits, at: time))
    }

    private func setWarnings(_ updated: Set<Metric>) {
        if warnings != updated {
            warnings = updated
        }
    }
}

struct DashboardView: View {
    @ObservedObject var model: DashboardModel

    private var reading: Reading { model.reading }
    private let accent = Color(red: 0.14, green: 0.57, blue: 0.55)
    private let upload = Color(red: 0.33, green: 0.43, blue: 0.78)

    var body: some View {
        overview(warnings: model.warnings)
            .padding(14)
            .frame(width: 352)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
    }

    private func overview(warnings: Set<Metric>) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 11) {
                Image(systemName: reading.connection.symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(reading.connection.connected ? accent : Color.secondary)
                    .frame(width: 36, height: 36)
                    .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(reading.connection.title)
                        .font(.system(size: 16, weight: .semibold))
                    if let detail = reading.connection.detail {
                        Text(detail)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 3) {
                    HStack(spacing: 5) {
                        if reading.connection.vpnActive {
                            connectionBadge("VPN", icon: "lock.shield")
                                .accessibilityLabel(L10n.text("VPN route detected"))
                                .help(L10n.text("A tunnel route is present. Pulse does not check whether all traffic uses it."))
                        }
                        if let description = reading.proxyDescription {
                            connectionBadge(L10n.text("System proxy"), icon: "arrow.triangle.branch")
                                .accessibilityLabel(description)
                                .help(L10n.text("System proxy flags are enabled. Pulse does not check whether the proxy is reachable."))
                        }
                    }
                    if !reading.proxyModes.isEmpty {
                        Text(reading.proxyTypes)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }
            }
            .accessibilityElement(children: .combine)

            HStack(spacing: 8) {
                speed(L10n.text("Incoming"), "arrow.down", reading.traffic?.received, color: accent,
                      warning: warnings.contains(.download))
                speed(L10n.text("Outgoing"), "arrow.up", reading.traffic?.sent, color: upload,
                      warning: warnings.contains(.upload))
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: "cpu")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(L10n.text("CPU load"))
                    Spacer()
                    Text(DisplayFormat.percent(reading.cpu))
                        .monospacedDigit()
                        .foregroundStyle(warnings.contains(.cpu) ? Color.red : .primary)
                }
                .font(.system(size: 12, weight: .semibold))
                .accessibilityElement(children: .combine)

                ProgressView(value: reading.cpu ?? 0)
                    .progressViewStyle(.linear)
                    .tint(warnings.contains(.cpu) ? .red : accent)
                    .accessibilityHidden(true)
            }

            if reading.temperatures.supported {
                VStack(spacing: 8) {
                    temperature(L10n.text("CPU temperature"), value: reading.temperatures.cpu,
                                warning: warnings.contains(.cpuTemperature))
                    temperature(L10n.text("System board"), value: reading.temperatures.board,
                                detail: reading.temperatures.boardDetail, warning: warnings.contains(.boardTemperature))
                }
            } else {
                Text(L10n.text("Temperature sensors are not supported on this Mac"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Divider()
            processSummary
        }
    }

    private func connectionBadge(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(accent)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(accent.opacity(0.10), in: Capsule())
    }

    private var processSummary: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.text("Top processes"))
                .font(.system(size: 13, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            processRanks(L10n.text("Download"), icon: "arrow.down", color: accent, model.activity?.downloads) {
                DisplayFormat.rate($0)
            }
            processRanks(L10n.text("Upload"), icon: "arrow.up", color: upload, model.activity?.uploads) {
                DisplayFormat.rate($0)
            }
            processRanks("CPU", icon: "cpu", color: .secondary, model.activity?.cpu) {
                $0.formatted(.percent.precision(.fractionLength(0...1)).locale(L10n.locale))
            }
            .help(L10n.text("100% is one fully used logical CPU core"))
        }
    }

    private func processRanks(_ title: String, icon: String, color: Color, _ ranks: [RankedProcess]?,
                              format: @escaping (Double) -> String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 3) {
                if let ranks, !ranks.isEmpty {
                    ForEach(ranks) { process in
                        HStack {
                            Text(process.name)
                                .lineLimit(1)
                                .help("\(process.name) · PID \(process.id)")
                            if process.isVPNTunnel {
                                Text(L10n.text("VPN tunnel"))
                                    .font(.system(size: 10, weight: .medium))
                                    .lineLimit(1)
                                    .fixedSize()
                                    .foregroundStyle(.secondary)
                                    .help(L10n.text("Tunnel traffic can also appear under the apps using it."))
                            }
                            Spacer(minLength: 8)
                            Text(format(process.value))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                } else {
                    Text(ranks != nil ? L10n.text("No activity") : model.activity == nil ? L10n.text("Measuring…") : L10n.text("No data"))
                        .foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 11))
            .frame(minHeight: 45, alignment: .topLeading)
        }
    }

    private func temperature(_ title: String, value: Double?, detail: String? = nil, warning: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(DisplayFormat.temperature(value))
                .monospacedDigit()
                .foregroundStyle(warning ? Color.red : .primary)
        }
        .font(.system(size: 12, weight: .medium))
        .accessibilityElement(children: .combine)
    }

    private func speed(_ title: String, _ icon: String, _ bytes: Double?, color: Color, warning: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
            Text(DisplayFormat.rate(bytes))
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(warning ? Color.red : .primary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background((warning ? Color.red : color).opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .combine)
    }
}
