import ServiceManagement
import Darwin
import Foundation

func expect(_ condition: @autoclosure () -> Bool, _ message: String,
            file: StaticString = #filePath, line: UInt = #line) {
    guard condition() else {
        fputs("FAIL \(file):\(line): \(message)\n", stderr)
        exit(1)
    }
}

func close(_ value: Double?, _ expected: Double, accuracy: Double = 0.000_001) -> Bool {
    guard let value else { return false }
    return abs(value - expected) <= accuracy
}

func traffic(_ csv: String) -> [ProcessTraffic]? {
    NetworkProcessCounters.parse(csv)
}

// MARK: - nettop CSV

let withTrailing = """
time,,bytes_in,bytes_out,
23:59:59.500000,openvpn.2000000001,100,100,
time,,bytes_in,bytes_out,
00:00:00.500000,openvpn.2000000001,200,300,
00:00:00.500000,Example, Inc..2000000002,500,100,
"""
let withoutTrailing = """
time,,bytes_in,bytes_out
23:59:59.500000,openvpn.2000000001,100,100
time,,bytes_in,bytes_out
00:00:00.500000,openvpn.2000000001,200,300
00:00:00.500000,Example, Inc..2000000002,500,100
"""
for (label, csv) in [("trailing comma", withTrailing), ("no trailing comma", withoutTrailing)] {
    expect(traffic(csv) != nil, "\(label): valid output must parse")
    let parsed = traffic(csv) ?? []
    expect(parsed.count == 2, "\(label): expected two processes, got \(parsed.count)")
    let openvpn = parsed.first { $0.pid == 2_000_000_001 }
    let example = parsed.first { $0.pid == 2_000_000_002 }
    expect(close(openvpn?.received, 200) && close(openvpn?.sent, 300),
           "\(label): midnight rollover and rates for openvpn")
    expect(openvpn?.name == "openvpn", "\(label): openvpn name")
    expect(close(example?.received, 500) && close(example?.sent, 100),
           "\(label): rates for a name containing a comma")
    expect(example?.name == "Example, Inc.", "\(label): comma-preserving name")
}
print("PASS: nettop parser accepts both trailing-comma forms, commas in names and midnight")

let multipleCommas = """
time,,bytes_in,bytes_out
23:59:59.000000,Alpha.1,10,20
time,,bytes_in,bytes_out
00:00:01.000000,Acme,Inc.,Labs.2000000003,600,900
"""
if let parsed = traffic(multipleCommas), let row = parsed.first {
    expect(parsed.count == 1, "multiple commas: one process")
    expect(row.name == "Acme,Inc.,Labs", "multiple commas: name")
    expect(close(row.received, 300) && close(row.sent, 450), "multiple commas: two-second interval")
} else {
    expect(false, "multiple commas: valid output must parse")
}
print("PASS: nettop parser keeps multiple commas inside names and scales rates")

