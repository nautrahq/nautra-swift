// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Keeps a storage's files on the device.
struct Store {
    let storage: NautraBox.Storage

    /// Where a path of the box goes, or nil if it is not kept or would leave the directory.
    private func place(_ path: String) -> URL? {
        let parts = path.split(separator: "/")
        guard !parts.isEmpty, !parts.contains(".."), !parts.contains("."), !storage.excluding.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) else { return nil }
        return storage.directory.appending(path: path)
    }

    /// A nil `data` is a directory.
    func write(_ path: String, _ data: Data?) throws {
        guard let url = place(path) else { return }
        try FileManager.default.createDirectory(at: data == nil ? url : url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS)
        try data?.write(to: url, options: [.atomic, storage.protection])
        #else
        try data?.write(to: url, options: .atomic)
        #endif
        guard storage.excludedFromBackup else { return }
        var root = storage.directory, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
    }

    func remove(_ path: String) throws {
        guard let url = place(path) else { return }
        do { try FileManager.default.removeItem(at: url) } catch CocoaError.fileNoSuchFile {}
    }

    func load() -> [String: Any] {
        var all: [String: Any] = [:]
        for path in (try? FileManager.default.subpathsOfDirectory(atPath: storage.directory.path)) ?? [] {
            guard let url = place(path), let kind = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey]) else { continue }
            if kind.isDirectory == true { all[path] = NSNull() }
            else if kind.isRegularFile == true, let data = try? Data(contentsOf: url) { all[path] = data.base64EncodedString() }
        }
        return all
    }
}
