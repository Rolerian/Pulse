import AppKit
import SwiftUI

@MainActor
final class DashboardMenu: NSObject, NSMenuDelegate, NSWindowDelegate {
    let menu = NSMenu()
    private let model: DashboardModel
    private let dashboardItem = NSMenuItem()
    private let onOpen: () -> Void
    private let onClose: () -> Void
    private let onSettingsChanged: () -> Void
    private(set) var isTracking = false
    private(set) var settingsWindow: NSWindow?

    init(model: DashboardModel, onOpen: @escaping () -> Void, onClose: @escaping () -> Void,
         onSettingsChanged: @escaping () -> Void = {}) {
        self.model = model
        self.onOpen = onOpen
        self.onClose = onClose
        self.onSettingsChanged = onSettingsChanged
        super.init()
        let view = NSHostingView(rootView: DashboardView(model: model))
        view.frame.size = view.fittingSize
        dashboardItem.view = view
        menu.delegate = self
        menu.addItem(dashboardItem)
        menu.addItem(.separator())
        let settings = menu.addItem(withTitle: L10n.text("Settings…"),
                                    action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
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

    @objc private func showSettings() {
        if let settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            settingsWindow.makeKeyAndOrderFront(nil)
            return
        }
        let view = SettingsView(preferences: model.preferences, limits: model.limits,
                                temperaturesSupported: model.reading.temperatures.supported,
                                item: .main, onApply: { [weak self] preferences, limits in
            guard let self else { return }
            model.preferences = preferences
            model.limits = limits
            onSettingsChanged()
            settingsWindow?.close()
        }, onClose: { [weak self] in self?.settingsWindow?.close() })
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = L10n.text("Pulse Settings")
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
