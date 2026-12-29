import Darwin
import Foundation
import Network

enum LinkKind: Equatable, Sendable {
    case wifi, ethernet, cellular, tunnel, other

    init(interface: NWInterface) {
        switch interface.type {
        case .wifi: self = .wifi
        case .wiredEthernet: self = .ethernet
        case .cellular: self = .cellular
        default: self = Self.isTunnel(interface.name) ? .tunnel : .other
        }
    }

    static func isTunnel(_ name: String) -> Bool {
        ["utun", "ppp", "ipsec", "tun", "tap"].contains { prefix in
            name.hasPrefix(prefix) && name.dropFirst(prefix.count).first?.isNumber == true
        }
    }

    var symbol: String {
        switch self {
        case .wifi: "wifi"
        case .ethernet: "cable.connector"
        case .cellular: "antenna.radiowaves.left.and.right"
        case .tunnel: "lock.shield"
        case .other: "network"
        }
    }

    var title: String {
        switch self {
        case .wifi: "Wi-Fi"
        case .ethernet: "Ethernet"
        case .cellular: L10n.text("Cellular")
        case .tunnel: L10n.text("Tunnel")
        case .other: L10n.text("Network")
        }
    }
}

struct MeasuredLink: Equatable, Sendable {
    let name: String
    let kind: LinkKind
}

enum Connection: Equatable, Sendable {
    case checking
    case offline
    case online(MeasuredLink?, vpnActive: Bool)

    init(path: NWPath, routes: NetworkRoutes? = NetworkRoutes.read()) {
        guard path.status == .satisfied else {
            self = .offline
            return
        }

        let interfaces = path.availableInterfaces.filter { $0.type != .loopback }
        let physical = interfaces.first {
            [.wifi, .wiredEthernet, .cellular].contains($0.type) && path.usesInterfaceType($0.type)
        }
        let preferred = routes?.uplinks.first { name in interfaces.contains { $0.name == name } }
        let fallback = physical ?? interfaces.first { path.usesInterfaceType($0.type) && !LinkKind.isTunnel($0.name) }
        let tunnel = interfaces.first { path.usesInterfaceType($0.type) && LinkKind.isTunnel($0.name) }
        // Measure one uplink. The same packet can cross both it and the VPN interface.
        let name = preferred ?? fallback?.name ?? routes?.uplinks.first ?? tunnel?.name
        let link = name.map { name in
            let interface = interfaces.first { $0.name == name }
            return MeasuredLink(name: name, kind: interface.map(LinkKind.init) ?? .other)
        }
        self = .online(link, vpnActive: routes?.vpnActive ?? (fallback == nil && tunnel != nil))
    }

    var link: MeasuredLink? {
        guard case .online(let link, _) = self else { return nil }
        return link
    }

    var vpnActive: Bool {
        guard case .online(_, let active) = self else { return false }
        return active
    }

    var connected: Bool {
        if case .online = self { return true }
        return false
    }

    var symbol: String {
        switch self {
        case .checking: "ellipsis"
        case .offline: "network.slash"
        case .online(let link, _): link?.kind.symbol ?? "network"
        }
    }

    var title: String {
        switch self {
        case .checking: L10n.text("Checking network")
        case .offline: L10n.text("Offline")
        case .online(let link, _): link?.kind.title ?? L10n.text("Network connected")
        }
    }

    var detail: String? {
        guard let link else { return nil }
        return L10n.format("Interface %@", link.name)
    }
}

struct TrafficRate: Equatable, Sendable {
    let received: Double
    let sent: Double
}

struct Reading: Equatable, Sendable {
    var connection: Connection = .checking
    var proxyModes: [SystemProxyMode] = []
    var traffic: TrafficRate?
    var cpu: Double?
    var temperatures = Temperatures()

    var proxyTypes: String {
        proxyModes.map(\.rawValue).joined(separator: ", ")
    }

    var proxyDescription: String? {
        guard !proxyModes.isEmpty else { return nil }
        return L10n.format("System proxy flags enabled: %@", proxyTypes)
    }
}

struct ByteCounters {
    let received: UInt64
    let sent: UInt64

    static func read(interface: String) -> Self? {
        let index = interface.withCString { if_nametoindex($0) }
        guard index != 0, index <= UInt32(UInt16.max) else { return nil }

        guard let bytes = RoutingTable.records(operation: NET_RT_IFLIST2, argument: Int32(index)) else { return nil }

        return bytes.withUnsafeBytes { records in
            var offset = 0
            while offset + 4 <= records.count {
                let length = Int(records.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                guard length >= 4, length <= records.count - offset else { return nil }

                if records[offset + 3] == UInt8(RTM_IFINFO2),
                   length >= MemoryLayout<if_msghdr2>.size {
                    let header = records.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    if UInt32(header.ifm_index) == index, header.ifm_flags & IFF_UP != 0 {
                        return Self(received: header.ifm_data.ifi_ibytes, sent: header.ifm_data.ifi_obytes)
                    }
                }
                offset += length
            }
            return nil
        }
    }

    func rate(since previous: Self, elapsed: Double) -> TrafficRate? {
        guard elapsed > 0, received >= previous.received, sent >= previous.sent else { return nil }
        return TrafficRate(
            received: Double(received - previous.received) / elapsed,
            sent: Double(sent - previous.sent) / elapsed
        )
    }
}

struct CPUTicks {
    let user: UInt32
    let system: UInt32
    let idle: UInt32
    let nice: UInt32

