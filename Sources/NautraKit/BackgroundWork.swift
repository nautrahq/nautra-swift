// SPDX-License-Identifier: Apache-2.0
#if os(iOS)
import BackgroundTasks

/// Something a person asked for that should go on after they leave the app, for longer than the half minute every
/// process gets. The system shows it with its title and progress, and the person can end it there.
///
/// The app's Info.plist must list `$(PRODUCT_BUNDLE_IDENTIFIER).box.*` under `BGTaskSchedulerPermittedIdentifiers`.
/// Begin it in answer to something the person did, with the app on the screen, and end it when the work is done.
@MainActor public final class BackgroundWork {
    private static let units: Int64 = 1000
    private var task: BGContinuedProcessingTask?
    private var subtitle: String
    private let title: String
    private var done = false
    private var onEnd: (() -> Void)?

    /// - Parameter onEnd: the system or the person ended it early. What it covered will soon be stopped.
    public init(title: String, subtitle: String, onEnd: (() -> Void)? = nil) throws {
        (self.title, self.subtitle, self.onEnd) = (title, subtitle, onEnd)
        let identifier = "\(Bundle.main.bundleIdentifier ?? "").box.\(UUID().uuidString)"
        let known = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            nonisolated(unsafe) let task = task
            MainActor.assumeIsolated { self.started(task as? BGContinuedProcessingTask) }
        }
        guard known else { throw NautraError.failed("\(identifier) is not among the app's BGTaskSchedulerPermittedIdentifiers") }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: subtitle)
        request.strategy = .fail
        try BGTaskScheduler.shared.submit(request)
    }

    /// Says what is going on now.
    public func update(subtitle: String) {
        self.subtitle = subtitle
        task?.updateTitle(title, subtitle: subtitle)
        advance()
    }

    /// Shows that the work moves on. The system ends work that seems stuck, so call it as things happen. How much is
    /// left is not known, so each step covers a part of the rest and the bar never fills before the end.
    public func advance() {
        guard let progress = task?.progress else { return }
        progress.completedUnitCount += max(1, (Self.units - 1 - progress.completedUnitCount) / 12)
        if progress.completedUnitCount >= Self.units { progress.completedUnitCount = Self.units - 1 }
    }

    public func end(success: Bool = true) {
        guard !done else { return }
        done = true
        onEnd = nil
        finish(success)
    }

    private func finish(_ success: Bool) {
        if success { task?.progress.completedUnitCount = Self.units }
        task?.setTaskCompleted(success: success)
        task = nil
    }

    private func started(_ task: BGContinuedProcessingTask?) {
        self.task = task
        guard !done else { return finish(true) }
        task?.progress.totalUnitCount = Self.units
        task?.updateTitle(title, subtitle: subtitle)
        task?.expirationHandler = {
            Task { @MainActor in
                guard !self.done else { return }
                self.done = true
                self.onEnd?()
                self.onEnd = nil
                self.finish(false)
            }
        }
    }
}
#endif
