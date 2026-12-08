import AppKit
import SwiftUI

// MARK: - Safe Single-Instance Self-Relauncher

enum AppRelauncher {
    static let reopenMainWindowDefaultsKey = "onepane.reopenMainWindowAfterRelaunch.v1"

    /// Builds positional `/bin/sh` arguments that wait for `pid` to exit completely
    /// (releasing single-instance storage locks) before reopening the exact `.app` bundle.
    static func relaunchArguments(pid: Int32, bundleURL: URL) -> [String]? {
        guard bundleURL.isFileURL,
              bundleURL.pathExtension.lowercased() == "app" else {
            return nil
        }
        let script = """
        pid="$1"
        app="$2"
        i=0
        while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 125 ]; do
          sleep 0.08
          i=$((i + 1))
        done
        if kill -0 "$pid" 2>/dev/null; then
          exit 1
        fi
        exec /usr/bin/open -n "$app"
        """
        return ["-c", script, "--", String(pid), bundleURL.path]
    }

    /// Ends any active modal runloops and detaches AppKit sheets so `NSApp.terminate(_:)`
    /// is never aborted with "App termination blocked by modal sheet".
    @MainActor
    static func dismissActiveModalUI(in application: NSApplication) {
        if application.modalWindow != nil {
            application.abortModal()
        }
        for window in application.windows {
            var safety = 0
            while let sheet = window.attachedSheet, safety < 8 {
                safety += 1
                window.endSheet(sheet, returnCode: .abort)
                sheet.orderOut(nil)
            }
        }
    }

    @MainActor
    static func relaunchCurrentApp(
        defaults: UserDefaults = .standard,
        onBeforeTerminate: (() -> Void)? = nil
    ) -> Bool {
        let bundleURL = Bundle.main.bundleURL
        let pid = ProcessInfo.processInfo.processIdentifier
        guard let arguments = relaunchArguments(pid: pid, bundleURL: bundleURL) else {
            return false
        }

        dismissActiveModalUI(in: NSApp)
        onBeforeTerminate?()

        defaults.set(true, forKey: reopenMainWindowDefaultsKey)
        defaults.synchronize()

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            defaults.removeObject(forKey: reopenMainWindowDefaultsKey)
            return false
        }

        scheduleTermination(attempt: 0)
        return true
    }

    @MainActor
    static func terminateCurrentApp() {
        dismissActiveModalUI(in: NSApp)
        scheduleTermination(attempt: 0)
    }

    @MainActor
    private static func scheduleTermination(attempt: Int) {
        DispatchQueue.main.async {
            dismissActiveModalUI(in: NSApp)
            NSApp.terminate(nil)

            guard attempt == 0 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                if OnePawApplicationDelegate.recordingModel?.isBusy == true {
                    return
                }
                scheduleTermination(attempt: 1)
            }
        }
    }

    static func consumePendingMainWindowReopen(from defaults: UserDefaults) -> Bool {
        guard defaults.bool(forKey: reopenMainWindowDefaultsKey) else {
            return false
        }
        defaults.removeObject(forKey: reopenMainWindowDefaultsKey)
        return true
    }
}

// MARK: - Draggable `.app` Bundle Pill (Drag directly into macOS System Settings)

struct WarmDraggableAppBundleBar: View {
    let hint: String
    var onCopiedPath: (() -> Void)? = nil

    @State private var isHovering = false
    @State private var isDragging = false

    private var bundleURL: URL {
        Bundle.main.bundleURL
    }

    private var isAppBundle: Bool {
        bundleURL.pathExtension.lowercased() == "app"
    }

    private var displayBundleName: String {
        isAppBundle ? bundleURL.lastPathComponent : "\(ApplicationBrand.displayName).app"
    }

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                HStack(spacing: 10) {
                    appIconView
                        .frame(width: 24, height: 24)

                    VStack(alignment: .leading, spacing: 1.5) {
                        HStack(spacing: 6) {
                            Text(displayBundleName)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(OnePaneTheme.ink1)
                            Text("·")
                                .foregroundStyle(OnePaneTheme.ink3)
                            Text(hint)
                                .font(.system(size: 11.5))
                                .foregroundStyle(isHovering ? OnePaneTheme.gold : OnePaneTheme.ink2)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 8)

                    dragGripDots
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(isDragging ? OnePaneTheme.goldSoft : (isHovering ? OnePaneTheme.tileHover : Color.black.opacity(0.24)))
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(
                            isHovering || isDragging ? OnePaneTheme.gold.opacity(0.65) : OnePaneTheme.goldBorder,
                            style: StrokeStyle(lineWidth: 1, dash: isDragging ? [] : [4, 3])
                        )
                        .allowsHitTesting(false)
                }
                .overlay {
                    if isAppBundle {
                        AppBundleDragTriggerOverlay(
                            bundleURL: bundleURL,
                            onHoverChanged: { isHovering = $0 },
                            onDraggingChanged: { isDragging = $0 }
                        )
                    }
                }
            }

