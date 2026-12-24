// SPDX-License-Identifier: Apache-2.0
import Foundation
import WebKit

struct Layer { let file: FileHandle; let size: UInt64 }

/// Serves the page: the kit's own files, what to run, and the parts of the layers that are asked for.
final class Files: NSObject, WKURLSchemeHandler {
    static let scheme = "nautra", page = URL(string: "nautra://box/box.html")!
    private static let types = ["html": "text/html", "mjs": "text/javascript", "wasm": "application/wasm", "json": "application/json"]
    private let config: Data, layers: [Layer]
    init(config: Data, layers: [Layer]) { (self.config, self.layers) = (config, layers) }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, let data = content(url) else { return task.didFailWithError(URLError(.fileDoesNotExist)) }
        let head = ["Content-Type": Self.types[url.pathExtension] ?? "application/octet-stream", "Content-Length": "\(data.count)", "Cache-Control": "no-store"]
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: head)!)
        task.didReceive(data)
        task.didFinish()
    }
    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}

    private func content(_ url: URL) -> Data? {
        switch url.lastPathComponent {
        case "config.json": return config
        case "layer":
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func number(_ name: String) -> Int? { query.first { $0.name == name }?.value.flatMap(Int.init) }
            guard let index = number("index"), layers.indices.contains(index), let from = number("from"), from >= 0, let count = number("count"), count > 0 else { return nil }
            do { try layers[index].file.seek(toOffset: UInt64(from)); return try layers[index].file.read(upToCount: count) ?? Data() } catch { return nil }
        case let name: return Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Page").flatMap { try? Data(contentsOf: $0) }
        }
    }
}