    static func read(from host: mach_port_t) -> Self? {
        var info = host_cpu_load_info_data_t()
        let capacity = MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)

        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS, count == capacity else { return nil }
        let ticks = info.cpu_ticks
        return Self(user: ticks.0, system: ticks.1, idle: ticks.2, nice: ticks.3)
    }

    func load(since previous: Self) -> Double? {
        let active = UInt64(user &- previous.user)
            + UInt64(system &- previous.system)
            + UInt64(nice &- previous.nice)
        let total = active + UInt64(idle &- previous.idle)
        guard total > 0 else { return nil }
        return Double(active) / Double(total)
    }
}

final class Sampler {
    private let host = mach_host_self()
    private var state = SamplerState()
    private var temperatureSensors: TemperatureSensors?
    private var lastTemperatureTime: ContinuousClock.Instant?
    private var temperatures = Temperatures()
    private var temperatureSupportKnown = false
    private var temperatureSupported = false

    deinit {
        mach_port_deallocate(mach_task_self_, host)
    }

    func read(connection: Connection) -> Reading {
        let now = ContinuousClock.now
        let ticks = CPUTicks.read(from: host)
        let counters = connection.link.flatMap { ByteCounters.read(interface: $0.name) }
        if lastTemperatureTime.map({ now - $0 >= .seconds(3) }) ?? true {
            if !temperatureSupportKnown {
                temperatureSupported = TemperatureSensors.currentModelSupported
                temperatureSupportKnown = true
                if !temperatureSupported {
                    temperatures = Temperatures(supported: false)
                }
            }
            if temperatureSupported {
                temperatureSensors = temperatureSensors ?? TemperatureSensors()
                if let sensors = temperatureSensors {
                    temperatures = sensors.read()
                    if temperatures.cpu == nil && temperatures.board == nil {
                        temperatureSensors = nil
                    }
                } else {
                    // A supported model with a temporarily unavailable SMC keeps
                    // the fields visible as "—" and retries on the next tick.
                    temperatures = Temperatures(supported: true)
                }
            }
            lastTemperatureTime = now
        }
        var reading = Reading(connection: connection, temperatures: temperatures)

        let sample = state.read(ticks: ticks, interface: connection.link?.name, counters: counters, at: now)
        reading.cpu = sample.cpu
        reading.traffic = sample.traffic
        return reading
    }

    func resetNetwork() {
        state.resetNetwork()
    }
}

struct SamplerState {
    private var previousCPU: CPUTicks?
    private var previousNetwork: ByteCounters?
    private var previousInterface: String?
    private var previousTime: ContinuousClock.Instant?

    mutating func resetNetwork() {
        previousNetwork = nil
        previousInterface = nil
    }

    mutating func read(ticks: CPUTicks?, interface: String?, counters: ByteCounters?,
                       at now: ContinuousClock.Instant) -> (cpu: Double?, traffic: TrafficRate?) {
        var sample: (cpu: Double?, traffic: TrafficRate?) = (nil, nil)
        if let previousTime {
            let duration = (now - previousTime).components
            let elapsed = Double(duration.seconds) + Double(duration.attoseconds) / 1e18
            // Drop the interval that includes a system sleep or a long scheduling delay.
            if elapsed > 0, elapsed <= 5 {
                if let ticks, let previousCPU {
                    sample.cpu = ticks.load(since: previousCPU)
                }
                if interface == previousInterface, let counters, let previousNetwork {
                    sample.traffic = counters.rate(since: previousNetwork, elapsed: elapsed)
                }
            }
        }

        previousTime = now
        previousNetwork = counters
        previousInterface = interface
        previousCPU = ticks
        return sample
    }
}

// Keep route discovery and sensor I/O off the AppKit main thread. One sampler owns the baselines.
actor TelemetrySampler {
    private let sampler = Sampler()
    private var lastPathRevision: Int?

    func read(path: NWPath?, revision: Int) -> Reading {
        if lastPathRevision != revision {
            sampler.resetNetwork()
            lastPathRevision = revision
        }
        // Split-tunnel routes can change without a path update.
        let connection = path.map { Connection(path: $0) } ?? .checking
        var reading = sampler.read(connection: connection)
        if connection.connected {
            reading.proxyModes = SystemProxyMode.read()
        }
        return reading
    }
}

enum DisplayFormat {
    static func temperature(_ value: Double?, compact: Bool = false) -> String {
        guard let value else { return "—" }
        return "\(Int(value.rounded()))" + (compact ? "°" : "\u{00a0}°C")
    }

    static func percent(_ cpu: Double?) -> String {
        guard let cpu else { return "—" }
        return "\(Int((cpu * 100).rounded()))%"
    }

    static func rate(_ bytes: Double?) -> String {
        guard let bytes else { return "—" }
        let units = [L10n.text("B/s"), L10n.text("KB/s"), L10n.text("MB/s"), L10n.text("GB/s"), L10n.text("TB/s")]
        var amount = bytes
        var unit = 0
        while amount >= 999.5, unit < units.count - 1 {
            amount /= 1000
            unit += 1
        }

        let value = unit > 0 && amount < 9.95
            ? String(format: "%.1f", locale: L10n.locale, amount)
            : String(Int(amount.rounded()))
        return "\(value)\u{00a0}\(units[unit])"
    }
}
