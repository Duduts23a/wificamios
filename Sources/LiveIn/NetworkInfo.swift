import Foundation
import Darwin

enum NetworkInfo {
    /// Alamat IPv4 WiFi (en*) dan hotspot (bridge*) yang sedang aktif.
    static func ipv4Addresses() -> [String] {
        var result: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            let ifa = p.pointee
            let flags = Int32(ifa.ifa_flags)
            let up = (flags & Int32(IFF_UP)) != 0 && (flags & Int32(IFF_RUNNING)) != 0
            let loop = (flags & Int32(IFF_LOOPBACK)) != 0
            if up, !loop, let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: ifa.ifa_name)
                if name.hasPrefix("en") || name.hasPrefix("bridge") {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    let r = getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
                    if r == 0 {
                        let ip = String(cString: host)
                        if !ip.hasPrefix("169.254"), !result.contains(ip) { result.append(ip) }
                    }
                }
            }
            ptr = ifa.ifa_next
        }
        return result
    }
}
