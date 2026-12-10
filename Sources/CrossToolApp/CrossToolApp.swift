import AppKit
import SwiftUI

@main
@MainActor
enum CrossToolApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = OnePawApplicationDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}

enum MenuBarStatusBadge: Equatable {
    case sharing
}

enum MenuBarStatusState: Equatable {
    case idle
    case sharing
    case recording

    init(isRecording: Bool, isServerRunning: Bool) {
        if isRecording {
            self = .recording
        } else if isServerRunning {
            self = .sharing
        } else {
            self = .idle
        }
    }

    var systemImageName: String {
        systemImageName(recordingPulseIsFilled: true)
    }

    var usesCustomPaneGlyph: Bool {
        self != .recording
    }

    func systemImageName(recordingPulseIsFilled: Bool) -> String {
        switch self {
        case .idle, .sharing:
            "onepane.menubar.pane"
        case .recording:
            recordingPulseIsFilled ? "record.circle.fill" : "record.circle"
        }
    }

    var badge: MenuBarStatusBadge? {
        switch self {
        case .idle:
            nil
        case .sharing:
            .sharing
        case .recording:
            nil
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .idle:
            ApplicationBrand.displayName
        case .sharing:
            "\(ApplicationBrand.displayName)正在共享"
        case .recording:
            "\(ApplicationBrand.displayName)正在录屏"
        }
    }
}

enum MenuBarStatusIconRenderer {
    /// Signature 一镜 (OnePane) "方镜斜光" 18pt monochrome template icon for the macOS menu bar.
    static let paneTemplateImage: NSImage = makePaneTemplateImage()
    static let recordingFilledImage: NSImage = makeRecordingImage(filled: true)
    static let recordingHollowImage: NSImage = makeRecordingImage(filled: false)

    static func recordingImage(filled: Bool) -> NSImage {
        filled ? recordingFilledImage : recordingHollowImage
    }

    private static func makeRecordingImage(filled: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let red = NSColor(calibratedRed: 0.96, green: 0.26, blue: 0.23, alpha: 1.0)
        let image = NSImage(size: size, flipped: false) { _ in
            let ringRect = NSRect(x: 2.2, y: 2.2, width: 13.6, height: 13.6)
            let ringPath = NSBezierPath(ovalIn: ringRect)
            ringPath.lineWidth = 1.55
            (filled ? red : red.withAlphaComponent(0.55)).setStroke()
            ringPath.stroke()

            let dotRect = NSRect(x: 5.3, y: 5.3, width: 7.4, height: 7.4)
            let dotPath = NSBezierPath(ovalIn: dotRect)
            (filled ? red : red.withAlphaComponent(0.26)).setFill()
            dotPath.fill()

            return true
        }
        image.isTemplate = false
        return image
    }

    private static func makePaneTemplateImage() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { _ in
            NSColor.black.setStroke()

            // Outer rounded-square optical pane
            let frameRect = NSRect(x: 2.4, y: 2.4, width: 13.2, height: 13.2)
            let framePath = NSBezierPath(roundedRect: frameRect, xRadius: 3.8, yRadius: 3.8)
            framePath.lineWidth = 1.65
            framePath.stroke()

            // Primary diagonal mirror glint
            let glintPrimary = NSBezierPath()
            glintPrimary.move(to: NSPoint(x: 5.4, y: 10.6))
            glintPrimary.line(to: NSPoint(x: 10.6, y: 5.4))
            glintPrimary.lineWidth = 1.55
            glintPrimary.lineCapStyle = .round
            glintPrimary.stroke()

            // Secondary parallel diagonal mirror glint
            let glintSecondary = NSBezierPath()
            glintSecondary.move(to: NSPoint(x: 8.6, y: 12.2))
            glintSecondary.line(to: NSPoint(x: 12.2, y: 8.6))
            glintSecondary.lineWidth = 1.45
            glintSecondary.lineCapStyle = .round
            glintSecondary.stroke()

            return true
        }
        image.isTemplate = true
        return image
    }
}

@MainActor
final class OnePawMainWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) {
        guard attachedSheet == nil else {
            super.cancelOperation(sender)
            return
        }

        // Escape arrives here only after the focused control has declined to
        // consume it. Closing this retained window leaves the menu-bar app,
        // sharing server, recordings, and pinned screenshots running.
        close()
    }
}

@MainActor
enum MainWindowActivationPolicy {
    static func desiredPolicy(
        hasActiveMainWindow: Bool,
        hasActiveScreenshotEditor: Bool = false
    ) -> NSApplication.ActivationPolicy {
        (hasActiveMainWindow || hasActiveScreenshotEditor) ? .regular : .accessory
    }

    static func sync(
        excluding closingWindow: NSWindow? = nil,
        windows: [NSWindow]? = nil
    ) {
        guard let app = NSApp else { return }
        let candidateWindows = windows ?? app.windows
        let hasActiveMainWindow = candidateWindows.contains { window in
            window !== closingWindow
                && window is OnePawMainWindow
                && (window.isVisible || window.isMiniaturized)
        }
        let hasActiveScreenshotEditor = candidateWindows.contains { window in
            window !== closingWindow
                && window is ScreenshotEditorWindow
                && (window.isVisible || window.isMiniaturized)
        }
        let target = desiredPolicy(
            hasActiveMainWindow: hasActiveMainWindow,
            hasActiveScreenshotEditor: hasActiveScreenshotEditor
        )
        if app.activationPolicy() != target {
            _ = app.setActivationPolicy(target)
        }
    }
}

@MainActor
final class MainWindowPresenter: NSObject, ObservableObject, NSWindowDelegate {
    private var windowController: NSWindowController?

    func present(model: AppModel) {
        let controller: NSWindowController
        if let windowController {
            controller = windowController
        } else {
            controller = makeWindowController(model: model)
            windowController = controller
        }

        if let app = NSApp, app.activationPolicy() != .regular {
            _ = app.setActivationPolicy(.regular)
        }
        NSApp?.activate(ignoringOtherApps: true)
        controller.window?.deminiaturize(nil)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        windowController?.close()
    }

    func windowWillClose(_ notification: Notification) {
        let closingWindow = notification.object as? NSWindow
        MainWindowActivationPolicy.sync(excluding: closingWindow)
    }

    private func makeWindowController(model: AppModel) -> NSWindowController {
        let rootView = MainWindowView()
            .environmentObject(model)
            .onReceive(
                NotificationCenter.default.publisher(
                    for: NSApplication.didBecomeActiveNotification
                )
            ) { _ in
                model.refreshScreenCapturePermission()
            }
        let hostingController = NSHostingController(rootView: rootView)
        let window = OnePawMainWindow(contentViewController: hostingController)
        window.title = ApplicationBrand.displayName
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = false
        window.backgroundColor = NSColor(calibratedRed: 0.08, green: 0.075, blue: 0.065, alpha: 1.0)
        window.appearance = NSAppearance(named: .darkAqua)
        window.setContentSize(NSSize(width: 980, height: 740))
        window.contentMinSize = NSSize(width: 860, height: 640)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.collectionBehavior = [.managed, .participatesInCycle]
        window.delegate = self
        window.center()
        return NSWindowController(window: window)
    }
}
