// SPDX-License-Identifier: Apache-2.0
import Foundation
import Network

/// Where an allowed name may lead. A name is somebody else's to point, so it is held to the public internet:
/// it leads neither to this device nor to the network around it, unless the app wrote the address itself.
enum Addresses {
    /// The same list as NOT_PUBLIC in Nautra's src/grants.almd.
    private static let notPublic: [(net: [UInt8], bits: Int)] = [
        "0.0.0.0/8", "10.0.0.0/8", "100.64.0.0/10", "127.0.0.0/8", "169.254.0.0/16", "172.16.0.0/12", "192.0.0.0/24", "192.0.2.0/24",
        "192.88.99.0/24", "192.168.0.0/16", "198.18.0.0/15", "198.51.100.0/24", "203.0.113.0/24", "224.0.0.0/4", "240.0.0.0/4",
        "::/3", "4000::/2", "8000::/1", "2001::/23", "2001:db8::/32", "2002::/16", "3fff::/20",
    ].map { range in
        let parts = range.split(separator: "/")
        return (bytes(parse(String(parts[0]))!), Int(parts[1])!)
    }
    /// 64:ff9b::/96. On a mobile network of IPv6 alone (NAT64) every IPv4 host has an address in it, which ends with its own.
    /// Nautra refuses these whole; a phone that did would reach little there, so here the IPv4 address decides.
    private static let translated: [UInt8] = [0, 0x64, 0xff, 0x9b, 0, 0, 0, 0, 0, 0, 0, 0]

    static func isPublic(_ address: any IPAddress) -> Bool { isPublic(bytes(address)) }

    private static func isPublic(_ a: [UInt8]) -> Bool {
        if a.count == 16, a.starts(with: translated) { return isPublic(Array(a.suffix(4))) }
        return !notPublic.contains { net, bits in
            net.count == a.count && (0..<bits).allSatisfy { (net[$0 / 8] ^ a[$0 / 8]) & (0x80 >> ($0 % 8)) == 0 }
        }
    }

    private static func bytes(_ address: any IPAddress) -> [UInt8] { Array(address.rawValue) }

    /// An address as it is written, or nil for a name.
    static func parse(_ text: String) -> (any IPAddress)? { IPv4Address(text) ?? IPv6Address(text) }

    /// What the device's resolver says of a name, the best first.
    static func resolve(_ name: String) async -> [any IPAddress] {
        await withCheckedContinuation { k in
            DispatchQueue.global().async { k.resume(returning: lookUp(name)) }
        }
    }

    private static func lookUp(_ name: String) -> [any IPAddress] {
        var hints = addrinfo(), list: UnsafeMutablePointer<addrinfo>?
        (hints.ai_family, hints.ai_socktype, hints.ai_flags) = (AF_UNSPEC, SOCK_STREAM, AI_ADDRCONFIG)
        guard getaddrinfo(name, nil, &hints, &list) == 0 else { return [] }
        defer { freeaddrinfo(list) }
        return sequence(first: list, next: { $0?.pointee.ai_next }).compactMap { entry -> (any IPAddress)? in
            guard let entry, let address = entry.pointee.ai_addr else { return nil }
            switch entry.pointee.ai_family {
            case AF_INET: return address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin_addr) { IPv4Address(Data($0)) } }
            case AF_INET6: return address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin6_addr) { IPv6Address(Data($0)) } }
            default: return nil
            }
        }
    }
}
