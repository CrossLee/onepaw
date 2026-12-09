import AppKit
import CopyPathServiceKit
import Foundation

@MainActor
private final class CopyPathServiceHelperDelegate: NSObject, NSApplicationDelegate {
    private static let idleExitInterval: TimeInterval = 20

    private lazy var provider = CopyPathServiceProvider(
        outputPasteboard: .general,
        onServiceHandled: { [weak self] in
            self?.scheduleIdleTermination()
        }
    )

    private var idleExitWorkItem: DispatchWorkItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.disableRelaunchOnLogin()
        _ = NSApp.setActivationPolicy(.prohibited)
        NSApp.servicesProvider = provider
        NSUpdateDynamicServices()
        scheduleIdleTermination()
    }

    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        false
    }

    private func scheduleIdleTermination() {
        idleExitWorkItem?.cancel()
        let workItem = DispatchWorkItem {
            NSApp.terminate(nil)
        }
        idleExitWorkItem = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.idleExitInterval,
            execute: workItem
        )
    }
}

@MainActor
private func runCopyPathServiceHelper() {
    let app = NSApplication.shared
    _ = app.setActivationPolicy(.prohibited)
    let delegate = CopyPathServiceHelperDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) {
        app.run()
    }
}

MainActor.assumeIsolated {
    runCopyPathServiceHelper()
}
