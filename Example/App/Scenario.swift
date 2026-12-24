// SPDX-License-Identifier: Apache-2.0
import NautraKit
import Network
import UIKit

/// Runs what `-scenario` names and writes a timeline to Documents/scenario.txt, for looking at a device from outside.
///   tick          a program that prints all the time
///   stream        the same over a connection, from a server in this app
///   use:<MiB>     a program that holds memory
@MainActor enum Scenario {
    static func run() async {
        guard let name = UserDefaults.standard.string(forKey: "scenario") else { return }
        let start = Date.now
        var log = ""
        let note: @MainActor @Sendable (String) -> Void = { s in
            log += String(format: "%7.2f  ", Date.now.timeIntervalSince(start)) + s + "\n"
            try? log.write(to: .documentsDirectory.appending(path: "scenario.txt"), atomically: true, encoding: .utf8)
        }
        for (event, say) in [UIApplication.didEnterBackgroundNotification: "== background", UIApplication.willEnterForegroundNotification: "== foreground"] {
            NotificationCenter.default.addObserver(forName: event, object: nil, queue: .main) { _ in MainActor.assumeIsolated { note(say) } }
        }
        var arguments = ["/bin/probe"] + name.split(separator: ":").map(String.init), network = NautraBox.Network.none
        var server: NWListener?
        if name == "stream" {
            let listener = try! NWListener(using: .tcp)
            listener.newConnectionHandler = { c in
                c.stateUpdateHandler = { s in MainActor.assumeIsolated { note("server: \(s)") } }
                c.start(queue: .main)
                Task { @MainActor in
                    for k in 0... {
                        try? await Task.sleep(for: .milliseconds(200))
                        let ok = await withCheckedContinuation { d in c.send(content: Data("line \(k)\n".utf8), completion: .contentProcessed { d.resume(returning: $0 == nil) }) }
                        if !ok { note("server: cannot send"); return }
                    }
                }
            }
            listener.start(queue: .main)
            while listener.port == nil || listener.port == 0 { try? await Task.sleep(for: .milliseconds(20)) }
            server = listener
            let port = listener.port!.rawValue
            network = .init([.init(host: "here.example", port: port, address: "127.0.0.1")])
            arguments.append("here.example:\(port)")
        }
        defer { server?.cancel() }
        var work: BackgroundWork?
        if UserDefaults.standard.bool(forKey: "continued") {
            do { work = try BackgroundWork(title: "NautraKit", subtitle: "Running a program") { note("work: ended by the system or the person") } } catch { note("work: \(error)") }
        }
        defer { work?.end() }
        do {
            let box = NautraBox(image: .init(layer: Bundle.main.url(forResource: "probe", withExtension: "tar")!), network: network, memoryMiB: 1000)
            let p = try box.start(arguments)
            p.onInterruption = { note("stopped for \($0)") }
            var last = Date.now, lines = 0
            for await piece in p.output {
                guard case .standardOutput(let d) = piece else { continue }
                let gap = Date.now.timeIntervalSince(last), text = String(decoding: d, as: UTF8.self).trimmingCharacters(in: .newlines)
                lines += 1
                if lines % 10 == 0 { work?.advance() }
                if lines == 1 || gap > 1 || lines % 50 == 0 || text.contains("ended") { note("\(text)\(gap > 1 && lines > 1 ? String(format: "   after %.1f s of silence", gap) : "")") }
                last = .now
            }
            note("exit \(try await p.exitCode)")
        } catch { note("error \(error)") }
    }
}
