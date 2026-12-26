import Foundation
import Darwin

struct DiscoverInfo: Codable {
    let name: String?
    let base: String?
    let code: String?
    let version: String?
}

/// UDP 自动发现：向局域网广播 PHOTO_RELAY_DISCOVER_V1（端口 8766），电脑端回 JSON {name, base, code, version}
enum UDPDiscovery {
    static func discover(timeout: TimeInterval = 2.5, port: UInt16 = 8766) -> DiscoverInfo? {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 0, tv_usec: 400_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        let payload = Array("PHOTO_RELAY_DISCOVER_V1".utf8)
        // 候选广播地址：255.255.255.255 + 各网卡所在网段的广播地址（如 192.168.0.255）
        var targets: [in_addr_t] = [in_addr_t(INADDR_BROADCAST)]
        for b in localBroadcastAddrs() where !targets.contains(b) {
            targets.append(b)
        }

        func sendTo(_ ip: in_addr_t) {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            addr.sin_addr = in_addr(s_addr: ip)
            withUnsafePointer(to: &addr) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    _ = payload.withUnsafeBytes { raw in
                        sendto(fd, raw.baseAddress, payload.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
        }

        var buf = [UInt8](repeating: 0, count: 2048)
        var round = 0
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            round += 1
            for t in targets { sendTo(t) }
            var from = sockaddr_in()
            var fromLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) { p -> Int in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    recvfrom(fd, &buf, buf.count, 0, sa, &fromLen)
                }
            }
            if n > 0 {
                let data = Data(buf[0..<n])
                if let info = try? JSONDecoder().decode(DiscoverInfo.self, from: data),
                   let base = info.base, !base.isEmpty,
                   let code = info.code, !code.isEmpty {
                    return info
                }
            }
            _ = round
        }
        return nil
    }

    /// 用 getifaddrs 计算每个 IPv4 网卡的广播地址：(ip & mask) | ~mask
    private static func localBroadcastAddrs() -> [in_addr_t] {
        var result: [in_addr_t] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return result }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = ptr {
            let flags = Int32(bitPattern: cur.pointee.ifa_flags)
            if (flags & IFF_UP) != 0, (flags & IFF_BROADCAST) != 0,
               let aptr = cur.pointee.ifa_addr,
               let mptr = cur.pointee.ifa_netmask,
               aptr.pointee.sa_family == UInt8(AF_INET),
               mptr.pointee.sa_family == UInt8(AF_INET) {
                let ip = aptr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
                let mask = mptr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
                let b = (ip & mask) | ~mask
                if b != 0 && b != 0xFFFF_FFFF {
                    result.append(b)
                }
            }
            ptr = cur.pointee.ifa_next
        }
        return result
    }
}