let zeroActivity = """
time,,bytes_in,bytes_out,
00:00:00.000000,idle.2000000004,0,0,
time,,bytes_in,bytes_out,
00:00:01.000000,idle.2000000004,0,0,
"""
expect(traffic("") == nil, "empty output is an error")
expect(traffic("   \n\n") == nil, "whitespace-only output is an error")
expect(traffic("time,,bytes_in,bytes_out,\n") == nil, "header-only output is an error")
expect(traffic("00:00:00.000000,foo.1,0,0,\n") == nil, "data without a header is an error")
expect(traffic("""
time,,bytes_in,bytes_out,
00:00:00.000000,foo.1,0,0,
""") == nil, "one sample is an error")
expect(traffic("""
time,,bytes_in,bytes_out,
00:00:00.000000,foo.1,0,0,
time,,bytes_in,bytes_out,
00:00:01.000000,broken
""") == nil, "truncated second-sample row is an error")
expect(traffic("""
time,,bytes_in,bytes_out,
00:00:00.000000,foo.1,0,0,
time,,bytes_in,bytes_out,
00:00:01.000000,foo.1,abc,0,
""") == nil, "non-numeric byte count is an error")
expect(traffic("""
time,,bytes_in,bytes_out,
00:00:00.000000,foo.1,0,0,
time,,bytes_in,bytes_out,
00:00:01.000000,foo.1,-1,0,
""") == nil, "negative byte count is an error")
expect(traffic("""
time,,bytes_in,bytes_out,
00:00:00.000000,foo.1,0,0,
time,,bytes_in,bytes_out,
25:00:01.000000,foo.1,1,1,
""") == nil, "invalid time is an error")
expect(traffic("""
time,,bytes_in,bytes_out,
00:00:00.000000,foo.1,0,0,
time,,bytes_in,bytes_out,
00:00:00.400000,foo.1,1,1,
""") == nil, "interval shorter than 0.5 s is an error")
expect(traffic("""
time,,bytes_in,bytes_out,
00:00:00.000000,foo.1,0,0,
time,,bytes_in,bytes_out,
00:00:06.000000,foo.1,1,1,
""") == nil, "interval longer than 5 s is an error")
expect(traffic("""
time,,bytes_in,bytes_out,
time,,bytes_in,bytes_out,
00:00:01.000000,foo.1,1,1,
""") == nil, "first sample without data rows is an error")
expect(traffic(zeroActivity)?.isEmpty == true, "valid zero activity is an empty list, not nil")
print("PASS: nettop parser separates zero activity from empty and corrupted output")

// MARK: - Process ranking and labels

let trafficRows = [
    ProcessTraffic(pid: 2_000_000_011, name: "openvpn", received: 100, sent: 500),
    ProcessTraffic(pid: 2_000_000_012, name: "ExampleApp", received: 500, sent: 100),
    ProcessTraffic(pid: 2_000_000_013, name: "Other", received: 300, sent: 300),
    ProcessTraffic(pid: 2_000_000_014, name: "Small", received: 200, sent: 200),
]
let downloads = ProcessActivity.ranks(trafficRows, by: \.received)
let uploads = ProcessActivity.ranks(trafficRows, by: \.sent)
expect(downloads.map(\.name) == ["ExampleApp", "Other", "Small"], "download ranking")
expect(uploads.map(\.name) == ["openvpn", "Other", "Small"], "upload ranking")
expect(downloads.map(\.isVPNTunnel) == [false, false, false], "download VPN flags")
expect(uploads.map(\.isVPNTunnel) == [true, false, false], "upload VPN flag")
print("PASS: top-three ranking and VPN process labels")

// MARK: - System proxy flags and indicator scenarios

let proxyModes = SystemProxyMode.enabled(in: [
    "HTTPEnable": 0, "HTTPProxy": "127.0.0.1",
    "HTTPSEnable": 1, "SOCKSEnable": 1,
    "ProxyAutoConfigEnable": 1, "ProxyAutoDiscoveryEnable": 1
])
expect(SystemProxyMode.enabled(in: ["HTTPEnable": 1]) == [.http], "HTTP flag")
expect(SystemProxyMode.enabled(in: ["HTTPProxy": "127.0.0.1"]).isEmpty, "address without flag")
expect(proxyModes == [.https, .socks, .pac, .discovery], "enabled proxy modes")

let wifi = MeasuredLink(name: "en0", kind: .wifi)
let direct = Reading(connection: .online(wifi, vpnActive: false))
let vpnOnly = Reading(connection: .online(wifi, vpnActive: true))
let proxyOnly = Reading(connection: direct.connection, proxyModes: proxyModes)
let proxyAndVPN = Reading(connection: vpnOnly.connection, proxyModes: proxyModes)
expect(direct.proxyDescription == nil, "no proxy badge without flags")
expect(vpnOnly.proxyDescription == nil, "no proxy badge with VPN only")
expect(proxyOnly.proxyDescription?.contains("HTTPS, SOCKS, PAC, WPAD") == true, "proxy types are listed")
expect(vpnOnly.connection.vpnActive, "VPN route state is preserved")
expect(proxyAndVPN.connection.vpnActive && proxyAndVPN.proxyDescription != nil,
       "simultaneous VPN and proxy indicators are independent")
