// SPDX-License-Identifier: Apache-2.0
import Foundation
import Network
import WebKit

/// Joins the box's connections to the network, to the allowed endpoints only.
/// The page calls it with {op: open | send | recv | close, ...} and is given the answer.
@MainActor final class Wire: NSObject, WKScriptMessageHandlerWithReply {
    private static let mostRead = 256 * 1024, openSeconds = 20
    private let allowed: Set<NautraBox.Network.Endpoint>
    private var open: [Int: NWConnection] = [:]
    private var next = 1
    init(allowed: Set<NautraBox.Network.Endpoint>) { self.allowed = allowed }

    func closeAll() { open.values.forEach { $0.cancel() }; open = [:] }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard let a = message.body as? [String: Any], let op = a["op"] as? String else { return (nil, "not a request") }
        let id = a["id"] as? Int ?? 0
        switch op {
        case "open":
            guard let name = a["name"] as? String, let port = (a["port"] as? Int).flatMap(UInt16.init(exactly:)), let endpoint = allowed.first(where: { $0.host == name.lowercased() && $0.port == port }), let to = NWEndpoint.Port(rawValue: port) else { return (nil, "not allowed") }
            // Notices a peer that is gone without a word, as after the app was stopped for a while.
            let tcp = NWProtocolTCP.Options()
            (tcp.enableKeepalive, tcp.keepaliveIdle, tcp.keepaliveInterval, tcp.keepaliveCount) = (true, 15, 5, 3)
            let link = NWConnection(host: .init(endpoint.address ?? endpoint.host), port: to, using: NWParameters(tls: nil, tcp: tcp))
            guard await ready(link) else { link.cancel(); return (nil, "no connection") }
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

    private func ready(_ link: NWConnection) async -> Bool {
        let (states, feed) = AsyncStream<Bool>.makeStream()
        link.stateUpdateHandler = { state in
            switch state {
            case .ready: feed.yield(true)
            case .failed, .cancelled, .waiting: feed.yield(false)
            default: break
            }
        }
        link.start(queue: .main)
        let limit = Task { try await Task.sleep(for: .seconds(Self.openSeconds)); feed.yield(false) }
        defer { limit.cancel(); link.stateUpdateHandler = nil }
        for await isReady in states { return isReady }
        return false
    }
}
