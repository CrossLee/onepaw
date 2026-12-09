import AppKit
@testable import CrossToolApp
import Testing

@Suite("Screen region selection presentation", .serialized)
struct ScreenRegionSelectionCoordinatorTests {
    @Test("The pointer display is selected by display ID")
    func pointerDisplayIsMatchedByStableDisplayID() {
        let displayIDs: [CGDirectDisplayID?] = [11, 22, 33]

        #expect(ScreenRegionSelectionDisplayMatcher.preferredIndex(
            displayIDs: displayIDs,
            mouseDisplayID: 22
        ) == 1)
        #expect(ScreenRegionSelectionDisplayMatcher.preferredIndex(
            displayIDs: displayIDs,
            mouseDisplayID: 99
        ) == 0)
        #expect(ScreenRegionSelectionDisplayMatcher.preferredIndex(
            displayIDs: displayIDs,
            mouseDisplayID: nil
        ) == 0)
        #expect(ScreenRegionSelectionDisplayMatcher.preferredIndex(
            displayIDs: [],
            mouseDisplayID: 22
        ) == nil)
    }

    @MainActor
    @Test("Selection immediately sets a crosshair and restores the previous cursor once")
    func cursorLifecycleRestoresAfterCancellationWithoutAStaleRefresh() async {
        _ = NSApplication.shared
        let driver = TestScreenRegionSelectionCursorDriver(currentCursor: .openHand)
        let controller = ScreenRegionSelectionCursorController(driver: driver)
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 120))
        let window = NSWindow(
            contentRect: view.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = view
        window.orderFront(nil)
        defer {
            controller.deactivate()
            window.orderOut(nil)
        }

        controller.activate(in: window, view: view)

        #expect(controller.isActive)
        #expect(driver.invalidationCount == 1)
        #expect(driver.crosshairSetCount == 1)

        controller.deactivate()
        controller.deactivate()

        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }

        #expect(!controller.isActive)
        #expect(driver.invalidationCount == 1)
        #expect(driver.crosshairSetCount == 1)
        #expect(driver.restoredCursors.count == 1)
        #expect(driver.restoredCursors.first == NSCursor.openHand)
    }

    @MainActor
    @Test("Repeated activation keeps the cursor that preceded the selection")
    func repeatedActivationDoesNotReplaceTheRestoreCursor() {
        let driver = TestScreenRegionSelectionCursorDriver(currentCursor: .pointingHand)
        let controller = ScreenRegionSelectionCursorController(driver: driver)
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 80, height: 80))
        let window = NSWindow(
            contentRect: view.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = view
        defer {
            controller.deactivate()
            window.orderOut(nil)
        }

        controller.activate(in: window, view: view)
        driver.currentCursor = .closedHand
        controller.activate(in: window, view: view)
        controller.deactivate()

        #expect(driver.restoredCursors == [.pointingHand])
    }

    @MainActor
    @Test("A visible active selector refreshes the crosshair on the next run-loop turn")
    func activeSelectorRepeatsCursorRefreshAfterPresentation() async {
        _ = NSApplication.shared
        let driver = TestScreenRegionSelectionCursorDriver(currentCursor: .arrow)
        let controller = ScreenRegionSelectionCursorController(driver: driver)
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 120, height: 80))
        let window = NSWindow(
            contentRect: view.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = view
        window.orderFront(nil)
        defer {
            controller.deactivate()
            window.orderOut(nil)
        }

        controller.activate(in: window, view: view)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }

        #expect(driver.invalidationCount == 2)
        #expect(driver.crosshairSetCount == 2)
    }

    @MainActor
    @Test("Secondary display overlays keep exact global coordinates without double-offsetting origin")
    func secondaryDisplayOverlayPreservesGlobalFrame() {
        _ = NSApplication.shared
        let frames = [
            NSRect(x: 1_728, y: 0, width: 2_560, height: 1_440),
            NSRect(x: -2_560, y: 120, width: 2_560, height: 1_440),
        ]

        for expectedFrame in frames {
            let window = ScreenRegionSelectionWindow.makeOverlayWindow(for: expectedFrame)
            defer { window.orderOut(nil) }
            #expect(window.frame == expectedFrame)
        }
    }
}

@MainActor
private final class TestScreenRegionSelectionCursorDriver:
    ScreenRegionSelectionCursorDriving {
    var currentCursor: NSCursor
    private(set) var invalidationCount = 0
    private(set) var crosshairSetCount = 0
    private(set) var restoredCursors = [NSCursor]()

    init(currentCursor: NSCursor) {
        self.currentCursor = currentCursor
    }

    func invalidateCursorRects(in window: NSWindow, for view: NSView) {
        invalidationCount += 1
    }

    func setCrosshair() {
        crosshairSetCount += 1
    }

    func set(_ cursor: NSCursor) {
        restoredCursors.append(cursor)
    }
}
