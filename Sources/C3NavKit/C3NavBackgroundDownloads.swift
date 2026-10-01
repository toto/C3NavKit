import Foundation
import OSLog
#if os(iOS) && !targetEnvironment(macCatalyst)
import BackgroundTasks
#endif

/// Keeps offline downloads (see ``OfflineMap``) running when the app goes to the
/// background on iOS, with a system Live Activity showing their progress.
///
/// Downloads run as iOS 26 continued processing tasks. The Live Activity belongs to the
/// system: no ActivityKit, widget extension or `NSSupportsLiveActivities` needed. People
/// can stop it there; what's downloaded is kept, and the next download resumes.
///
/// To use it:
/// 1. Add `<prefix>.*` to `BGTaskSchedulerPermittedIdentifiers` in your Info.plist, where
///    the prefix starts with your bundle ID, e.g. `com.example.app.offline.*`, and
///    `processing` to `UIBackgroundModes`.
/// 2. Call ``register(identifierPrefix:)`` with that prefix, e.g. in your `App`'s `init`.
///
/// Without it, downloads still work, but pause while the app is in the background and
/// resume when it's next started. On macOS, Mac Catalyst (which has no continued processing
/// tasks) and visionOS, this does nothing. The Simulator
/// doesn't run background tasks; try it on a device.
@MainActor
public enum C3NavBackgroundDownloads {
    private static var identifierPrefix: String?
    private static let logger = Logger(subsystem: "C3NavKit", category: "BackgroundDownloads")
    private static var activities: [String: Activity] = [:]

    /// Enables background downloads with task identifiers starting with `identifierPrefix`.
    /// Call it before starting downloads, e.g. in your `App`'s `init`.
    public static func register(identifierPrefix: String) {
        self.identifierPrefix = identifierPrefix
    }

    /// A download running as a background task.
    @MainActor
    public final class Activity {
        fileprivate let identifier: String
        fileprivate let onExpiration: () -> Void
        fileprivate var progress: (finished: Int, total: Int) = (0, 0)
        fileprivate var isFinished = false
        #if os(iOS) && !targetEnvironment(macCatalyst)
        fileprivate var task: BGContinuedProcessingTask?
        #endif

        fileprivate init(identifier: String, onExpiration: @escaping () -> Void) {
            self.identifier = identifier
            self.onExpiration = onExpiration
        }

        func update(finished: Int, total: Int) {
            progress = (finished, total)
            #if os(iOS) && !targetEnvironment(macCatalyst)
            task?.progress.totalUnitCount = Int64(total)
            task?.progress.completedUnitCount = Int64(finished)
            #endif
        }

        func finish(success: Bool) {
            isFinished = true
            activities[identifier] = nil
            #if os(iOS) && !targetEnvironment(macCatalyst)
            task?.setTaskCompleted(success: success)
            task = nil
            #endif
        }
    }

    /// Asks the system to run a download as a background task. `nil` if not registered
    /// or not possible; the download then runs while the app is in the foreground.
    static func begin(title: String, subtitle: String, onExpiration: @escaping () -> Void) -> Activity? {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        guard let identifierPrefix else { return nil }
        let identifier = "\(identifierPrefix).\(UUID().uuidString)"
        let activity = Activity(identifier: identifier, onExpiration: onExpiration)
        // One handler per unique identifier, registered right before submitting: the system
        // doesn't route tasks to a single wildcard handler.
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            MainActor.assumeIsolated {
                guard let task = task as? BGContinuedProcessingTask else {
                    task.setTaskCompleted(success: false)
                    return
                }
                handle(task)
            }
        }
        guard registered else {
            logger.error("Couldn't register \(identifier, privacy: .public); is \(identifierPrefix, privacy: .public).* in BGTaskSchedulerPermittedIdentifiers?")
            return nil
        }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: subtitle)
        // Don't queue: if the system can't run it now, the download just runs in the foreground.
        request.strategy = .fail
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // E.g. on the Simulator, which doesn't run background tasks.
            logger.notice("Downloading in the foreground only: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        activities[identifier] = activity
        return activity
        #else
        return nil
        #endif
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
    private static func handle(_ task: BGContinuedProcessingTask) {
        guard let activity = activities[task.identifier], !activity.isFinished else {
            task.setTaskCompleted(success: true)
            return
        }
        activity.task = task
        activity.update(finished: activity.progress.finished, total: activity.progress.total)
        task.expirationHandler = { [weak activity] in
            Task { @MainActor in
                activity?.onExpiration()
            }
        }
    }
    #endif
}
