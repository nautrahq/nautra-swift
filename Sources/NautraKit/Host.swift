// SPDX-License-Identifier: Apache-2.0
import WebKit
#if canImport(UIKit)
import UIKit

extension WKWebView {
    /// Behind everything in the app's window, where WebKit keeps it running and nobody sees it.
    func attach() throws {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.flatMap(\.windows).first else { throw NautraError.noWindow }
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        window.insertSubview(self, at: 0)
    }
    func detach() { removeFromSuperview() }
}

/// While a process runs, asks the system for the time it gives an app that leaves the screen (about 30 seconds),
/// and notices when the app was stopped all the same.
@MainActor final class Presence {
    private static let beat = Duration.seconds(1), late = Duration.seconds(3)
    private var watching: [any NSObjectProtocol] = []
    private var time = UIBackgroundTaskIdentifier.invalid
    private var pulse: Task<Void, Never>?

    init(stopped: @escaping @MainActor (Duration) -> Void) {
        let center = NotificationCenter.default
        watching = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.ask() } },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.giveBack() } },
        ]
        pulse = Task {
            var last = ContinuousClock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.beat)
                let gap = last.duration(to: .now)
                if gap > Self.late, !Task.isCancelled { stopped(gap) }
                last = .now
            }
        }
    }
    func end() {
        pulse?.cancel()
        watching.forEach(NotificationCenter.default.removeObserver)
        watching = []
        giveBack()
    }
    private func ask() {
        guard time == .invalid else { return }
        time = UIApplication.shared.beginBackgroundTask(withName: "NautraKit") { [weak self] in MainActor.assumeIsolated { self?.giveBack() } }
    }
    private func giveBack() {
        if time != .invalid { UIApplication.shared.endBackgroundTask(time) }
        time = .invalid
    }
}
#else
extension WKWebView {
    /// macOS runs a view that is in no window.
    func attach() throws {}
    func detach() {}
}

/// An app on macOS keeps running behind others.
@MainActor final class Presence {
    init(stopped: @escaping @MainActor (Duration) -> Void) {}
    func end() {}
}
#endif
