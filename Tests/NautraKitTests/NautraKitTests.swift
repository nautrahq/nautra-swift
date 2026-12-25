// SPDX-License-Identifier: Apache-2.0
import Foundation
import Network
import Testing
@testable import NautraKit

@MainActor @Suite(.serialized) struct NautraKitTests {
    /// SwiftPM and Xcode put the fixture in different places.
    let image: NautraBox.Image = {
        let bundles = Bundle.allBundles.flatMap { b in [b] + (b.urls(forResourcesWithExtension: "bundle", subdirectory: nil) ?? []).compactMap(Bundle.init) }
        let found = bundles.lazy.compactMap { $0.url(forResource: "probe", withExtension: "tar") ?? $0.url(forResource: "probe", withExtension: "tar", subdirectory: "Fixtures") }.first
        return .init(layer: found ?? URL(filePath: "/probe.tar"))
    }()

    @Test func runsAProgramWithItsEnvironment() async throws {
        let r = try await NautraBox(image: image, environment: ["WHO": "nautra"]).run(["/bin/probe", "hello"])
        #expect(r.text == "hello from nautra\n")
        #expect(r.exitCode == 0)
    }

    @Test func givesTheExitCodeAndStandardError() async throws {
        let r = try await NautraBox(image: image).run(["/bin/probe", "exit", "7"])
        #expect(r.exitCode == 7)
        #expect(r.standardOutput.isEmpty)
        #expect(String(decoding: r.standardError, as: UTF8.self) == "leaving\n")
    }

    @Test func talksWhileItRuns() async throws {
        let p = try NautraBox(image: image).start(["/bin/probe", "upper"])
        var output = p.output.makeAsyncIterator()
        p.write(Data("one\n".utf8)) // before the program is up
        #expect(await output.next() == .standardOutput(Data("ONE\n".utf8)))
        p.write(Data("two\n".utf8))
        #expect(await output.next() == .standardOutput(Data("TWO\n".utf8)))
        p.closeInput()
        #expect(try await p.exitCode == 0)
        #expect(await output.next() == nil)
    }

    @Test func takesALargeInputWhole() async throws {
        let r = try await NautraBox(image: image).run(["/bin/probe", "count"], input: Data(repeating: 65, count: 3_000_001))
        #expect(r.text == "3000001\n")
    }