print("PASS: direct, VPN-only, proxy-only and simultaneous indicator states")

// MARK: - CPU warning duration and reset

do {
    let start = ContinuousClock.now
    let load = Reading(cpu: 1, temperatures: Temperatures(cpu: 100))
    let limits = MetricLimits()
    var warnings = MetricWarnings()
    for second in 0..<5 {
        expect(warnings.update(for: load, limits: limits, at: start + .seconds(second)) == [.cpuTemperature],
               "CPU warning must wait five seconds")
    }
    let fifthSecond = start + .seconds(5)
    expect(warnings.update(for: load, limits: limits, at: fifthSecond) == [.cpu, .cpuTemperature],
           "CPU warning appears at five seconds")
    expect(warnings.update(for: load, limits: limits, at: fifthSecond + .seconds(3)) == [.cpuTemperature],
           "long gap resets the CPU timer")
    expect(warnings.update(for: Reading(), limits: limits, at: fifthSecond + .seconds(4)).isEmpty,
           "missing sample clears warnings")
    expect(warnings.update(for: load, limits: limits, at: fifthSecond + .seconds(5)) == [.cpuTemperature],
           "CPU timer restarts after a missing sample")
}
print("PASS: CPU warning duration, pause and missing-sample recovery")

// MARK: - Byte counters

let previousBytes = ByteCounters(received: 1_000, sent: 500)
let currentBytes = ByteCounters(received: 3_000, sent: 1_500)
let bytesRate = currentBytes.rate(since: previousBytes, elapsed: 2)
expect(close(bytesRate?.received, 1_000) && close(bytesRate?.sent, 500), "normal byte rate")
expect(ByteCounters(received: 100, sent: 1_500).rate(since: previousBytes, elapsed: 1) == nil,
       "received counter reset must drop the sample")
expect(ByteCounters(received: 3_000, sent: 100).rate(since: previousBytes, elapsed: 1) == nil,
       "sent counter reset must drop the sample")
expect(currentBytes.rate(since: previousBytes, elapsed: 0) == nil, "zero elapsed time")
expect(currentBytes.rate(since: previousBytes, elapsed: -1) == nil, "negative elapsed time")
expect(ByteCounters(received: .max, sent: .max).rate(since: ByteCounters(received: .max - 10, sent: .max - 10),
                                                     elapsed: 2)?.received == 5, "large counters do not overflow")
print("PASS: byte counter reset and rate guards")

// MARK: - CPU tick arithmetic

let previousCPU = CPUTicks(user: 100, system: 50, idle: 850, nice: 0)
let currentCPU = CPUTicks(user: 160, system: 70, idle: 1_160, nice: 10)
expect(close(currentCPU.load(since: previousCPU), 0.225), "normal CPU load")
let wrappedPrevious = CPUTicks(user: UInt32.max - 9, system: 0, idle: UInt32.max - 9, nice: 0)
let wrappedCurrent = CPUTicks(user: 90, system: 0, idle: 90, nice: 0)
expect(close(wrappedCurrent.load(since: wrappedPrevious), 0.5), "CPU ticks wrap as UInt32")
expect(currentCPU.load(since: currentCPU) == nil, "unchanged CPU ticks are not a sample")
expect(close(CPUTicks(user: 0, system: 0, idle: 100, nice: 0).load(since: CPUTicks(user: 0, system: 0, idle: 0, nice: 0)),
             0), "idle-only interval is zero load")
print("PASS: CPU tick load and overflow")

// MARK: - Sampler interval state

