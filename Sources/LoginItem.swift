import ServiceManagement

// Read the system state each time. A preference cannot tell us whether macOS
// has granted approval or the user removed Pulse in System Settings.
@MainActor
struct LoginItem {
    let status: () -> SMAppService.Status
    let change: (Bool) throws -> Void
    let openSettings: () -> Void

    static let main = LoginItem(
        status: { SMAppService.mainApp.status },
        change: { enabled in
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        },
        openSettings: { SMAppService.openSystemSettingsLoginItems() }
    )
}

struct LoginDraft {
    private(set) var status: SMAppService.Status
    var enabled: Bool

    init(_ status: SMAppService.Status) {
        self.status = status
        enabled = status == .enabled
    }

    mutating func refresh(_ current: SMAppService.Status) {
        if current != status { self = Self(current) }
    }

    @MainActor
    mutating func apply(to item: LoginItem) throws {
        let current = item.status()
        guard current == status else {
            refresh(current)
            return
        }
        guard enabled != (current == .enabled) else { return }
        defer { self = Self(item.status()) }
        try item.change(enabled)
    }
}
