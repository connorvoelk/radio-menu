import AppKit
import Sparkle

/// Keeps Radio Menu up to date from its GitHub releases, using Sparkle.
///
/// Each release publishes an appcast (a small feed naming the new version and its zip), and the zip is
/// signed with the project's update key. Sparkle only installs an update whose signature matches the
/// public key in this app's Info.plist (SUPublicEDKey), so only builds made by the release workflow
/// can update the app.
final class Updates: NSObject, ObservableObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    /// A version a scheduled check found while you were busy. It waits in the menu-bar menu
    /// instead of putting a window in front of whatever you're doing.
    @Published private(set) var waiting: String?

    /// False when running outside an app bundle (`swift run`) or in a build without an update key.
    let isAvailable: Bool
    private var controller: SPUStandardUpdaterController!

    override init() {
        let info = Bundle.main.infoDictionary ?? [:]
        isAvailable = Bundle.main.bundleURL.pathExtension == "app"
            && !((info["SUPublicEDKey"] as? String) ?? "").isEmpty
            && !((info["SUFeedURL"] as? String) ?? "").isEmpty
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
    }

    /// Starts checking on Sparkle's schedule (once a day).
    func start() {
        guard isAvailable else { return }
        do {
            try controller.updater.start()
        } catch {
            log("updates: \(error.localizedDescription)")
        }
    }

    /// Test hook: checks in the background, downloads, verifies and installs any update without
    /// asking, then quits (no relaunch). Everything but the clicks of a real update.
    private var installingForTest = false
    func installForTest() {
        guard isAvailable else { log("updates: not available in this copy"); NSApp.terminate(nil); return }
        installingForTest = true
        controller.updater.automaticallyDownloadsUpdates = true
        start()
        controller.updater.checkForUpdatesInBackground()
    }

    /// Checks now and shows the result, including "you're up to date".
    func checkNow() {
        guard isAvailable else { return }
        NSApp.activate()
        controller.checkForUpdates(nil)
    }

    var automaticallyChecks: Bool {
        get { isAvailable && controller.updater.automaticallyChecksForUpdates }
        set {
            controller.updater.automaticallyChecksForUpdates = newValue
            objectWillChange.send()
        }
    }

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    // MARK: SPUUpdaterDelegate

    /// Test hook: RADIOMENU_UPDATE_FEED points the app at another appcast (a local one, say).
    /// Updates from it still need the release signature.
    func feedURLString(for updater: SPUUpdater) -> String? {
        ProcessInfo.processInfo.environment["RADIOMENU_UPDATE_FEED"]
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        log("updates: found \(item.displayVersionString)")
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        log("updates: up to date")
        if installingForTest { NSApp.terminate(nil) }
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        log("updates: \(error.localizedDescription)")
        if installingForTest { NSApp.terminate(nil) }
    }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        guard installingForTest else { return false }
        log("updates: downloaded and verified \(item.displayVersionString), installing")
        immediateInstallHandler()
        return true
    }

    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool { !installingForTest }

    // MARK: SPUStandardUserDriverDelegate

    /// Radio Menu lives in the menu bar, so a scheduled check shouldn't pop a window over other apps.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                              andInImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus // just launched: fine to show it straight away
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        if handleShowingUpdate {
            NSApp.activate()
        } else {
            waiting = update.displayVersionString
            log("update \(update.displayVersionString) waiting in the menu")
        }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        waiting = nil
    }

    func standardUserDriverWillFinishUpdateSession() {
        waiting = nil
    }
}