do {
    let start = ContinuousClock.now
    var state = SamplerState()
    let first = state.read(ticks: previousCPU, interface: "en0", counters: previousBytes, at: start)
    expect(first.cpu == nil && first.traffic == nil, "first sampler reading is a baseline")
    let second = state.read(ticks: currentCPU, interface: "en0", counters: currentBytes, at: start + .seconds(1))
    expect(close(second.cpu, 0.225), "sampler CPU rate")
    expect(close(second.traffic?.received, 2_000) && close(second.traffic?.sent, 1_000), "sampler traffic rate")

    let reset = state.read(ticks: nil, interface: "en0", counters: ByteCounters(received: 100, sent: 50),
                           at: start + .seconds(2))
    expect(reset.traffic == nil, "sampler drops a counter reset")
    let recovered = state.read(ticks: nil, interface: "en0", counters: ByteCounters(received: 300, sent: 150),
                               at: start + .seconds(3))
    expect(close(recovered.traffic?.received, 200) && close(recovered.traffic?.sent, 100),
           "sampler recovers after a counter reset")
}
print("PASS: sampler counter reset and recovery")

do {
    let start = ContinuousClock.now
    var state = SamplerState()
    _ = state.read(ticks: nil, interface: "en0", counters: previousBytes, at: start)
    _ = state.read(ticks: nil, interface: "en0", counters: currentBytes, at: start + .seconds(1))
    let switched = state.read(ticks: nil, interface: "en1", counters: ByteCounters(received: 5_000, sent: 2_000),
                              at: start + .seconds(2))
    expect(switched.traffic == nil, "interface change drops the first sample")
    let settled = state.read(ticks: nil, interface: "en1", counters: ByteCounters(received: 7_000, sent: 3_000),
                             at: start + .seconds(3))
    expect(close(settled.traffic?.received, 2_000) && close(settled.traffic?.sent, 1_000),
           "new interface produces a rate on its second sample")
}
print("PASS: interface change resets network baselines")

do {
    let start = ContinuousClock.now
    var state = SamplerState()
    _ = state.read(ticks: previousCPU, interface: "en0", counters: previousBytes, at: start)
    let paused = state.read(ticks: CPUTicks(user: 200, system: 50, idle: 900, nice: 0),
                            interface: "en0", counters: ByteCounters(received: 10_000, sent: 5_000),
                            at: start + .seconds(10))
    expect(paused.cpu == nil && paused.traffic == nil, "sleep-length gap is dropped")
    let resumed = state.read(ticks: CPUTicks(user: 300, system: 50, idle: 950, nice: 0),
                             interface: "en0", counters: ByteCounters(received: 12_000, sent: 6_000),
                             at: start + .seconds(11))
    expect(resumed.cpu != nil, "CPU resumes after sleep")
    expect(close(resumed.traffic?.received, 2_000) && close(resumed.traffic?.sent, 1_000),
           "traffic resumes after sleep")
}
print("PASS: sleep-length pause is skipped and then recovers")

do {
    let start = ContinuousClock.now
    var state = SamplerState()
    _ = state.read(ticks: previousCPU, interface: "en0", counters: previousBytes, at: start)
    _ = state.read(ticks: currentCPU, interface: "en0", counters: currentBytes, at: start + .seconds(1))
    state.resetNetwork()
    let reset = state.read(ticks: currentCPU, interface: "en0", counters: ByteCounters(received: 4_000, sent: 2_000),
                           at: start + .seconds(2))
    expect(reset.traffic == nil, "resetNetwork drops the network baseline")
    let after = state.read(ticks: currentCPU, interface: "en0", counters: ByteCounters(received: 5_000, sent: 2_500),
                           at: start + .seconds(3))
    expect(close(after.traffic?.received, 1_000) && close(after.traffic?.sent, 500),
           "resetNetwork resumes with a fresh baseline")
}
print("PASS: explicit network reset keeps CPU sampling")

// MARK: - Thresholds and persistence