            WarmIconButton(systemImage: "doc.on.doc", size: 32, help: "复制应用路径") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(bundleURL.path, forType: .string)
                onCopiedPath?()
            }
        }
    }

    @ViewBuilder
    private var appIconView: some View {
        if let icon = NSApp.applicationIconImage {
            Image(nsImage: icon)
                .resizable()
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
        } else {
            WarmSunMark(size: 20)
        }
    }

    private var dragGripDots: some View {
        HStack(spacing: 3) {
            ForEach(0..<2, id: \.self) { _ in
                VStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { _ in
                        Circle()
                            .fill(isHovering ? OnePaneTheme.gold : OnePaneTheme.ink3)
                            .frame(width: 2.5, height: 2.5)
                    }
                }
            }
        }
        .padding(.trailing, 2)
    }
}

/// Native AppKit `NSDraggingSource` writing a genuine `NSURL` file pasteboard item
/// so macOS System Settings (`Privacy & Security`) accepts the drop reliably.
private struct AppBundleDragTriggerOverlay: NSViewRepresentable {
    let bundleURL: URL
    let onHoverChanged: (Bool) -> Void
    let onDraggingChanged: (Bool) -> Void

    func makeNSView(context: Context) -> AppBundleDragTriggerNSView {
        let view = AppBundleDragTriggerNSView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ nsView: AppBundleDragTriggerNSView, context: Context) {
        nsView.bundleURL = bundleURL
        nsView.onHoverChanged = onHoverChanged
        nsView.onDraggingChanged = onDraggingChanged
    }
}

private final class AppBundleDragTriggerNSView: NSView, NSDraggingSource {
    var bundleURL: URL = Bundle.main.bundleURL
    var onHoverChanged: ((Bool) -> Void)?
    var onDraggingChanged: ((Bool) -> Void)?

    private var trackingArea: NSTrackingArea?
    private var mouseDownEvent: NSEvent?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
        NSCursor.openHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
        NSCursor.closedHand.set()
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownEvent = nil
        NSCursor.openHand.set()
    }

    override func mouseDragged(with event: NSEvent) {
        let startEvent = mouseDownEvent ?? event
        mouseDownEvent = nil

        let draggingItem = NSDraggingItem(pasteboardWriter: bundleURL as NSURL)
        let dragIcon = (NSApp.applicationIconImage?.copy() as? NSImage) ?? NSWorkspace.shared.icon(forFile: bundleURL.path)
        dragIcon.size = NSSize(width: 44, height: 44)
        let localPoint = convert(event.locationInWindow, from: nil)
        let iconOrigin = NSPoint(x: localPoint.x - 22, y: localPoint.y - 22)
        draggingItem.setDraggingFrame(
            NSRect(origin: iconOrigin, size: NSSize(width: 44, height: 44)),
            contents: dragIcon
        )

        onDraggingChanged?(true)
        let session = beginDraggingSession(with: [draggingItem], event: startEvent, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        context == .outsideApplication ? .copy : .generic
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        onDraggingChanged?(false)
        NSCursor.arrow.set()
    }
}

// MARK: - Unified Warm Screen Recording Permission Card

struct WarmScreenCapturePermissionCard: View {
    @EnvironmentObject private var model: AppModel
    var title: String = "需要屏幕录制权限"

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(OnePaneTheme.amber)
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(OnePaneTheme.ink1)
                Spacer()
                HStack(spacing: 6) {
                    WarmActionButton(title: "申请权限", role: .secondary, compact: true) {
                        model.requestScreenCapturePermission()
                    }
                    WarmActionButton(title: "打开系统设置", systemImage: "gearshape", role: .secondary, compact: true) {
                        model.openScreenCaptureSettings()
                    }
                    WarmActionButton(title: "立即重启生效", systemImage: "arrow.clockwise", role: .primary, compact: true) {
                        model.relaunchAppForPermissions()
                    }
                }
            }

            WarmDraggableAppBundleBar(hint: "拖入系统设置列表，开启后点右侧重启生效") {
                model.notice = "应用路径已复制"
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(OnePaneTheme.amber.opacity(0.10))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(OnePaneTheme.amber.opacity(0.32), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }
}
