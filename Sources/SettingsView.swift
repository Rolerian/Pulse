import SwiftUI
import ServiceManagement

struct SettingsView: View {
    private let item: LoginItem
    private let onApply: (MenuPreferences, MetricLimits) -> Void
    private let onClose: () -> Void
    @State private var preferences: MenuPreferences
    @State private var draft: ThresholdDraft
    @State private var login: LoginDraft
    @State private var failure: String?
    @Environment(\.colorScheme) private var scheme

    init(preferences: MenuPreferences, limits: MetricLimits, temperaturesSupported: Bool,
         item: LoginItem, onApply: @escaping (MenuPreferences, MetricLimits) -> Void,
         onClose: @escaping () -> Void) {
        self.item = item
        self.onApply = onApply
        self.onClose = onClose
        _preferences = State(initialValue: preferences)
        _draft = State(initialValue: ThresholdDraft(limits, temperaturesSupported: temperaturesSupported))
        _login = State(initialValue: LoginDraft(item.status()))
    }

    private var preview: MenuBarDisplay {
        let wifi = MeasuredLink(name: "en0", kind: .wifi)
        let example = Reading(connection: .online(wifi, vpnActive: true), proxyModes: [.https],
                              traffic: TrafficRate(received: 6_800_000, sent: 245_000), cpu: 0.23,
                              temperatures: Temperatures(cpu: 52, board: 38,
                                                         supported: draft.metrics.contains(.cpuTemperature)))
        return MenuBarDisplay(example, dark: scheme == .dark, preferences: preferences)
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label(L10n.text("Menu bar"), systemImage: "menubar.rectangle")
                        .font(.headline)
                    Spacer()
                    Toggle(L10n.text("Compact mode"), isOn: $preferences.compact)
                        .toggleStyle(.switch).controlSize(.small)
                }
                HStack {
                    Text(L10n.text("Example")).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Image(nsImage: preview.image()).foregroundStyle(.primary)
                }
                .padding(.horizontal, 14).frame(height: 44)
                .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 9))
                VStack(spacing: 0) {
                    HStack {
                        Text(L10n.text("Metric"))
                        Spacer()
                        Text(L10n.text("Show")).frame(width: 84)
                        Text(L10n.text("Highlight at")).frame(width: 116)
                    }
                    .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    .frame(height: 32)
                    ForEach(draft.metrics, id: \.self) { metric in
                        Divider()
                        metricRow(metric)
                    }
                }
                .padding(.horizontal, 14).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    if draft.validated == nil {
                        Text(L10n.text("Use 0–100% for CPU, 0–125 °C for temperatures and nonnegative speeds."))
                            .foregroundStyle(.red)
                    } else {
                        Text(L10n.text("Set a threshold to 0 to turn off highlighting."))
                        Text(L10n.text("CPU highlights after 5 seconds at or above its threshold."))
                    }
                }
                .font(.caption).foregroundStyle(.secondary).frame(height: 32, alignment: .top)
                VStack(spacing: 0) {
                    HStack {
                        Text(L10n.text("Connection badges"))
                        Spacer()
                        Toggle("VPN", isOn: $preferences.showVPN)
                        Toggle("PROXY", isOn: $preferences.showProxy).padding(.leading, 8)
                    }
                    .frame(height: 40)
                    Divider()
                    HStack {
                        Text(L10n.text("Launch at login"))
                        Spacer()
                        if login.status == .requiresApproval || login.status == .notFound {
                            Button(L10n.text("Login Items…"), action: item.openSettings)
                                .controlSize(.small)
                        }
                        Toggle(L10n.text("Launch at login"), isOn: $login.enabled)
                            .labelsHidden().toggleStyle(.switch).controlSize(.small)
                            .disabled(login.status == .requiresApproval || login.status == .notFound)
                    }
                    .frame(height: 42)
                }
                .padding(.horizontal, 14).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                Group {
                    if login.status == .requiresApproval {
                        Text(L10n.text("Allow Pulse in System Settings to finish enabling launch at login."))
                    } else if login.status == .notFound {
                        Text(L10n.text("Move Pulse to Applications and reopen it to set up login."))
                    } else {
                        Text(L10n.text("Hidden metrics are still available in the dashboard."))
                    }
                }
                .font(.caption).foregroundStyle(.secondary).frame(height: 28, alignment: .top)
            }
            .padding(.horizontal, 20).padding(.top, 18)
            Divider()
            HStack {
                Button(L10n.text("Reset display and thresholds")) {
                    preferences = MenuPreferences()
                    draft = ThresholdDraft(MetricLimits(), temperaturesSupported: draft.metrics.contains(.cpuTemperature))
                }
                Spacer()
                Button(L10n.text("Cancel"), action: onClose).keyboardShortcut(.cancelAction)
                Button(L10n.text("Apply"), action: apply)
                    .keyboardShortcut(.defaultAction).disabled(draft.validated == nil)
            }.padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(width: 520)
        .background(Color(nsColor: .windowBackgroundColor))
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            login.refresh(item.status())
        }
        .alert(L10n.text("Could not change launch at login"),
               isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button(L10n.text("Login Items…"), action: item.openSettings)
            Button("OK", role: .cancel) {}
        } message: { Text(failure ?? "") }
    }

    private func metricRow(_ metric: Metric) -> some View {
        HStack {
            Image(systemName: metric.icon).foregroundStyle(Color.accentColor).frame(width: 18)
            Text(metric.title)
            Spacer()
            Toggle(metric.title, isOn: $preferences[metric])
                .labelsHidden().toggleStyle(.switch).controlSize(.small).frame(width: 84)
            HStack(spacing: 6) {
                TextField(metric.title, text: Binding(
                    get: { draft.fields[metric] ?? "" },
                    set: { draft.fields[metric] = $0 }
                ))
                    .labelsHidden().multilineTextAlignment(.trailing).monospacedDigit()
                    .foregroundStyle(draft.value(metric) == nil ? Color.red : Color.primary)
                    .frame(width: 70)
                Text(metric.unit).foregroundStyle(.secondary).frame(width: 40, alignment: .leading)
            }
        }.frame(height: 36)
    }

    private func apply() {
        guard let limits = draft.validated else { return }
        let requested = login.enabled
        do {
            try login.apply(to: item)
        } catch {
            failure = error.localizedDescription
            return
        }
        let needsApproval = requested && login.status == .requiresApproval
        onApply(preferences, limits)
        if needsApproval { item.openSettings() }
    }
}

private extension Metric {
    var icon: String {
        switch self {
        case .cpu: "cpu"
        case .cpuTemperature: "thermometer.medium"
        case .boardTemperature: "memorychip"
        case .download: "arrow.down"
        case .upload: "arrow.up"
        }
    }
}