do {
    let suite = "PulseUnitTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    var limits = MetricLimits()
    limits[.cpu] = 42.5
    limits[.cpuTemperature] = 80
    limits[.download] = 1.25
    limits[.upload] = 0
    limits.save(to: defaults)
    expect(MetricLimits.load(from: defaults) == limits, "limits round-trip through UserDefaults")

    defaults.set(["cpu": 150, "download": -1, "upload": 10, "boardTemperature": 70.5],
                 forKey: "metricLimits")
    let loaded = MetricLimits.load(from: defaults)
    expect(loaded[.cpu] == 90, "out-of-range CPU limit falls back to default")
    expect(loaded[.download] == 0, "negative download limit falls back to default")
    expect(loaded[.upload] == 10, "valid saved limit is loaded")
    expect(loaded[.boardTemperature] == 70.5, "valid saved board limit is loaded")

    var warnings = MetricLimits()
    warnings[.download] = 1
    warnings[.upload] = 0
    let reading = Reading(traffic: TrafficRate(received: 1_500_000, sent: 5_000_000))
    expect(warnings.warnings(for: reading) == [.download], "zero threshold disables a warning")
}
print("PASS: threshold validation, warning values and UserDefaults persistence")

// MARK: - Temperature model support

expect(TemperatureSensors.supports(modelIdentifier: "Mac17,3"), "Mac17,3 has a sensor profile")
expect(TemperatureSensors.supports(modelIdentifier: "Mac17,4"), "Mac17,4 has a sensor profile")
expect(!TemperatureSensors.supports(modelIdentifier: "MacBookPro18,1"), "other Apple Silicon is unsupported")
expect(!TemperatureSensors.supports(modelIdentifier: "x86_64"), "Intel is outside the supported scope")
expect(Temperatures().supported, "supported is the default for synthetic readings")
expect(!Temperatures(supported: false).supported, "unsupported state is explicit")
print("PASS: temperature model support is limited to Mac17,3 and Mac17,4")

expect(Metric.visible(temperaturesSupported: false) == [.cpu, .download, .upload], "unsupported thresholds")
expect(Metric.visible(temperaturesSupported: true) == Metric.allCases, "supported thresholds")
print("PASS: temperature thresholds follow model support")

// Exercise the same routing-message decoder used for NET_RT_DUMP2.
func routeRecord(_ index: UInt16, _ address: [UInt8], flags: Int32 = RTF_UP) -> [UInt8] {
    let ipv6 = address.count == 16
    let size = ipv6 ? MemoryLayout<sockaddr_in6>.size : MemoryLayout<sockaddr_in>.size
    var dst = [UInt8](repeating: 0, count: size)
    dst[0] = UInt8(size)
    dst[1] = UInt8(ipv6 ? AF_INET6 : AF_INET)
    let offset = ipv6 ? 8 : 4
    dst.replaceSubrange(offset..<(offset + address.count), with: address)
    var header = rt_msghdr2()
    header.rtm_msglen = UInt16(MemoryLayout<rt_msghdr2>.size + size)
    header.rtm_index = index
    header.rtm_version = UInt8(RTM_VERSION)
    header.rtm_flags = flags
    header.rtm_addrs = RTA_DST
    return withUnsafeBytes(of: header) { Array($0) } + dst
}

func routes(_ records: [UInt8]) -> NetworkRoutes {
    NetworkRoutes.parse(records, uplinks: []) { $0 == 1 ? "en0" : "utun4" }
}
let physicalDefault = routeRecord(1, [0,0,0,0])
let splitRoute = routeRecord(2, [10,0,0,0])
let fullRoutes = routeRecord(2, [0,0,0,0]) + routeRecord(2, [128,0,0,0])
let linkLocal6 = routeRecord(2, [0xfe,0x80] + Array(repeating: 0, count: 14))
expect(!routes(physicalDefault + linkLocal6).vpnActive, "link local is not VPN")
expect(!routes(routeRecord(2, [10,0,0,0], flags: RTF_UP | RTF_IFSCOPE)).vpnActive, "scoped route")
expect(routes(routeRecord(2, Array(repeating: 0, count: 16))).vpnActive, "IPv6 default tunnel")
for records in [splitRoute, fullRoutes] {
    let decoded = routes(physicalDefault + records)
    expect(decoded.vpnActive && decoded.uplinks == ["en0"], "VPN preserves physical uplink")
    let mixed = Reading(connection: .online(wifi, vpnActive: decoded.vpnActive),
                        proxyModes: SystemProxyMode.enabled(in: ["SOCKSEnable": 1]))
    expect(mixed.connection.vpnActive && mixed.proxyModes == [.socks], "VPN with SOCKS")
}
print("PASS: direct, split and full tunnel route records, IPv6 and simultaneous proxy")

