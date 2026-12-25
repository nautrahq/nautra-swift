// SPDX-License-Identifier: Apache-2.0
import Foundation
import WebKit

extension NautraBox {
    /// A running program.
    @MainActor public final class Process: NSObject {
        /// What the program writes, in order. Ends when it does.
        public let output: AsyncStream<Output>
        /// Called when a program reaches for something it was not given.
        public var onRefusal: ((Refusal) -> Void)?
        /// Called when the app is back after the system had stopped it, with how long. The program went on from
        /// where it was, but whoever it was talking to may have given up on it.
        public var onInterruption: ((Duration) -> Void)?

        private let feed: AsyncStream<Output>.Continuation
        private let wire: Wire
        private let store: Store?
        private var view: WKWebView?
        private var presence: Presence?
        private var waiting: [CheckedContinuation<Int, any Error>] = []
        private var ended: Swift.Result<Int, NautraError>?
        private var kernelSaid = ""
        /// Input given before the program is up.
        private var early: [Data]? = []
        private var closed = false

        /// The program's exit status, once it has ended.
        public var exitCode: Int {
            get async throws {
                if let ended { return try ended.get() }
                return try await withCheckedThrowingContinuation { waiting.append($0) }
            }
        }
        public var isRunning: Bool { ended == nil }

        init(box: NautraBox, arguments: [String]) throws {
            let layers = try box.image.layers.map { url in
                guard let file = try? FileHandle(forReadingFrom: url), let size = try? file.seekToEnd() else { throw NautraError.unreadableLayer(url) }
                return Layer(file: file, size: size)
            }
            (output, feed) = AsyncStream.makeStream()
            wire = Wire(allowed: box.network.endpoints)
            store = box.storage.map(Store.init)
            super.init()
            wire.onRefusal = { [weak self] in self?.onRefusal?($0) }

            var config: [String: Any] = [
                "arguments": arguments, "environment": box.environment.map { "\($0.key)=\($0.value)" }.sorted(),
                "names": Set(box.network.endpoints.map(\.host)).sorted(), "memoryMiB": box.memoryMiB, "layers": layers.map(\.size),
            ]
            if let store { config["storage"] = ["guest": store.storage.guestPath, "files": store.load(), "immediately": store.storage.immediately] }
            let setup = WKWebViewConfiguration()
            setup.websiteDataStore = .nonPersistent()
            // By default WebKit stops a view nobody sees about a second after the app leaves the screen.
            setup.preferences.inactiveSchedulingPolicy = .none
            setup.userContentController.add(Ear(self), name: "box")
            setup.userContentController.addScriptMessageHandler(wire, contentWorld: .page, name: "wire")
            setup.setURLSchemeHandler(Files(config: try JSONSerialization.data(withJSONObject: config), layers: layers), forURLScheme: Files.scheme)
            let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 2, height: 2), configuration: setup)
            view.navigationDelegate = self
            try view.attach()
            self.view = view
            presence = Presence { [weak self] stopped in self?.onInterruption?(stopped) }
            view.load(URLRequest(url: Files.page))
        }

        public func write(_ data: Data) {
            guard ended == nil, !closed else { return }
            if early != nil { early?.append(data) } else { call("give(data)", ["data": data.base64EncodedString()]) }
        }

        /// Tells the program that no more input comes.
        public func closeInput() {
            guard ended == nil, !closed else { return }
            closed = true
            if early == nil { call("finish()") }
        }

        /// Ends the program now. What it had not yet written to its storage is lost.
        public func terminate() { end(.failure(.terminated)) }

        private func call(_ script: String, _ arguments: [String: Any] = [:]) {
            view?.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page)
        }

        private func end(_ result: Swift.Result<Int, NautraError>) {
            guard ended == nil else { return }
            ended = result
            wire.closeAll()
            presence?.end()
            view?.navigationDelegate = nil
            view?.configuration.userContentController.removeAllScriptMessageHandlers()
            view?.stopLoading()
            view?.detach()
            view = nil
            feed.finish()
            waiting.forEach { $0.resume(with: result.mapError { $0 }) }
            waiting = []
        }

        private func keep(_ change: (Store) throws -> Void) {
            do { if let store { try change(store) } } catch { end(.failure(.storage(error.localizedDescription))) }
        }

        fileprivate func heard(_ m: [String: Any]) {
            let path = m["path"] as? String ?? "", data = (m["data"] as? String).flatMap { Data(base64Encoded: $0) }
            switch m["t"] as? String {
            case "up":
                let held = early ?? []
                early = nil
                for d in held { call("give(data)", ["data": d.base64EncodedString()]) }
                if closed { call("finish()") }
            case "output": if let data { feed.yield(m["fd"] as? Int == 2 ? .standardError(data) : .standardOutput(data)) }
            case "file": if let data { keep { try $0.write(path, data) } }
            case "directory": keep { try $0.write(path, nil) }
            case "gone": keep { try $0.remove(path) }
            case "refused": if let kind = (m["kind"] as? String).flatMap(Refusal.Kind.init) { onRefusal?(Refusal(kind: kind, host: m["name"] as? String ?? "", port: m["port"] as? Int ?? 0)) }
            case "kernel": kernelSaid += (m["text"] as? String ?? "") + "\n"
            case "unsupported": end(.failure(.unsupported))
            case "exit": end(kernelSaid.isEmpty ? .success(m["code"] as? Int ?? -1) : .failure(.failed(kernelSaid.trimmingCharacters(in: .newlines))))
            case "fail": end(.failure(.failed(m["why"] as? String ?? "")))
            default: break
            }
        }
    }
}

extension NautraBox.Process: WKNavigationDelegate {
    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { end(.failure(.endedBySystem)) }
    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { end(.failure(.failed(error.localizedDescription))) }
}

/// The web view's controller holds its handlers strongly; this keeps it from holding the process.
private final class Ear: NSObject, WKScriptMessageHandler {
    weak var process: NautraBox.Process?
    init(_ process: NautraBox.Process) { self.process = process }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let body = message.body as? [String: Any] { process?.heard(body) }
    }
}
