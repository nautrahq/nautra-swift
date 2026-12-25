// SPDX-License-Identifier: Apache-2.0
import Foundation
import Network
import WebKit

/// Joins the box's connections to the network, to the allowed endpoints only.
/// The page calls it with {op: open | send | recv | close, ...} and is given the answer.
@MainActor final class Wire: NSObject, WKScriptMessageHandlerWithReply {
    /// An address that does not answer is given up sooner while there is another to try.
    private static let mostRead = 256 * 1024, openSeconds = 20, nextSeconds = 3
    private let allowed: Set<NautraBox.Network.Endpoint>
    private var open: [Int: NWConnection] = [:]
    private var next = 1
    private var isOver = false
    var onRefusal: ((NautraBox.Refusal) -> Void)?
    init(allowed: Set<NautraBox.Network.Endpoint>) { self.allowed = allowed }

    func closeAll() { isOver = true; open.values.forEach { $0.cancel() }; open = [:] }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard let a = message.body as? [String: Any], let op = a["op"] as? String else { return (nil, "not a request") }
        let id = a["id"] as? Int ?? 0
        switch op {
        case "open":
            guard let name = a["name"] as? String, let port = (a["port"] as? Int).flatMap(UInt16.init(exactly:)), !name.isEmpty else { return (nil, "not a request") }
            guard let endpoint = allowed.first(where: { $0.host == name.lowercased() && $0.port == port }) else {
                onRefusal?(.init(kind: .port, host: name.lowercased(), port: Int(port)))
                return (nil, "not allowed")
            }
            guard let link = await connect(to: endpoint) else { return (nil, "no connection") }
            let id = next
            next += 1
            open[id] = link
            return (id, nil)
        case "send":
            guard let link = open[id], let data = (a["data"] as? String).flatMap({ Data(base64Encoded: $0) }) else { return (nil, "closed") }
            let error: NWError? = await withCheckedContinuation { k in link.send(content: data, completion: .contentProcessed { k.resume(returning: $0) }) }
            return error == nil ? (true, nil) : (nil, "not sent")
        case "recv":
            guard let link = open[id] else { return ("", nil) }
            let data: Data? = await withCheckedContinuation { k in link.receive(minimumIncompleteLength: 1, maximumLength: Self.mostRead) { d, _, _, _ in k.resume(returning: d) } }
            return (data?.base64EncodedString() ?? "", nil) // empty is the end
        case "close":
            open.removeValue(forKey: id)?.cancel()
            return (true, nil)
        default: return (nil, "not a request")
        }
    }

    /// Connects to an address that was checked, never to the name again: it could lead elsewhere the second time.
    func connect(to endpoint: NautraBox.Network.Endpoint) async -> NWConnection? {
        guard let port = NWEndpoint.Port(rawValue: endpoint.port) else { return nil }
        var hosts: [NWEndpoint.Host]
        if let address = endpoint.address { hosts = [.init(address)] } else if Addresses.parse(endpoint.host) != nil { hosts = [.init(endpoint.host)] } // written out, so meant
        else {
            let found = await Addresses.resolve(endpoint.host), good = found.filter(Addresses.isPublic)
            if let first = found.first, good.isEmpty { onRefusal?(.init(kind: .address, host: endpoint.host, port: Int(endpoint.port), address: "\(first)")) }
            hosts = good.compactMap { a in (a as? IPv4Address).map { .ipv4($0) } ?? (a as? IPv6Address).map { .ipv6($0) } }
        }
        // Notices a peer that is gone without a word, as after the app was stopped for a while.
        let tcp = NWProtocolTCP.Options()
        (tcp.enableKeepalive, tcp.keepaliveIdle, tcp.keepaliveInterval, tcp.keepaliveCount) = (true, 15, 5, 3)
        while !hosts.isEmpty, !isOver {
            let link = NWConnection(host: hosts.removeFirst(), port: port, using: NWParameters(tls: nil, tcp: tcp))
            if await ready(link, seconds: hosts.isEmpty ? Self.openSeconds : Self.nextSeconds), !isOver { return link }
            link.cancel()
        }
        return nil
    }

    private func ready(_ link: NWConnection, seconds: Int) async -> Bool {
        let (states, feed) = AsyncStream<Bool>.makeStream()
        link.stateUpdateHandler = { state in
            switch state {
            case .ready: feed.yield(true)
            case .failed, .cancelled, .waiting: feed.yield(false)
            default: break
            }
        }
        link.start(queue: .main)
        let limit = Task { try await Task.sleep(for: .seconds(seconds)); feed.yield(false) }
        defer { limit.cancel(); link.stateUpdateHandler = nil }
        for await isReady in states { return isReady }
        return false
    }
}
