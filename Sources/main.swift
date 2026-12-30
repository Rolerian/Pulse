import AppKit
import Network
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let monitor = NWPathMonitor()
    private let sampler = TelemetrySampler()
    private let model = DashboardModel()
    private lazy var dashboard = DashboardMenu(model: model, onOpen: { [weak self] in
        self?.refreshProcesses()
    }, onClose: { [weak self] in
        self?.panelGeneration += 1
        self?.model.activity = nil
    }, onSettingsChanged: { [weak self] in
        self?.renderStatus()
    })
    private var path: NWPath?
    private var pathRevision = 0
    private var readingInProgress = false
    private var statusItem: NSStatusItem?
    private var menuBarDisplay: MenuBarDisplay?
    private var timer: Timer?
    private let processQueue = DispatchQueue(label: "local.pulse.processes", qos: .utility)
    private var processSampling = false
    private var panelGeneration = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        item.menu = dashboard.menu
        item.button?.setAccessibilityLabel(L10n.text("Pulse"))
        item.button?.setAccessibilityHelp(L10n.text("Show network activity, CPU load, and temperatures"))
        renderStatus()

        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor [weak self] in
                guard let self, self.path != path else { return }
                self.path = path
                self.pathRevision += 1
                self.refreshReading()
            }
        }
        monitor.start(queue: .main)

        let clock = Timer(timeInterval: 1, target: self, selector: #selector(refresh), userInfo: nil, repeats: true)
        clock.tolerance = 0.1
        RunLoop.main.add(clock, forMode: .common)
        timer = clock
        refresh()
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.cancel()
        timer?.invalidate()
        dashboard.menu.cancelTracking()
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
        }
    }

    @objc private func refresh() {
        refreshReading()
        refreshProcesses()
    }

    private func refreshReading() {
        guard !readingInProgress else { return }
        readingInProgress = true
        Task { [weak self, sampler, path, pathRevision] in
            let reading = await sampler.read(path: path, revision: pathRevision)
            guard let self else { return }
            readingInProgress = false
            guard pathRevision == self.pathRevision else {
                refreshReading()
                return
            }
            model.update(reading)
            renderStatus()
        }
    }

    private func refreshProcesses() {
        guard dashboard.isTracking, !processSampling else { return }
        processSampling = true
        let generation = panelGeneration
        processQueue.async { [weak self] in
            let activity = ProcessActivity.sample()
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.processSampling = false
                if generation != self.panelGeneration {
                    self.refreshProcesses()
                } else if self.dashboard.isTracking, self.model.activity != activity {
                    self.model.activity = activity
                }
            }
        }
    }

    private func renderStatus() {
        let reading = model.reading
        let warnings = model.warnings
        let appearance = statusItem?.button?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
        let display = MenuBarDisplay(reading, warnings: warnings, dark: appearance == .darkAqua,
                                     preferences: model.preferences)
        if display != menuBarDisplay {
            menuBarDisplay = display
            statusItem?.button?.image = display.image()
        }

        var description = [reading.connection.title]
        if display.visible.contains(.download) { description.append(L10n.format("Incoming: %@", display.received)) }
        if display.visible.contains(.upload) { description.append(L10n.format("Outgoing: %@", display.sent)) }
        if display.visible.contains(.cpu) { description.append("CPU: \(display.cpu)") }
        if display.visible.contains(.cpuTemperature) {
            description.append(L10n.format("CPU temperature: %@", DisplayFormat.temperature(reading.temperatures.cpu)))
        }
        if display.visible.contains(.boardTemperature) {
            description.append(L10n.format("System board: %@", DisplayFormat.temperature(reading.temperatures.board)))
        }
        var tooltip: [String] = []
        if display.vpnActive { tooltip.append(L10n.text("VPN route detected")) }
        if display.proxyEnabled, let proxy = reading.proxyDescription { tooltip.append(proxy) }
        description += tooltip
        statusItem?.button?.toolTip = tooltip.isEmpty ? nil : tooltip.joined(separator: " · ")
        for metric in Metric.allCases where display.warnings.contains(metric) {
            description.append(L10n.format("Threshold reached for %@", metric.title))
        }
        statusItem?.button?.setAccessibilityValue(description.joined(separator: ", "))
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let window = dashboard.settingsWindow, window.isVisible {
            window.makeKeyAndOrderFront(nil)
        } else if let button = statusItem?.button, !dashboard.isTracking {
            button.performClick(nil)
        }
        return true
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.setActivationPolicy(.accessory)
app.delegate = delegate
withExtendedLifetime(delegate) {
    app.run()
}
