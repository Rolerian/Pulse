import Darwin
import IOKit

struct Temperatures: Equatable, Sendable {
    var cpu: Double?
    var board: Double?
    var boardDetail: String?
    var supported = true
}

struct TemperatureSensors {
    private let reader: SMCReader
    private let cpu: [SMCReader.Key]
    private let board: SMCReader.Key?
    private let boardDetail: String?

    static func supports(modelIdentifier: String) -> Bool {
        ["Mac17,3", "Mac17,4"].contains(modelIdentifier)
    }

    static var currentModelSupported: Bool {
        var model = [UInt8](repeating: 0, count: 64)
        var size = model.count
        guard sysctlbyname("hw.model", &model, &size, nil, 0) == 0 else { return false }
        return supports(modelIdentifier: String(decoding: model.prefix(while: { $0 != 0 }), as: UTF8.self))
    }

    init?() {
        // Apple Silicon only: the base M5 Air has distinct probes for its two CPU clusters.
        guard Self.currentModelSupported else { return nil }
        let cpuNames = ["Tp00", "Tp04", "Tp08", "Tp0C", "Tp0G", "Te04", "Te08", "Te0C", "Te0R"]
        let boardName = "TCHP"
        boardDetail = L10n.text("Power zone")

        guard let reader = SMCReader() else { return nil }
        self.reader = reader
        cpu = cpuNames.compactMap(reader.temperatureKey)
        board = reader.temperatureKey(boardName)
        if cpu.isEmpty && board == nil { return nil }
    }

    func read() -> Temperatures {
        let boardReading = board.flatMap(reader.celsius)
        return Temperatures(cpu: cpu.compactMap(reader.celsius).max(),
                            board: boardReading, boardDetail: boardReading == nil ? nil : boardDetail)
    }
}

// AppleSMC's read-only key queries use an 80-byte IOKit message on Apple Silicon.
private final class SMCReader {
    struct Key {
        let id: UInt32
        let size: UInt32
        let type: UInt32
    }

    private let connection: io_connect_t

    init?() {
        var services: io_iterator_t = 0
        let matching = IOServiceMatching("AppleSMC")
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &services) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(services) }

        var service = IOIteratorNext(services)
        while service != 0 {
            var port: io_connect_t = 0
            let result = IOServiceOpen(service, mach_task_self_, 0, &port)
            IOObjectRelease(service)
            if result == KERN_SUCCESS {
                connection = port
                return
            }
            service = IOIteratorNext(services)
        }
        return nil
    }

    deinit { IOServiceClose(connection) }

    func temperatureKey(_ name: String) -> Key? {
        let id = Self.fourCC(name)
        guard let info = request(command: 9, key: id) else { return nil }
        let size = info.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 28, as: UInt32.self) }
        let type = info.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 32, as: UInt32.self) }
        guard (type == Self.floatType && size == 4) || (type == Self.fixedPointType && size == 2) else {
            return nil
        }
        return Key(id: id, size: size, type: type)
    }

    func celsius(_ key: Key) -> Double? {
        guard let reply = request(command: 5, key: key.id, size: key.size) else { return nil }
        let value: Double
        if key.type == Self.floatType {
            let bits = reply.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 48, as: UInt32.self) }
            value = Double(Float(bitPattern: UInt32(littleEndian: bits)))
        } else {
            let bits = reply.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 48, as: Int16.self) }
            value = Double(Int16(bigEndian: bits)) / 256
        }
        return (1...125).contains(value) ? value : nil
    }

    private static let floatType = fourCC("flt ")
    private static let fixedPointType = fourCC("sp78")

    private static func fourCC(_ name: String) -> UInt32 {
        name.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    private func request(command: UInt8, key: UInt32, size: UInt32 = 0) -> [UInt8]? {
        var input = [UInt8](repeating: 0, count: 80)
        input.withUnsafeMutableBytes {
            $0.storeBytes(of: key, as: UInt32.self)
            $0.storeBytes(of: size, toByteOffset: 28, as: UInt32.self)
            $0[42] = command
        }
        var output = [UInt8](repeating: 0, count: 80)
        var outputSize = output.count
        let result = input.withUnsafeBytes { requestBuffer in
            output.withUnsafeMutableBytes { replyBuffer in
                IOConnectCallStructMethod(connection, 2, requestBuffer.baseAddress, requestBuffer.count,
                                          replyBuffer.baseAddress, &outputSize)
            }
        }
        guard result == KERN_SUCCESS, outputSize == output.count, output[40] == 0 else { return nil }
        return output
    }
}
