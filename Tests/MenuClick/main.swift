import AppKit
import SwiftUI
import Darwin

// Run on a logged-in Mac. Exercise the NSStatusItem that owns the menu.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.finishLaunching()
let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
item.button!.title = "Pulse Test"
var opens = 0
var closes = 0
let model = DashboardModel()
let dashboard = DashboardMenu(model: model, onOpen: { opens += 1 }, onClose: { closes += 1 })
item.menu = dashboard.menu

let wifi = MeasuredLink(name: "en0", kind: .wifi)
let direct = Reading(connection: .online(wifi, vpnActive: false))
let vpn = Reading(connection: .online(wifi, vpnActive: true))
let proxyModes: [SystemProxyMode] = [.https, .socks, .pac, .discovery]
let proxyAndVPN = Reading(connection: vpn.connection, proxyModes: proxyModes)
let proxyOnly = Reading(connection: direct.connection, proxyModes: proxyModes)
let directWidth = MenuBarDisplay(direct).image().size.width
let vpnWidth = MenuBarDisplay(vpn).image().size.width
let proxyWidth = MenuBarDisplay(proxyOnly).image().size.width
let combinedWidth = MenuBarDisplay(proxyAndVPN).image().size.width
precondition(proxyWidth > directWidth && combinedWidth > vpnWidth && combinedWidth > proxyWidth)
let unsupported = Reading(connection: direct.connection, temperatures: Temperatures(supported: false))
let unsupportedWidth = MenuBarDisplay(unsupported).image().size.width
precondition(MenuBarDisplay(direct).showsTemperatures)
precondition(!MenuBarDisplay(unsupported).showsTemperatures)
precondition(unsupportedWidth < directWidth)
print("PASS: VPN and proxy badges are independent, unsupported temperature fields are hidden")

@MainActor
func limitsHeight(_ supported: Bool) -> CGFloat {
    let fake = LoginItem(status: { .notRegistered }, change: { _ in fatalError() }, openSettings: {})
    let view = SettingsView(preferences: MenuPreferences(), limits: MetricLimits(),
                            temperaturesSupported: supported, item: fake, onApply: { _, _ in }, onClose: {})
    return NSHostingView(rootView: view).fittingSize.height
}
precondition(limitsHeight(false) < limitsHeight(true))
print("PASS: threshold window shrinks on Macs without temperature sensors")

var prefs = MenuPreferences()
prefs.compact = true
let compact = MenuBarDisplay(proxyAndVPN, preferences: prefs)
precondition(compact.image().size.width < combinedWidth && compact.vpnActive && compact.proxyEnabled)
for mask in 0..<32 {
    for (index, metric) in Metric.allCases.enumerated() {
        prefs[metric] = mask & (1 << index) != 0
    }
    for dark in [true, false] {
        let display = MenuBarDisplay(direct, warnings: Set(Metric.allCases), dark: dark, preferences: prefs)
        precondition(display.visible.count == mask.nonzeroBitCount)
        precondition(display.warnings == display.visible)
        precondition(display.image().size.width >= 20 && display.image().tiffRepresentation != nil)
    }
}
prefs.showVPN = false
prefs.showProxy = false
let noBadges = MenuBarDisplay(proxyAndVPN, preferences: prefs)
precondition(!noBadges.vpnActive && !noBadges.proxyEnabled)
print("PASS: compact layout, visibility combinations, fallback icon and disabled badges")

@MainActor
func after(_ interval: TimeInterval, _ action: @escaping @MainActor @Sendable () -> Void) {
    let timer = Timer(timeInterval: interval, repeats: false) { _ in
        MainActor.assumeIsolated { action() }
    }
    RunLoop.main.add(timer, forMode: .common)
}

@MainActor
func checkClick(round: Int) {
    let reading = round == 1 ? proxyAndVPN : direct
    model.update(reading)
    item.button!.title = ""
    item.button!.image = MenuBarDisplay(reading).image()
    after(0.8) {
        precondition(dashboard.isTracking && opens == round)
        guard let view = dashboard.menu.items.first?.view, let window = view.window else {
            fatalError("Dashboard has no menu window")
        }
        let frame = window.convertToScreen(view.convert(view.bounds, to: nil))
        precondition(window.isVisible && !frame.isEmpty)
        precondition(NSScreen.screens.contains { $0.frame.contains(frame) })
        dashboard.menu.cancelTracking()
        after(0.3) {
            precondition(!dashboard.isTracking && closes == round)
            if round == 1 {
                checkClick(round: 2)
            } else {
                NSStatusBar.system.removeStatusItem(item)
                print("PASS: two status-item clicks displayed the dashboard on screen and both menus closed")
                guard let index = dashboard.menu.items.firstIndex(where: { $0.keyEquivalent == "," }) else {
                    fatalError("Missing Settings command")
                }
                dashboard.menu.performActionForItem(at: index)
                after(0.35) {
                    guard let window = dashboard.settingsWindow else { fatalError("Settings did not open") }
                    precondition(window.isVisible && window.contentView != nil)
                    precondition(NSScreen.screens.contains { $0.frame.contains(window.frame) })
                    dashboard.menu.performActionForItem(at: index)
                    precondition(dashboard.settingsWindow === window)
                    window.performClose(nil)
                    precondition(dashboard.settingsWindow == nil)
                    print("PASS: Settings opens on screen, reuses its window and closes")
                    app.terminate(nil)
                }
            }
        }
    }
    item.button!.performClick(nil)
}

DispatchQueue.global().asyncAfter(deadline: .now() + 15) { _exit(2) }
after(0.6) { checkClick(round: 1) }
app.run()