let mixedPIDs = """
time,,bytes_in,bytes_out,
00:00:00.000000,unattributed.0,123,456,
00:00:00.000000,client.42,0,0,
time,,bytes_in,bytes_out,
00:00:01.000000,.0,999,999,
00:00:01.000000,client.42,123,456,
"""
let clients = traffic(mixedPIDs)
expect(clients?.map(\.pid) == [42], "PID 0 cannot suppress other processes or enter rankings")
expect(close(clients?.first?.received, 123) && close(clients?.first?.sent, 456), "valid traffic preserved")
expect(traffic(mixedPIDs.replacingOccurrences(of: "client.42", with: "client.0")) == nil,
       "no attributable process in either snapshot")
expect(traffic(mixedPIDs.replacingOccurrences(of: "client.42", with: "client.-1")) == nil,
       "negative PID remains invalid")
print("PASS: ignore PID zero while retaining valid per-process counters")

do {
    let suite = "PulseSettings.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    var prefs = MenuPreferences.load(from: defaults)
    expect(!prefs.compact && prefs.showVPN && prefs.showProxy && Metric.allCases.allSatisfy { prefs[$0] },
           "existing installations default to the full layout")
    prefs.compact = true
    prefs[.upload] = false
    prefs.showProxy = false
    prefs.save(to: defaults)
    expect(MenuPreferences.load(from: defaults) == prefs, "menu settings round-trip")
    var limits = MetricLimits()
    limits[.boardTemperature] = 76
    limits[.download] = 0.000123456
    var draft = ThresholdDraft(limits, temperaturesSupported: false)
    draft.fields[.cpu] = "91,5"
    expect(draft.validated?[.cpu] == 91.5 && draft.validated?[.boardTemperature] == 76 &&
           draft.validated?[.download] == 0.000123456, "editing preserves hidden and fractional thresholds")
    for invalid in ["", "-1", "101", "NaN", "inf"] {
        draft.fields[.cpu] = invalid
        expect(draft.validated == nil, "invalid draft cannot be applied")
    }
}
print("PASS: display preferences and threshold drafts")

@MainActor
func checkLogin() throws {
    var state = SMAppService.Status.notRegistered
    var changes: [Bool] = []
    let item = LoginItem(status: { state }, change: { on in
        changes.append(on)
        state = on ? .enabled : .notRegistered
    }, openSettings: {})
    var draft = LoginDraft(item.status())
    try draft.apply(to: item)
    expect(changes.isEmpty, "no login change on unrelated settings")
    draft.enabled = true
    try draft.apply(to: item)
    expect(draft.enabled && state == .enabled, "registration confirmed by service")
    draft.enabled = false
    try draft.apply(to: item)
    expect(!draft.enabled && changes == [true, false], "unregister")
    state = .requiresApproval
    draft.refresh(item.status())
    expect(!draft.enabled && draft.status == .requiresApproval, "pending is not enabled")
    state = .enabled
    try draft.apply(to: item)
    expect(draft.enabled && changes.count == 2, "external change wins")
    let broken = LoginItem(status: { .enabled }, change: { _ in throw CocoaError(.fileWriteUnknown) }, openSettings: {})
    draft.enabled = false
    do { try draft.apply(to: broken); fatalError("expected registration error") }
    catch { expect(draft.enabled, "registration failure restores system status") }
}
try checkLogin()
print("PASS: login registration, approval, external changes and errors with test service")
