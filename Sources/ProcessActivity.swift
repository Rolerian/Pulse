import Darwin
import Foundation

struct RankedProcess: Identifiable, Equatable, Sendable {
    let id: pid_t
    let name: String
    let value: Double
    var isVPNTunnel = false
}

struct ProcessActivity: Equatable, Sendable {
    let downloads: [RankedProcess]?
    let uploads: [RankedProcess]?
    let cpu: [RankedProcess]?

    static func sample() -> Self {
        let before = CPUProcessCounters.read()
        let traffic = NetworkProcessCounters.sample()
        // The two nettop snapshots normally span one second. If nettop is
        // unavailable, CPU still needs its own sampling window.
        let elapsed = ContinuousClock.now - before.time
        if elapsed < .seconds(1) {
            let wait = (Duration.seconds(1) - elapsed).components
            Thread.sleep(forTimeInterval: Double(wait.seconds) + Double(wait.attoseconds) / 1e18)
        }
        let cpu = CPUProcessCounters.read().rates(since: before)
        return Self(
            downloads: traffic.map { ranks($0, by: \.received) },
            uploads: traffic.map { ranks($0, by: \.sent) },
            cpu: cpu
        )
    }

    static func ranks(_ traffic: [ProcessTraffic], by key: KeyPath<ProcessTraffic, Double>) -> [RankedProcess] {
        let top = traffic.filter { $0[keyPath: key] > 0 }
            .sorted {
                let first = $0[keyPath: key], second = $1[keyPath: key]
                return first == second ? $0.pid < $1.pid : first > second
            }
            .prefix(3)
        return top.map { process in
            let name = ProcessName.read(process.pid) ?? process.name
            return RankedProcess(id: process.pid, name: name, value: process[keyPath: key],
                                 isVPNTunnel: process.name.lowercased() == "openvpn" || name.lowercased() == "openvpn")
        }
    }
}

private enum ProcessName {
    static func read(_ pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(PATH_MAX))
        if proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 {
            let path = String(decoding: buffer.prefix(while: { $0 != 0 }), as: UTF8.self)
            return friendly((path as NSString).lastPathComponent)
        }
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return friendly(String(decoding: buffer.prefix(while: { $0 != 0 }), as: UTF8.self))
    }

    private static func friendly(_ name: String) -> String {
        switch name {
        case "com.apple.WebKit.Networking": L10n.text("WebKit — Network")
        case "com.apple.WebKit.WebContent": L10n.text("WebKit — Content")
        case "com.apple.WebKit.GPU": L10n.text("WebKit — Graphics")
        default: name
        }
    }
}

private struct CPUProcessCounters {
    struct Counter {
        let start: UInt64
        let ticks: UInt64
    }

    private static let secondsPerTick: Double? = {
        var timebase = mach_timebase_info_data_t()
        guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.denom != 0 else { return nil }
        return Double(timebase.numer) / (Double(timebase.denom) * 1e9)
    }()

    let time: ContinuousClock.Instant
    let counters: [pid_t: Counter]

    static func read() -> Self {
        let time = ContinuousClock.now
        let capacity = max(0, Int(proc_listallpids(nil, 0))) + 64
        var pids = [pid_t](repeating: 0, count: capacity)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        let ownPID = getpid()
        var counters: [pid_t: Counter] = [:]
        for pid in pids.prefix(max(0, Int(count))) where pid > 0 && pid != ownPID {
            var usage = rusage_info_v0()
            let result = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V0, $0)
                }
            }
            if result == 0 {
                counters[pid] = Counter(start: usage.ri_proc_start_abstime,
                                        ticks: usage.ri_user_time + usage.ri_system_time)
            }
        }
        return Self(time: time, counters: counters)
    }

    func rates(since before: Self) -> [RankedProcess]? {
        let interval = (time - before.time).components
        let seconds = Double(interval.seconds) + Double(interval.attoseconds) / 1e18
        guard let secondsPerTick = Self.secondsPerTick, (0.5...5).contains(seconds),
              !before.counters.isEmpty, !counters.isEmpty else { return nil }
        let rates = counters.compactMap { pid, current -> (pid_t, Double)? in
            guard let previous = before.counters[pid], previous.start == current.start,
                  previous.ticks < current.ticks else { return nil }
            let fraction = Double(current.ticks - previous.ticks) * secondsPerTick / seconds
            return fraction >= 0.001 ? (pid, fraction) : nil
        }
        return rates.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }
            .prefix(3)
            .map { pid, fraction in
                RankedProcess(id: pid, name: ProcessName.read(pid) ?? "PID \(pid)", value: fraction)
            }
    }
}

