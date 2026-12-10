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
    case recording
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
        true
    }

    func systemImageName(recordingPulseIsFilled: Bool) -> String {
        "onepane.menubar.pane"
    }

    var badge: MenuBarStatusBadge? {
        switch self {
        case .idle:
            nil
        case .sharing:
            .sharing
        case .recording:
            .recording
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
    static let minimumVisibleTitlebarHeight: CGFloat = 44

    /// Standard titled window mask without `.fullSizeContentView`.
    static let preferredStyleMask: NSWindow.StyleMask = [
        .titled,
        .closable,
        .miniaturizable,
        .resizable,
    ]

    /// Must stay `false`: on multi-display macOS setups mixing scaled HiDPI
    /// external displays with built-in Retina displays, setting
    /// `titlebarAppearsTransparent = true` triggers an AppKit/WindowServer
    /// drag-coordinate jump (+200pt to +1300pt) the instant the window crosses
    /// display boundaries ("Warning: Window move completed without beginning").
    static let prefersTransparentTitlebar = false

    /// Keeps the titlebar reachable below the menu bar and above the bottom
    /// edge of the target screen without forcing the entire 740pt window height
    /// upward when crossing between displays of different vertical bounds
    /// (which would otherwise yank the window away from the drag cursor).
    static func constrainedFrame(
        _ frameRect: NSRect,
        visibleFrame: NSRect
    ) -> NSRect {
        var result = frameRect
        let minTopY = visibleFrame.minY + minimumVisibleTitlebarHeight
        let maxTopY = visibleFrame.maxY
        if result.maxY > maxTopY {
            result.origin.y = maxTopY - result.height
        } else if result.maxY < minTopY {
            result.origin.y = minTopY - result.height
        }
        return result
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        guard let targetScreen = screen ?? self.screen ?? NSScreen.main else {
            return super.constrainFrameRect(frameRect, to: screen)
        }
        return Self.constrainedFrame(frameRect, visibleFrame: targetScreen.visibleFrame)
    }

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
        // Own window sizing explicitly so SwiftUI safe-area or intrinsic-size
        // recalculations when crossing between external and notch displays
        // never shift or resize the window mid-drag.
        hostingController.sizingOptions = []

        let initialSize = NSSize(width: 980, height: 712)
        let window = OnePawMainWindow(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: OnePawMainWindow.preferredStyleMask,
            backing: .buffered,
            defer: false
        )
        window.title = ApplicationBrand.displayName
        window.titlebarAppearsTransparent = OnePawMainWindow.prefersTransparentTitlebar
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = false
        window.backgroundColor = NSColor(calibratedRed: 0.08, green: 0.075, blue: 0.065, alpha: 1.0)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentViewController = hostingController
        window.setContentSize(initialSize)
        window.contentMinSize = NSSize(width: 860, height: 612)
        window.minSize = NSSize(width: 860, height: 640)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.collectionBehavior = [.managed, .participatesInCycle]
        window.delegate = self
        window.center()
        return NSWindowController(window: window)
    }
}
