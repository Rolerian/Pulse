import Darwin
import SystemConfiguration

enum RoutingTable {
    static func records(operation: Int32, argument: Int32 = 0) -> [UInt8]? {
        var mib = [CTL_NET, AF_ROUTE, 0, 0, operation, argument]
        let mibCount = UInt32(mib.count)
        for _ in 0..<2 {
            var size = 0
            guard sysctl(&mib, mibCount, nil, &size, nil, 0) == 0 else { return nil }
            if size == 0 { return [] }
            var buffer = [UInt8](repeating: 0, count: size)
            let result = buffer.withUnsafeMutableBytes { sysctl(&mib, mibCount, $0.baseAddress, &size, nil, 0) }
            if result == 0, size <= buffer.count {
                buffer.removeLast(buffer.count - size)
                return buffer
            }
            // Routes or interfaces can change between requesting the size and reading the table.
            guard errno == ENOMEM else { return nil }
        }
        return nil
    }
}

struct NetworkRoutes {
    var uplinks: [String]
    var vpnActive: Bool

    static func read() -> Self? {
        guard let records = RoutingTable.records(operation: NET_RT_DUMP2) else { return nil }
        return parse(records, uplinks: configuredUplinks(), resolve: interfaceName)
    }

    static func parse(_ records: [UInt8], uplinks: [String], resolve: (UInt16) -> String?) -> Self {
        var result = Self(uplinks: uplinks, vpnActive: false)
        var names: [UInt16: String] = [:]
        let headerSize = MemoryLayout<rt_msghdr2>.size
        records.withUnsafeBytes { bytes in
            var offset = 0
            while offset + headerSize <= bytes.count {
                let header = bytes.loadUnaligned(fromByteOffset: offset, as: rt_msghdr2.self)
                let end = offset + Int(header.rtm_msglen)
                let destination = offset + headerSize
                guard end >= destination, end <= bytes.count else { return }
                offset = end

                guard header.rtm_version == RTM_VERSION, header.rtm_addrs & RTA_DST != 0,
                      isRouted(flags: header.rtm_flags), destination + 2 <= end else { continue }
                let length = Int(bytes[destination])
                let family = Int32(bytes[destination + 1])
                guard destination + length <= end else { continue }
                let address: UnsafeRawBufferPointer
                switch family {
                case AF_INET where length >= MemoryLayout<sockaddr_in>.size:
                    address = UnsafeRawBufferPointer(rebasing: bytes[(destination + 4)..<(destination + 8)])
                case AF_INET6 where length >= MemoryLayout<sockaddr_in6>.size:
                    address = UnsafeRawBufferPointer(rebasing: bytes[(destination + 8)..<(destination + 24)])
                default:
                    continue
                }

                let index = header.rtm_index
                guard let name = names[index] ?? resolve(index) else { continue }
                names[index] = name
                if LinkKind.isTunnel(name) {
                    if isTunnelDestination(address, family: family) {
                        result.vpnActive = true
                    }
                } else if name != "lo0", address.allSatisfy({ $0 == 0 }), !result.uplinks.contains(name) {
                    result.uplinks.append(name)
                }
            }
        }
        return result
    }

    static func isRouted(flags: Int32) -> Bool {
        let ignored = RTF_IFSCOPE | RTF_LOCAL | RTF_LLINFO | RTF_WASCLONED
            | RTF_MULTICAST | RTF_BROADCAST | RTF_REJECT | RTF_BLACKHOLE
        return flags & RTF_UP != 0 && flags & ignored == 0
    }

    private static func isTunnelDestination(_ address: UnsafeRawBufferPointer, family: Int32) -> Bool {
        if family == AF_INET {
            return address[0] != 127 && address[0] < 224 && !(address[0] == 169 && address[1] == 254)
        }
        let linkLocal = address[0] == 0xfe && address[1] & 0xc0 == 0x80
        let loopback = address.dropLast().allSatisfy { $0 == 0 } && address.last == 1
        return !linkLocal && !loopback && address[0] != 0xff
    }

    private static func interfaceName(_ index: UInt16) -> String? {
        var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
        guard if_indextoname(UInt32(index), &name) != nil else { return nil }
        return String(decoding: name.prefix(while: { $0 != 0 }).map(UInt8.init(bitPattern:)), as: UTF8.self)
    }

    private static func configuredUplinks() -> [String] {
        ["IPv4", "IPv6"].compactMap { family in
            let key = "State:/Network/Global/\(family)" as CFString
            let value = SCDynamicStoreCopyValue(nil, key) as? [String: Any]
            guard let name = value?["PrimaryInterface"] as? String, !LinkKind.isTunnel(name), name != "lo0" else {
                return nil
            }
            return name
        }
    }
}
