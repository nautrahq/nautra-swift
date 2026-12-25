// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Runs Linux programs (arm64) inside the app, with exactly what it is given: an image, the hosts it may
/// reach, one directory that outlives it, and an amount of memory. Nothing else of the device is visible to it.
///
/// ```swift
/// let box = NautraBox(image: .init(layer: tar), network: .hosts(["api.example.com"]))
/// let result = try await box.run(["/bin/hello"])
/// ```
///
/// Each process runs in a web view of its own, because WebKit is where an app may run code compiled on the
/// device. It goes on for about half a minute after the app leaves the screen, and longer under ``BackgroundWork``.
@MainActor public final class NautraBox {
    public let image: Image
    public let environment: [String: String]
    public let network: Network
    public let storage: Storage?
    /// The most memory the programs in the box may use between them, in MiB. It is taken as it is used; the process adds some 40 MiB, and more for a large program, whose translated code is kept.
    public let memoryMiB: Int

    public init(image: Image, environment: [String: String] = ["PATH": "/usr/bin:/bin"], network: Network = .none, storage: Storage? = nil, memoryMiB: Int = 256) {
        (self.image, self.environment, self.network, self.storage, self.memoryMiB) = (image, environment, network, storage, memoryMiB)
    }

    /// Starts a program and returns at once. Its input stays open until ``Process/closeInput()``.
    public func start(_ arguments: [String]) throws -> Process {
        guard !arguments.isEmpty else { throw NautraError.noProgram }
        return try Process(box: self, arguments: arguments)
    }

    /// Runs a program to its end and collects what it wrote.
    public func run(_ arguments: [String], input: Data = Data()) async throws -> Result {
        let process = try start(arguments)
        return try await withTaskCancellationHandler {
            if !input.isEmpty { process.write(input) }
            process.closeInput()
            var result = Result(exitCode: 0, standardOutput: Data(), standardError: Data())
            for await piece in process.output {
                switch piece {
                case .standardOutput(let d): result.standardOutput.append(d)
                case .standardError(let d): result.standardError.append(d)
                }
            }
            result.exitCode = try await process.exitCode
            return result
        } onCancel: { Task { @MainActor in process.terminate() } }
    }

    public struct Result: Sendable {
        public var exitCode: Int
        public var standardOutput: Data
        public var standardError: Data
        public var text: String { String(decoding: standardOutput, as: UTF8.self) }
    }

    /// The file system a box starts from: uncompressed tar layers, the lowest first. They stay on the device
    /// as they are and are read where needed, so a large layer costs no memory.
    public struct Image: Sendable {
        public var layers: [URL]
        public init(layers: [URL]) { self.layers = layers }
        public init(layer: URL) { layers = [layer] }
    }

    /// Whom the programs may talk to. Connections are passed on as they are: what is encrypted in the box stays so.
    public struct Network: Sendable, Equatable {
        public struct Endpoint: Sendable, Hashable {
            public var host: String
            public var port: UInt16
            /// Where the name leads, if not to what the device's own resolver says. Only an address written here, or as
            /// the host, may be of this device or of a network that is not public; a name that leads there is refused.
            public var address: String?
            public init(host: String, port: UInt16 = 443, address: String? = nil) { (self.host, self.port, self.address) = (host.lowercased(), port, address) }
        }
        public var endpoints: Set<Endpoint>
        public init(_ endpoints: Set<Endpoint>) { self.endpoints = endpoints }
        public static let none = Network([])
        public static func hosts(_ names: [String], port: UInt16 = 443) -> Network { Network(Set(names.map { Endpoint(host: $0, port: port) })) }
    }

    /// A directory in the box that is kept in the app's own files.
    public struct Storage: Sendable {
        public var directory: URL
        public var guestPath: String
        /// Paths under `guestPath` that are never written to the device.
        public var excluding: [String]
        /// Files handed over as soon as they change, rather than a moment later.
        public var immediately: [String]
        /// Keep the files out of backups.
        public var excludedFromBackup: Bool
        #if os(iOS)
        public var protection: Data.WritingOptions = .completeFileProtection
        #endif
        public init(directory: URL, guestPath: String, excluding: [String] = [], immediately: [String] = [], excludedFromBackup: Bool = true) {
            (self.directory, self.guestPath, self.excluding, self.immediately, self.excludedFromBackup) = (directory, guestPath, excluding, immediately, excludedFromBackup)
        }
    }

    public enum Output: Sendable, Equatable { case standardOutput(Data), standardError(Data) }

    /// Something a program tried and was not allowed to do.
    public struct Refusal: Sendable, Equatable {
        public enum Kind: String, Sendable {
            /// No endpoint has this name.
            case name
            /// The name is allowed, at other ports.
            case port
            /// The name is allowed, and leads to this device or to a network that is not public.
            case address
            /// A connection to an address no allowed name stands for.
            case connection
            /// A datagram to such an address.
            case datagram
        }
        public var kind: Kind
        public var host: String
        public var port: Int
        /// Where the name led, if that is why.
        public var address: String?
    }
}

public enum NautraError: Error, Equatable, Sendable {
    case noProgram
    /// A layer of the image is not there, or cannot be read.
    case unreadableLayer(URL)
    /// The app has no window yet. WebKit suspends a view that is in none.
    case noWindow
    /// This version of WebKit lacks what the kernel needs.
    case unsupported
    case terminated
    /// The system ended the process, usually for want of memory.
    case endedBySystem
    /// Something could not be kept in the storage.
    case storage(String)
    case failed(String)
}
