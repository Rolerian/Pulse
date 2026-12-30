import Foundation

struct MenuPreferences: Equatable, Codable, Sendable {
    private static let key = "menuBarPreferences"
    private var hidden = Set<String>()
    var compact = false
    var showVPN = true
    var showProxy = true

    subscript(metric: Metric) -> Bool {
        get { !hidden.contains(metric.rawValue) }
        set {
            if newValue { hidden.remove(metric.rawValue) }
            else { hidden.insert(metric.rawValue) }
        }
    }

    static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: key),
              let preferences = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return preferences
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

struct ThresholdDraft {
    private let original: MetricLimits
    let metrics: [Metric]
    var fields: [Metric: String]

    init(_ limits: MetricLimits, temperaturesSupported: Bool) {
        original = limits
        metrics = Metric.visible(temperaturesSupported: temperaturesSupported)
        fields = Dictionary(uniqueKeysWithValues: metrics.map { metric in
            let value = String(limits[metric])
            let text = value.hasSuffix(".0") ? String(value.dropLast(2)) : value
            return (metric, text.replacingOccurrences(of: ".", with: L10n.locale.decimalSeparator ?? "."))
        })
    }

    func value(_ metric: Metric) -> Double? {
        guard let text = fields[metric]?.trimmingCharacters(in: .whitespacesAndNewlines),
              let number = Double(text.replacingOccurrences(of: ",", with: ".")),
              metric.accepts(number) else { return nil }
        return number
    }

    var validated: MetricLimits? {
        var result = original
        for metric in metrics {
            guard let number = value(metric) else { return nil }
            result[metric] = number
        }
        return result
    }
}