    @Test func keepsItsStorageAndLeavesOutWhatIsExcluded() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let box = NautraBox(image: image, storage: .init(directory: directory, guestPath: "/data", excluding: ["passing"]))
        #expect(try await box.run(["/bin/probe", "put", "still here"]).exitCode == 0)
        #expect(try String(contentsOf: directory.appending(path: "sub/kept"), encoding: .utf8) == "still here")
        #expect(try FileManager.default.subpathsOfDirectory(atPath: directory.path).sorted() == ["sub", "sub/kept"])
        #expect(try await box.run(["/bin/probe", "get"]).text == "still here\n")
    }

    @Test func withoutStorageNothingIsKept() async throws {
        let box = NautraBox(image: image)
        #expect(try await box.run(["/bin/probe", "put", "x"]).exitCode == 0)
        #expect(try await box.run(["/bin/probe", "get"]).exitCode == 1)
    }

    @Test func storageNeverLeavesItsDirectory() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let store = Store(storage: .init(directory: directory.appending(path: "in"), guestPath: "/data"))
        try store.write("../out", Data("x".utf8))
        try store.write("a/../../out", Data("x".utf8))
        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: "out").path))
        try? FileManager.default.removeItem(at: directory)
    }

    @Test func storageSaysWhenItFails() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = Store(storage: .init(directory: directory, guestPath: "/data"))
        try store.write("a/b", Data("x".utf8))
        #expect(throws: (any Error).self) { try store.write("a/b/c", Data("x".utf8)) } // a/b is a file
        try store.remove("a")
        try store.remove("a") // what is gone may go again
        #expect(store.load().isEmpty)
    }

    @Test func reachesOnlyWhatItIsAllowed() async throws {
        let (listener, port) = try await answerer()
        defer { listener.cancel() }
        let allowed = NautraBox(image: image, network: .init([.init(host: "pong.example", port: port, address: "127.0.0.1")]))
        #expect(try await allowed.run(["/bin/probe", "dial", "pong.example:\(port)"]).text == "pong\n")
        // the right host at another port
        var refused: [NautraBox.Refusal] = []
        let other = port == 9 ? 10 : 9
        let q = try allowed.start(["/bin/probe", "dial", "pong.example:\(other)"])
        q.onRefusal = { refused.append($0) }
        #expect(try await q.exitCode == 1)
        #expect(refused == [.init(kind: .port, host: "pong.example", port: other)])
        // no network at all
        let p = try NautraBox(image: image).start(["/bin/probe", "dial", "example.com:443"])
        p.onRefusal = { refused.append($0) }
        #expect(try await p.exitCode == 1)
        #expect(refused.contains { $0.kind == .name && $0.host.hasPrefix("example.com") })
    }

    @Test func anAllowedNameDoesNotLeadToThisDevice() async throws {
        let (listener, port) = try await answerer()
        defer { listener.cancel() }
        let wire = Wire(allowed: [])
        var refused: [NautraBox.Refusal] = []
        wire.onRefusal = { refused.append($0) }
        #expect(await wire.connect(to: .init(host: "localhost", port: port)) == nil)
        #expect(refused.count == 1)
        #expect(refused.first?.kind == .address && refused.first?.host == "localhost" && ["127.0.0.1", "::1"].contains(refused.first?.address))
        // unless the address is written out
        for endpoint in [NautraBox.Network.Endpoint(host: "localhost", port: port, address: "127.0.0.1"), .init(host: "127.0.0.1", port: port)] {
            let link = await wire.connect(to: endpoint)
            #expect(link != nil)
            link?.cancel()
        }
        #expect(refused.count == 1)
        wire.closeAll()
        #expect(await wire.connect(to: .init(host: "127.0.0.1", port: port)) == nil)
    }

    @Test func knowsWhichAddressesArePublic() throws {
        for a in ["1.1.1.1", "8.8.8.8", "172.32.0.1", "100.128.0.1", "2606:4700:4700::1111", "64:ff9b::808:808"] { #expect(Addresses.isPublic(try #require(Addresses.parse(a))), "\(a)") }
        for a in ["127.0.0.1", "10.1.2.3", "172.31.0.1", "192.168.1.1", "169.254.169.254", "100.64.0.1", "0.0.0.0", "255.255.255.255",
                  "::1", "::", "::ffff:127.0.0.1", "fe80::1", "fd00:ec2::254", "ff02::1", "2002:7f00:1::", "64:ff9b::7f00:1", "64:ff9b::a9fe:a9fe", "64:ff9b:1::808:808"] {
            #expect(!Addresses.isPublic(try #require(Addresses.parse(a))), "\(a)")
        }
        #expect(Addresses.parse("example.com") == nil)
    }

    @Test func canBeEndedAndRunsSeveralAtOnce() async throws {
        let box = NautraBox(image: image, environment: ["WHO": "x"])
        let waiting = try box.start(["/bin/probe", "wait"])
        async let a = box.run(["/bin/probe", "hello"])
        async let b = box.run(["/bin/probe", "exit", "3"])
        #expect(try await a.exitCode == 0)
        #expect(try await b.exitCode == 3)
        #expect(waiting.isRunning)
        waiting.terminate()
        await #expect(throws: NautraError.terminated) { try await waiting.exitCode }
    }

    @Test func saysWhatIsMissing() async throws {
        let nowhere = URL(filePath: "/nowhere.tar")
        #expect(throws: NautraError.unreadableLayer(nowhere)) { try NautraBox(image: .init(layer: nowhere)).start(["/x"]) }
        #expect(throws: NautraError.noProgram) { try NautraBox(image: image).start([]) }
        #expect(try await NautraBox(image: image).run(["/bin/none"]).exitCode == 127)
    }

    /// A server on this machine that answers each line with "pong".
    private func answerer() async throws -> (NWListener, UInt16) {
        let listener = try NWListener(using: .tcp)
        listener.newConnectionHandler = { c in
            c.start(queue: .main)
            c.receive(minimumIncompleteLength: 1, maximumLength: 100) { _, _, _, _ in c.send(content: Data("pong\n".utf8), completion: .contentProcessed { _ in }) }
        }
        let (ports, feed) = AsyncStream<UInt16>.makeStream()
        listener.stateUpdateHandler = { if case .ready = $0, let p = listener.port { feed.yield(p.rawValue) } }
        listener.start(queue: .main)
        for await port in ports { return (listener, port) }
        throw NautraError.failed("no port")
    }
}
