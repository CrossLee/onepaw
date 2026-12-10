import AppKit
import CopyPathServiceKit
import CoreServices

enum ApplicationLaunchPolicy {
    static func shouldPresentMainWindow(
        isDefaultLaunch: Bool?
    ) -> Bool {
        // AppKit guarantees this launch flag. If an unusual launch environment
        // omits or corrupts it, stay background-only instead of surprising the
        // user with a window. A later explicit reopen still shows the app.
        isDefaultLaunch == true
    }
}

struct SilentServiceReopenGuard {
    private(set) var lastServiceHandledUptime: TimeInterval?
    let suppressionWindow: TimeInterval

    init(suppressionWindow: TimeInterval = 1.5) {
        self.suppressionWindow = suppressionWindow
    }

    mutating func recordServiceHandled(at uptime: TimeInterval) {
        lastServiceHandledUptime = uptime
    }

    func shouldSuppressReopen(at uptime: TimeInterval) -> Bool {
        guard let lastServiceHandledUptime else { return false }
        let elapsed = uptime - lastServiceHandledUptime
        return elapsed >= 0 && elapsed <= suppressionWindow
    }
}

@MainActor
final class MainWindowOpenRequestBroker {
    typealias Handler = () -> Void

    private var handler: Handler?
    private var hasPendingRequest = false

    func receive() {
        if let handler {
            handler()
        } else {
            // Showing the same main window is idempotent, so coalesce repeated
            // cold-launch requests while the SwiftUI model is being created.
            hasPendingRequest = true
        }
    }

    func install(_ handler: @escaping Handler) {
        self.handler = handler
        guard hasPendingRequest else { return }

        hasPendingRequest = false
        handler()
    }
}

@MainActor
final class ImageOpenRequestBroker {
    typealias Handler = ([URL]) -> Void

    private var handler: Handler?
    private var pendingURLs: [URL] = []

    func receive(_ urls: [URL]) {
        let fileURLs = urls.filter(\.isFileURL)
        guard !fileURLs.isEmpty else { return }

        if let handler {
            handler(fileURLs)
        } else {
            pendingURLs.append(contentsOf: fileURLs)
        }
    }

    func install(_ handler: @escaping Handler) {
        self.handler = handler
        guard !pendingURLs.isEmpty else { return }

        let urls = pendingURLs
        pendingURLs.removeAll()
        handler(urls)
    }
}

@MainActor
final class OnePawApplicationDelegate: NSObject, NSApplicationDelegate {
    static weak var recordingModel: ScreenRecordingFeatureModel?
    static let mainWindowOpenRequestBroker = MainWindowOpenRequestBroker()
    static let imageOpenRequestBroker = ImageOpenRequestBroker()

    private var pendingTerminationTask: Task<Void, Never>?
    private var silentServiceReopenGuard = SilentServiceReopenGuard()
    private var appModel: AppModel?
    private var mainWindowPresenter: MainWindowPresenter?
    private var menuBarPanelController: MenuBarPanelController?
    private lazy var copyPathServiceProvider = CopyPathServiceProvider(
        outputPasteboard: .general,
        onServiceHandled: { [weak self] in
            self?.handleLegacyCopyPathServiceInvocation()
        }
    )

    func applicationDidFinishLaunching(_ notification: Notification) {
        let isDefaultLaunch = (
            notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey]
                as? NSNumber
        )?.boolValue
        let shouldPresentMainWindow = ApplicationLaunchPolicy.shouldPresentMainWindow(
            isDefaultLaunch: isDefaultLaunch
        )

        // SMAppService is the single source of truth for login launches. Disable
        // AppKit's separate restore-on-login path so the in-app switch cannot be
        // bypassed by macOS window restoration.
        NSApp.disableRelaunchOnLogin()

        // Keep a silent fallback provider in case Finder holds a cached pbs
        // entry from an older version before pbs refreshes to the headless
        // LSBackgroundOnly helper bundle.
        NSApp.servicesProvider = copyPathServiceProvider
        registerEmbeddedCopyPathHelperIfPresent()
        NSUpdateDynamicServices()

        let model = AppModel()
        let presenter = MainWindowPresenter()
        let menuBar = MenuBarPanelController(
            model: model,
            mainWindowPresenter: presenter
        )
        self.appModel = model
        self.mainWindowPresenter = presenter
        self.menuBarPanelController = menuBar

        if shouldPresentMainWindow,
           !silentServiceReopenGuard.shouldSuppressReopen(
               at: ProcessInfo.processInfo.systemUptime
           ) {
            Self.mainWindowOpenRequestBroker.receive()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Self.imageOpenRequestBroker.receive(urls)
    }

    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        if silentServiceReopenGuard.shouldSuppressReopen(
            at: ProcessInfo.processInfo.systemUptime
        ) {
            return false
        }
        // If a login item already started the menu-bar app in the background,
        // explicitly opening OnePane later must still show it.
        Self.mainWindowOpenRequestBroker.receive()
        return false
    }

    private func handleLegacyCopyPathServiceInvocation() {
        silentServiceReopenGuard.recordServiceHandled(
            at: ProcessInfo.processInfo.systemUptime
        )
        // If a stale pbs cache activated OnePane while handling copyPaths,
        // quietly send background main windows back without stealing focus.
        for window in NSApp.windows where window is OnePawMainWindow && window.isVisible {
            window.orderBack(nil)
        }
        if NSApp.isActive {
            NSApp.deactivate()
        }
    }

    private func registerEmbeddedCopyPathHelperIfPresent() {
        let helperURL = Bundle.main.bundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Helpers", isDirectory: true)
            .appendingPathComponent("OnePaneCopyPathService.app", isDirectory: true)
        guard FileManager.default.fileExists(atPath: helperURL.path) else {
            return
        }
        LSRegisterURL(helperURL as CFURL, true)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let recordingModel = Self.recordingModel, recordingModel.isBusy else {
            return .terminateNow
        }
        guard pendingTerminationTask == nil else {
            return .terminateLater
        }

        pendingTerminationTask = Task { @MainActor [weak self, weak sender] in
            let mayTerminate = await recordingModel.prepareForApplicationTermination()
            sender?.reply(toApplicationShouldTerminate: mayTerminate)
            self?.pendingTerminationTask = nil
        }
        return .terminateLater
    }
}
