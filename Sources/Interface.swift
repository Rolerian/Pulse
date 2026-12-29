import AppKit
import SwiftUI

@MainActor
final class DashboardModel: ObservableObject {
    @Published private(set) var reading = Reading()
    @Published private(set) var warnings: Set<Metric> = []
    @Published var activity: ProcessActivity?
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

struct LimitsView: View {
    @State private var draft: [Metric: String]
    let onApply: (MetricLimits) -> Void
    let onClose: () -> Void

    private let original: MetricLimits
    private let metrics: [Metric]

    init(limits: MetricLimits, temperaturesSupported: Bool,
         onApply: @escaping (MetricLimits) -> Void, onClose: @escaping () -> Void) {
        original = limits
        metrics = Metric.visible(temperaturesSupported: temperaturesSupported)
        let values = metrics.map { ($0, limits[$0].formatted(.number.grouping(.never).locale(L10n.locale))) }
        _draft = State(initialValue: Dictionary(uniqueKeysWithValues: values))
        self.onApply = onApply
        self.onClose = onClose
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.text("Set a threshold to 0 to turn off highlighting."))
                Text(L10n.text("CPU highlights after 5 seconds at or above its threshold."))
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            ForEach(metrics, id: \.self) { metric in
                HStack {
                    Text(metric.title)
                    Spacer()
                    TextField(metric.title, text: Binding(
                        get: { draft[metric] ?? "" },
                        set: { draft[metric] = $0 }
                    ))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 74)
                    Text(metric.unit)
                        .foregroundStyle(.secondary)
                        .frame(width: 32, alignment: .leading)
                }
                .font(.system(size: 12))
            }
            Divider()
            HStack {
                Button(L10n.text("Cancel")) { onClose() }
                Spacer()
                Button(L10n.text("Apply")) {
                    if let limits = validatedLimits {
                        onApply(limits)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(validatedLimits == nil)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 352)
    }

    private var validatedLimits: MetricLimits? {
        var limits = original
        for metric in metrics {
            let number = draft[metric]?.trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: ",", with: ".")
            guard let number, let value = Double(number), metric.accepts(value) else { return nil }
            limits[metric] = value
        }
        return limits
    }
}

struct MenuBarDisplay: Equatable {
    let symbol: String?
    let received: String
    let sent: String
    let cpu: String
    let cpuTemperature: String
    let boardTemperature: String
    let showsTemperatures: Bool
    let vpnActive: Bool
    let proxyEnabled: Bool
    let warnings: Set<Metric>
    let dark: Bool

    init(_ reading: Reading, warnings: Set<Metric> = [], dark: Bool = false) {
        symbol = reading.connection.link?.kind == .wifi ? nil : reading.connection.symbol
        received = DisplayFormat.rate(reading.traffic?.received)
        sent = DisplayFormat.rate(reading.traffic?.sent)
        cpu = DisplayFormat.percent(reading.cpu)
        cpuTemperature = DisplayFormat.temperature(reading.temperatures.cpu, compact: true)
        boardTemperature = DisplayFormat.temperature(reading.temperatures.board, compact: true)
        showsTemperatures = reading.temperatures.supported
        vpnActive = reading.connection.vpnActive
        proxyEnabled = !reading.proxyModes.isEmpty
        self.warnings = warnings
        self.dark = dark
    }

    @MainActor
    func image() -> NSImage {
        let ink: NSColor = !warnings.isEmpty && dark ? .white : .black
        let warningInk = dark ? NSColor(srgbRed: 1, green: 0.32, blue: 0.28, alpha: 1)
            : NSColor(srgbRed: 0.79, green: 0.08, blue: 0.07, alpha: 1)
        func color(_ metric: Metric) -> NSColor { warnings.contains(metric) ? warningInk : ink }

        var icon = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
        if !warnings.isEmpty {
            icon = icon?.withSymbolConfiguration(.init(paletteColors: [ink]))
        }
        let shift: CGFloat = icon == nil ? 22 : 0

        // AppKit tints the whole template for the current menu bar appearance.
        var badges: [(label: String, width: CGFloat)] = []
        if vpnActive { badges.append(("VPN", 26)) }
        if proxyEnabled { badges.append(("PROXY", 37)) }
        let badgeGap: CGFloat = 7
        let baseWidth: CGFloat = showsTemperatures ? 196 : 132
        let width = badges.reduce(baseWidth) { $0 + badgeGap + $1.width } + (badges.isEmpty ? 0 : 1)
        let image = NSImage(size: NSSize(width: width - shift, height: 22), flipped: true) { _ in
            if let icon {
                let rect = NSRect(x: (20 - icon.size.width) / 2, y: (22 - icon.size.height) / 2,
                                  width: icon.size.width, height: icon.size.height)
                icon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1,
                          respectFlipped: true, hints: nil)
            }

            let number = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
            let arrow = NSFont.systemFont(ofSize: 10, weight: .semibold)
            NSGraphicsContext.saveGraphicsState()
            let layout = AffineTransform(translationByX: -shift, byY: 0)
            (layout as NSAffineTransform).concat()
            draw("↓", font: arrow, x: 25, y: 0, width: 8, alignment: .center, color: color(.download))
            draw("↑", font: arrow, x: 25, y: 10, width: 8, alignment: .center, color: color(.upload))
            draw(received, font: number, x: 35, y: 0, width: 48, alignment: .right, color: color(.download))
            draw(sent, font: number, x: 35, y: 10, width: 48, alignment: .right, color: color(.upload))
            ink.withAlphaComponent(0.27).setFill()
            NSRect(x: 90, y: 3, width: 1, height: 16).fill()
            draw("CPU", font: .systemFont(ofSize: 8, weight: .semibold),
                 x: 94, y: 0, width: 34, alignment: .center, color: ink)
            draw(cpu, font: .monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
                 x: 94, y: 9, width: 34, alignment: .center, color: color(.cpu))
            if showsTemperatures {
                NSRect(x: 130, y: 3, width: 1, height: 16).fill()
                let label = NSFont.systemFont(ofSize: 9, weight: .medium)
                draw(L10n.text("CPU sensor"), font: label, x: 137, y: 0, width: 32, alignment: .left, color: ink)
                draw(L10n.text("Board"), font: label, x: 137, y: 10, width: 32, alignment: .left, color: ink)
                draw(cpuTemperature, font: number, x: 171, y: 0, width: 25, alignment: .right,
                     color: color(.cpuTemperature))
                draw(boardTemperature, font: number, x: 171, y: 10, width: 25, alignment: .right,
                     color: color(.boardTemperature))
            }
            var badgeX = baseWidth
            for badge in badges {
                badgeX += badgeGap
                ink.withAlphaComponent(0.27).setStroke()
                NSBezierPath(roundedRect: NSRect(x: badgeX, y: 5, width: badge.width, height: 12),
                             xRadius: 4, yRadius: 4).stroke()
                draw(badge.label, font: .systemFont(ofSize: 8, weight: .semibold),
                     x: badgeX, y: 5.5, width: badge.width, alignment: .center, color: ink)
                badgeX += badge.width
            }
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        image.isTemplate = warnings.isEmpty
        return image
    }

    private func draw(_ text: String, font: NSFont, x: CGFloat, y: CGFloat, width: CGFloat,
                      alignment: NSTextAlignment, color: NSColor) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        (text as NSString).draw(in: NSRect(x: x, y: y, width: width, height: 14), withAttributes: [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ])
    }
}
