import AppKit
import SwiftUI

@main
struct CrossToolApp: App {
    @NSApplicationDelegateAdaptor(OnePawApplicationDelegate.self)
    private var appDelegate
    @StateObject private var model = AppModel()
    @StateObject private var mainWindowPresenter = MainWindowPresenter()

    var body: some Scene {
        MenuBarExtra {
            MenuBarPanelView()
                .environmentObject(model)
        } label: {
            MenuBarStatusLabel(
                model: model,
                recording: model.screenRecording,
                mainWindowPresenter: mainWindowPresenter
            )
        }
        .menuBarExtraStyle(.window)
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

private struct MenuBarStatusLabel: View {
    @ObservedObject var model: AppModel
    @ObservedObject var recording: ScreenRecordingFeatureModel
    let mainWindowPresenter: MainWindowPresenter
    @State private var recordingPulseIsFilled = true

    private var state: MenuBarStatusState {
        MenuBarStatusState(
            isRecording: recording.isRecording,
            isServerRunning: model.isServerRunning
        )
    }

    var body: some View {
        MenuBarStatusGlyph(
            state: state,
            recordingPulseIsFilled: recordingPulseIsFilled
        )
            .accessibilityLabel(state.accessibilityLabel)
            .help(state.accessibilityLabel)
            .task(id: state) {
                recordingPulseIsFilled = true
                guard state == .recording else { return }

                while !Task.isCancelled {
                    do {
                        try await Task.sleep(for: .milliseconds(600))
                    } catch {
                        return
                    }
                    guard !Task.isCancelled else { return }
                    recordingPulseIsFilled.toggle()
                }
            }
            .onAppear {
                openMainWindowIfNeeded(for: model.mainWindowOpenRequestID)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                model.macScrollSettings.refresh()
            }
            .onReceive(
                NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
                    .receive(on: RunLoop.main)
            ) { _ in
                model.macScrollSettings.restartAfterWake()
            }
            .onChange(of: model.mainWindowOpenRequestID) { _, requestID in
                openMainWindowIfNeeded(for: requestID)
            }
            .onChange(of: model.mainWindowDismissRequestID) { _, requestID in
                guard requestID > 0 else { return }
                mainWindowPresenter.dismiss()
            }
    }

    private func openMainWindowIfNeeded(for requestID: Int) {
        guard model.claimMainWindowOpenRequest(requestID) else { return }
        mainWindowPresenter.present(model: model)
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

private struct MenuBarStatusGlyph: View {
    let state: MenuBarStatusState
    let recordingPulseIsFilled: Bool

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if state.usesCustomPaneGlyph {
                Image(nsImage: MenuBarStatusIconRenderer.paneTemplateImage)
                    .renderingMode(.template)
                    .frame(width: 18, height: 18)
            } else {
                Image(
                    systemName: state.systemImageName(
                        recordingPulseIsFilled: recordingPulseIsFilled
                    )
                )
                .font(.system(size: 15, weight: .semibold))
                .symbolRenderingMode(.monochrome)
                .frame(width: 17, height: 17)
            }

            if let badge = state.badge {
                MenuBarStatusBadgeGlyph(badge: badge)
                    .frame(width: 5, height: 5)
                    .offset(x: 0.75, y: -0.25)
            }
        }
        .frame(width: 19, height: 18)
    }
}

private struct MenuBarStatusBadgeGlyph: View {
    let badge: MenuBarStatusBadge

    @ViewBuilder
    var body: some View {
        switch badge {
        case .sharing:
            Circle()
                .fill(Color.green)
        }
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
