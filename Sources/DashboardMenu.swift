import AppKit
import SwiftUI

@MainActor
final class DashboardMenu: NSObject, NSMenuDelegate, NSWindowDelegate {
    let menu = NSMenu()
    private let model: DashboardModel
    private let dashboardItem = NSMenuItem()
    private let onOpen: () -> Void
    private let onClose: () -> Void
    private let onLimitsChanged: () -> Void
    private(set) var isTracking = false
    private(set) var settingsWindow: NSWindow?

    init(model: DashboardModel, onOpen: @escaping () -> Void, onClose: @escaping () -> Void,
         onLimitsChanged: @escaping () -> Void = {}) {
        self.model = model
        self.onOpen = onOpen
        self.onClose = onClose
        self.onLimitsChanged = onLimitsChanged
        super.init()
        let view = NSHostingView(rootView: DashboardView(model: model))
        view.frame.size = view.fittingSize
        dashboardItem.view = view
        menu.delegate = self
        menu.addItem(dashboardItem)
        menu.addItem(.separator())
        let thresholds = menu.addItem(withTitle: L10n.text("Thresholds…"),
                                      action: #selector(showThresholds), keyEquivalent: ",")
        thresholds.target = self
        menu.addItem(withTitle: L10n.text("Quit Pulse"), action: #selector(NSApplication.terminate(_:)),
                     keyEquivalent: "q").target = NSApp
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard !isTracking, let view = dashboardItem.view else { return }
        view.frame.size = view.fittingSize
    }

    func menuWillOpen(_ menu: NSMenu) {
        isTracking = true
        onOpen()
    }

    func menuDidClose(_ menu: NSMenu) {
        isTracking = false
        onClose()
    }

    @objc private func showThresholds() {
        if let settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            settingsWindow.makeKeyAndOrderFront(nil)
            return
        }
        let view = LimitsView(limits: model.limits,
                              temperaturesSupported: model.reading.temperatures.supported, onApply: { [weak self] limits in
            guard let self else { return }
            model.limits = limits
            onLimitsChanged()
            settingsWindow?.close()
        }, onClose: { [weak self] in self?.settingsWindow?.close() })
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = L10n.text("Highlight thresholds")
        window.contentView = host
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.center()
        settingsWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        settingsWindow = nil
    }
}
