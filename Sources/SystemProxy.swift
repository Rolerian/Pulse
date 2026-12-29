import Foundation
import SystemConfiguration

enum SystemProxyMode: String, CaseIterable, Sendable {
    case http = "HTTP"
    case https = "HTTPS"
    case socks = "SOCKS"
    case pac = "PAC"
    case discovery = "WPAD"

    private var enableKey: String {
        switch self {
        case .http: kSCPropNetProxiesHTTPEnable as String
        case .https: kSCPropNetProxiesHTTPSEnable as String
        case .socks: kSCPropNetProxiesSOCKSEnable as String
        case .pac: kSCPropNetProxiesProxyAutoConfigEnable as String
        case .discovery: kSCPropNetProxiesProxyAutoDiscoveryEnable as String
        }
    }

    static func enabled(in settings: [String: Any]) -> [Self] {
        allCases.filter { (settings[$0.enableKey] as? NSNumber)?.intValue == 1 }
    }

    static func read() -> [Self] {
        let settings = SCDynamicStoreCopyProxies(nil) as? [String: Any] ?? [:]
        return enabled(in: settings)
    }
}
