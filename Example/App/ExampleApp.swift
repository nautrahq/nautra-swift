// SPDX-License-Identifier: Apache-2.0
import NautraKit
import SwiftUI

/// Talks to a program in a box. The image is the one the tests use: `/bin/probe hello | upper | count | exit N`.
@main struct ExampleApp: App { var body: some Scene { WindowGroup { ContentView() } } }

struct ContentView: View {
    @State private var command = "/bin/probe upper"
    @State private var line = ""
    @State private var text = ""
    @State private var process: NautraBox.Process?

    var body: some View {
        NavigationStack {
            List {
                Section("Program") {
                    TextField("Command", text: $command).font(.body.monospaced()).autocorrectionDisabled().textInputAutocapitalization(.never)
                    if let process { Button("Stop", role: .destructive) { process.terminate() } } else { Button("Run") { Task { await run() } } }
                }
                if let process {
                    Section("Input") {
                        TextField("A line", text: $line).onSubmit { process.write(Data((line + "\n").utf8)); line = "" }
                        Button("End of input") { process.closeInput() }
                    }
                }
                Section("Output") { Text(text).font(.caption.monospaced()) }
            }.navigationTitle("NautraKit").task { await Scenario.run() }
        }
    }

    private func run() async {
        text = ""
        let start = Date.now
        do {
            let box = NautraBox(image: .init(layer: Bundle.main.url(forResource: "probe", withExtension: "tar")!), environment: ["WHO": "the box"])
            let p = try box.start(command.split(separator: " ").map(String.init))
            process = p
            for await piece in p.output {
                switch piece { case .standardOutput(let d), .standardError(let d): text += String(decoding: d, as: UTF8.self) }
            }
            text += "\nexit \(try await p.exitCode) after \(String(format: "%.2f", Date.now.timeIntervalSince(start))) s"
        } catch { text += "\n\(error)" }
        process = nil
    }
}
