import Foundation

enum Metric: String, CaseIterable, Hashable {
    case cpu, cpuTemperature, boardTemperature, download, upload

    static func visible(temperaturesSupported: Bool) -> [Metric] {
        allCases.filter { temperaturesSupported || ($0 != .cpuTemperature && $0 != .boardTemperature) }
    }

    var title: String {
        switch self {
        case .cpu: L10n.text("CPU load")
        case .cpuTemperature: L10n.text("CPU temperature")
        case .boardTemperature: L10n.text("System board")
        case .download: L10n.text("Download")
        case .upload: L10n.text("Upload")
        }
    }

    var unit: String {
        switch self {
        case .cpu: "%"
        case .cpuTemperature, .boardTemperature: "°C"
        case .download, .upload: L10n.text("MB/s")
        }
    }

    var defaultLimit: Double {
        switch self {
        case .cpu, .cpuTemperature: 90
        case .boardTemperature: 70
        case .download, .upload: 0
        }
    }

    func accepts(_ limit: Double) -> Bool {
        switch self {
        case .cpu: (0...100).contains(limit)
        case .cpuTemperature, .boardTemperature: (0...125).contains(limit)
        case .download, .upload: limit.isFinite && limit >= 0
        }
    }

    private func value(in reading: Reading) -> Double? {
        switch self {
        case .cpu: reading.cpu.map { $0 * 100 }
        case .cpuTemperature: reading.temperatures.cpu
        case .boardTemperature: reading.temperatures.board
        case .download: reading.traffic.map { $0.received / 1_000_000 }
        case .upload: reading.traffic.map { $0.sent / 1_000_000 }
        }
    }

    func reaches(_ limit: Double, in reading: Reading) -> Bool {
        limit > 0 && (value(in: reading).map { $0 >= limit } ?? false)
    }
}

struct MetricLimits: Equatable {
    private static let preferencesKey = "metricLimits"
    private var values: [String: Double] = [:]

    subscript(metric: Metric) -> Double {
        get { values[metric.rawValue] ?? metric.defaultLimit }
        set { values[metric.rawValue] = newValue }
    }

    static func load(from defaults: UserDefaults = .standard) -> Self {
        let saved = defaults.dictionary(forKey: preferencesKey) ?? [:]
        var limits = Self()
        for metric in Metric.allCases {
            if let value = saved[metric.rawValue] as? Double, metric.accepts(value) {
                limits[metric] = value
            }
        }
        return limits
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(values, forKey: Self.preferencesKey)
    }

    func warnings(for reading: Reading) -> Set<Metric> {
        Set(Metric.allCases.filter { $0.reaches(self[$0], in: reading) })
    }
}

struct MetricWarnings {
    static let cpuDelay = Duration.seconds(5)
    private static let maximumSampleGap = Duration.milliseconds(2500)
    private var cpuSince: ContinuousClock.Instant?
    private var lastCPUSample: ContinuousClock.Instant?

    mutating func update(for reading: Reading, limits: MetricLimits, at time: ContinuousClock.Instant) -> Set<Metric> {
        var warnings = limits.warnings(for: reading)
        guard warnings.remove(.cpu) != nil else {
            resetCPU()
            return warnings
        }
        if let lastCPUSample, time - lastCPUSample > Self.maximumSampleGap {
            resetCPU()
        }
        lastCPUSample = time
        let start = cpuSince ?? time
        cpuSince = start
        if time - start >= Self.cpuDelay {
            warnings.insert(.cpu)
        }
        return warnings
    }

    mutating func resetCPU() {
        cpuSince = nil
        lastCPUSample = nil
    }
}
