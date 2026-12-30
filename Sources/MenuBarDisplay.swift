import AppKit

struct MenuBarDisplay: Equatable {
    let symbol: String?
    let received: String
    let sent: String
    let cpu: String
    let cpuTemperature: String
    let boardTemperature: String
    let visible: Set<Metric>
    let compact: Bool
    var showsTemperatures: Bool { visible.contains(.cpuTemperature) || visible.contains(.boardTemperature) }
    let vpnActive: Bool
    let proxyEnabled: Bool
    let warnings: Set<Metric>
    let dark: Bool

    init(_ reading: Reading, warnings: Set<Metric> = [], dark: Bool = false,
         preferences: MenuPreferences = MenuPreferences()) {
        symbol = reading.connection.link?.kind == .wifi ? nil : reading.connection.symbol
        received = DisplayFormat.rate(reading.traffic?.received)
        sent = DisplayFormat.rate(reading.traffic?.sent)
        cpu = DisplayFormat.percent(reading.cpu)
        cpuTemperature = DisplayFormat.temperature(reading.temperatures.cpu, compact: true)
        boardTemperature = DisplayFormat.temperature(reading.temperatures.board, compact: true)
        compact = preferences.compact
        visible = Set(Metric.visible(temperaturesSupported: reading.temperatures.supported).filter { preferences[$0] })
        vpnActive = preferences.showVPN && reading.connection.vpnActive
        proxyEnabled = preferences.showProxy && !reading.proxyModes.isEmpty
        self.warnings = warnings.intersection(visible)
        self.dark = dark
    }

    @MainActor
    func image() -> NSImage {
        let ink: NSColor = !warnings.isEmpty && dark ? .white : .black
        let warningInk = dark ? NSColor(srgbRed: 1, green: 0.32, blue: 0.28, alpha: 1)
            : NSColor(srgbRed: 0.79, green: 0.08, blue: 0.07, alpha: 1)
        func color(_ metric: Metric) -> NSColor { warnings.contains(metric) ? warningInk : ink }

        let fallback = visible.isEmpty && !vpnActive && !proxyEnabled
        let iconName = fallback ? "waveform.path.ecg" : symbol
        var icon = iconName.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
        if !warnings.isEmpty { icon = icon?.withSymbolConfiguration(.init(paletteColors: [ink])) }

        let speeds = [Metric.download, .upload].filter(visible.contains)
        let sensors = [Metric.cpuTemperature, .boardTemperature].filter(visible.contains)
        let badges = [(vpnActive, "VPN"), (proxyEnabled, "PROXY")].compactMap { $0.0 ? $0.1 : nil }
        let gap: CGFloat = compact ? 5 : 10
        let speedWidth: CGFloat = compact ? 54 : 61
        let cpuWidth: CGFloat = compact ? 30 : 34
        let sensorWidth: CGFloat = compact ? 44 : 60
        var widths: [CGFloat] = []
        if !speeds.isEmpty { widths.append(speedWidth) }
        if visible.contains(.cpu) { widths.append(cpuWidth) }
        if !sensors.isEmpty { widths.append(sensorWidth) }
        if !badges.isEmpty {
            if compact { widths.append(proxyEnabled ? 32 : 22) }
            else { widths += badges.map { $0 == "VPN" ? 26 : 37 } }
        }
        let leading: CGFloat = icon == nil ? 0 : 22
        let width = leading + widths.reduce(0, +) + CGFloat(max(0, widths.count - 1)) * gap + 2
        let image = NSImage(size: NSSize(width: width, height: 22), flipped: true) { _ in
            if let icon {
                let rect = NSRect(x: (22 - icon.size.width) / 2, y: (22 - icon.size.height) / 2,
                                  width: icon.size.width, height: icon.size.height)
                icon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1,
                          respectFlipped: true, hints: nil)
            }
            var x = leading + 1
            let number = NSFont.monospacedDigitSystemFont(ofSize: compact ? 9 : 10, weight: .medium)
            let label = NSFont.systemFont(ofSize: 9, weight: .medium)
            func row(_ index: Int, _ count: Int) -> CGFloat { count == 1 ? 5 : CGFloat(index * 10) }
            func separator() {
                if x > leading + 1 {
                    ink.withAlphaComponent(0.27).setFill()
                    NSRect(x: x - ceil(gap / 2), y: 3, width: 1, height: 16).fill()
                }
            }
            for (index, metric) in speeds.enumerated() {
                let y = row(index, speeds.count)
                draw(metric == .download ? "↓" : "↑", font: number, x: x, y: y, width: 9,
                     alignment: .center, color: color(metric))
                draw(metric == .download ? received : sent, font: number, x: x + 9, y: y,
                     width: speedWidth - 9, alignment: .right, color: color(metric))
            }
            if !speeds.isEmpty { x += speedWidth + gap }
            if visible.contains(.cpu) {
                separator()
                draw("CPU", font: .systemFont(ofSize: 8, weight: .semibold),
                     x: x, y: 0, width: cpuWidth, alignment: .center, color: ink)
                draw(cpu, font: .monospacedDigitSystemFont(ofSize: compact ? 10 : 11, weight: .semibold),
                     x: x, y: 9, width: cpuWidth, alignment: .center, color: color(.cpu))
                x += cpuWidth + gap
            }
            if !sensors.isEmpty { separator() }
            for (index, metric) in sensors.enumerated() {
                let y = row(index, sensors.count)
                let isCPU = metric == .cpuTemperature
                let title = isCPU ? L10n.text("CPU sensor") : (compact ? L10n.text("Bd") : L10n.text("Board"))
                draw(title, font: label, x: x, y: y, width: sensorWidth - 23, alignment: .left, color: ink)
                draw(isCPU ? cpuTemperature : boardTemperature, font: number, x: x + sensorWidth - 25,
                     y: y, width: 25, alignment: .right, color: color(metric))
            }
            if !sensors.isEmpty { x += sensorWidth + gap }
            if compact && !badges.isEmpty { separator() }
            for (index, badge) in badges.enumerated() {
                let badgeWidth: CGFloat = compact ? (proxyEnabled ? 32 : 22) : (badge == "VPN" ? 26 : 37)
                if !compact {
                    ink.withAlphaComponent(0.27).setStroke()
                    NSBezierPath(roundedRect: NSRect(x: x, y: 5, width: badgeWidth, height: 12),
                                 xRadius: 4, yRadius: 4).stroke()
                }
                draw(badge, font: .systemFont(ofSize: 8, weight: .semibold), x: x,
                     y: compact ? row(index, badges.count) + 1 : 5.5,
                     width: badgeWidth, alignment: .center, color: ink)
                if !compact { x += badgeWidth + gap }
            }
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