struct ProcessTraffic: Sendable {
    let pid: pid_t
    let name: String
    let received: Double
    let sent: Double
}

enum NetworkProcessCounters {
    static func sample() -> [ProcessTraffic]? {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        // macOS may report app sockets routed through a VPN as having an undefined interface.
        process.arguments = ["-P", "-L", "2", "-s", "1", "-d", "-n", "-x", "-t", "external",
                             "-t", "undefined", "-J", "time,bytes_in,bytes_out"]
        var environment = ProcessInfo.processInfo.environment
        environment["LC_ALL"] = "C"
        process.environment = environment
        // EOF on stdin makes nettop consume a full core between snapshots.
        // Keep an idle writer alive until the child exits.
        let input = Pipe()
        process.standardInput = input
        defer { try? input.fileHandleForWriting.close() }
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let timeout = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 4, execute: timeout)
        defer { timeout.cancel() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return parse(String(decoding: data, as: UTF8.self))
    }

    static func parse(_ csv: String) -> [ProcessTraffic]? {
        var sampleCount = 0
        var baseline: Double?
        var timestamp: Double?
        var rows: [Int] = [0, 0]
        var deltas: [pid_t: (name: String, received: Double, sent: Double)] = [:]
        for line in csv.split(whereSeparator: \.isNewline) {
            if line.allSatisfy(\.isWhitespace) { continue }
            let columns = line.split(separator: ",", omittingEmptySubsequences: false)
            if columns.first?.trimmingCharacters(in: .whitespaces) == "time",
               columns.contains("bytes_in"), columns.contains("bytes_out") {
                sampleCount += 1
                guard sampleCount <= 2 else { return nil }
                continue
            }
            // A data row is "time,name.pid,bytes_in,bytes_out[,]" and the
            // process name itself may contain commas. Drop the optional
            // trailing empty field so both forms of the last comma work.
            var fields = Array(columns)
            if fields.last?.isEmpty == true { fields.removeLast() }
            guard sampleCount == 1 || sampleCount == 2, fields.count >= 4,
                  let time = seconds(fields[0]),
                  let received = bytes(fields[fields.count - 2]),
                  let sent = bytes(fields[fields.count - 1]) else { return nil }
            let identity = fields[1..<(fields.count - 2)].joined(separator: ",")
            guard let dot = identity.lastIndex(of: "."),
                  let pid = pid_t(identity[identity.index(after: dot)...]), pid >= 0 else { return nil }
            // nettop can include PID 0 alongside valid applications. It has
            // no rankable process, but must not invalidate the other rows.
            guard pid != 0 else { continue }
            let name = identity[..<dot].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            rows[sampleCount - 1] += 1
            if sampleCount == 1 {
                baseline = baseline ?? time
                continue
            }
            timestamp = timestamp ?? time
            if received > 0 || sent > 0 {
                let previous = deltas[pid]
                deltas[pid] = (name, (previous?.received ?? 0) + received, (previous?.sent ?? 0) + sent)
            }
        }
        guard sampleCount == 2, rows[0] > 0, rows[1] > 0,
              let baseline, let timestamp else { return nil }
        let elapsed = timestamp - baseline
        let interval = elapsed >= 0 ? elapsed : elapsed + 86_400
        guard (0.5...5).contains(interval) else { return nil }
        return deltas.map { pid, delta in
            ProcessTraffic(pid: pid, name: delta.name, received: delta.received / interval, sent: delta.sent / interval)
        }
    }

    private static func bytes(_ field: Substring) -> Double? {
        guard let value = Double(field.trimmingCharacters(in: .whitespaces)),
              value.isFinite, value >= 0 else { return nil }
        return value
    }

    private static func seconds(_ time: Substring) -> Double? {
        let components = time.trimmingCharacters(in: .whitespaces).split(separator: ":")
        guard components.count == 3, let hours = Double(components[0]),
              let minutes = Double(components[1]), let seconds = Double(components[2]),
              (0..<24).contains(hours), (0..<60).contains(minutes), (0..<60).contains(seconds) else { return nil }
        return hours * 3_600 + minutes * 60 + seconds
    }
}
