import AppKit
@testable import CrossToolApp
import Foundation
import Testing

@Suite("Menu bar panel layout")
struct MenuBarPanelLayoutTests {
    @Test("Sharing toggle immediately follows copy link and leaves the footer")
    func actionPlacementContract() {
        #expect(MenuBarPanelLayout.statusActions == [
            .copyShareLink,
            .toggleServer,
        ])
        #expect(MenuBarPanelLayout.footerActions == [
            .openMainWindow,
            .terminate,
        ])
        #expect(MenuBarPanelLayout.footerActions.contains(.toggleServer) == false)
    }

    @Test("Active recording controls stay at the top of the menu panel")
    func recordingControlPlacement() {
        for state in [
            ScreenRecordingFeatureState.choosingSource,
            .starting,
            .recording,
            .stopping,
        ] {
            #expect(MenuBarPanelLayout.recordingControlPlacement(for: state) == .top)
        }

        let completedURL = URL(fileURLWithPath: "/tmp/recording.mov")
        for state in [
            ScreenRecordingFeatureState.idle,
            .completed(completedURL),
            .cancelled,
            .failed("failed"),
        ] {
            #expect(MenuBarPanelLayout.recordingControlPlacement(for: state) == .tools)
        }
    }

    @Test("Dedicated stop shortcut takes precedence over source toggle shortcut")
    func stopShortcutPriority() {
        #expect(
            MenuBarPanelLayout.stopRecordingShortcutHint(
                dedicatedShortcut: "Ctrl+Option+S",
                activeSourceShortcut: "Ctrl+Option+R"
            ) == "快捷键 Ctrl+Option+S"
        )
        #expect(
            MenuBarPanelLayout.stopRecordingShortcutHint(
                dedicatedShortcut: nil,
                activeSourceShortcut: "Ctrl+Option+R"
            ) == "再次按 Ctrl+Option+R 停止"
        )
        #expect(
            MenuBarPanelLayout.stopRecordingShortcutHint(
                dedicatedShortcut: nil,
                activeSourceShortcut: nil
            ) == nil
        )
    }

    @Test("Dropdown aligns its right edge to the status icon and expands leftward")
    func dropdownExpandsLeftwardFromStatusIcon() {
        let screenVisible = NSRect(x: 0, y: 0, width: 2560, height: 1410)
        let anchor = NSRect(x: 2100, y: 1410, width: 28, height: 30)
        let panelSize = NSSize(width: 396, height: 520)

        let frame = MenuBarPanelPlacement.panelFrame(
            anchorFrame: anchor,
            panelSize: panelSize,
            screenVisibleFrame: screenVisible
        )

        #expect(frame.maxX == anchor.maxX)
        #expect(frame.minX == anchor.maxX - 396)
        #expect(frame.width == 396)
        #expect(frame.height == 520)
        #expect(frame.maxY == screenVisible.maxY - MenuBarPanelPlacement.defaultTopGap)
    }

    @Test("Dual-display right-edge icon never spills onto the adjacent monitor")
    func dualDisplayRightEdgeNeverStraddlesMonitors() {
        let leftVisible = NSRect(x: 0, y: 0, width: 2560, height: 1410)
        let anchorNearRightSeam = NSRect(x: 2536, y: 1410, width: 24, height: 30)
        let panelSize = NSSize(width: 396, height: 500)

        let frame = MenuBarPanelPlacement.panelFrame(
            anchorFrame: anchorNearRightSeam,
            panelSize: panelSize,
            screenVisibleFrame: leftVisible
        )

        #expect(frame.maxX <= leftVisible.maxX - MenuBarPanelPlacement.defaultEdgeMargin)
        #expect(frame.minX >= leftVisible.minX + MenuBarPanelPlacement.defaultEdgeMargin)
    }

    @Test("Dual-display left-edge icon clamps cleanly inside the right monitor")
    func dualDisplayLeftEdgeNeverStraddlesMonitors() {
        let rightVisible = NSRect(x: 2560, y: 0, width: 1728, height: 1084)
        let anchorNearLeftSeam = NSRect(x: 2580, y: 1084, width: 28, height: 33)
        let panelSize = NSSize(width: 396, height: 500)

        let frame = MenuBarPanelPlacement.panelFrame(
            anchorFrame: anchorNearLeftSeam,
            panelSize: panelSize,
            screenVisibleFrame: rightVisible
        )

        #expect(frame.minX == rightVisible.minX + MenuBarPanelPlacement.defaultEdgeMargin)
        #expect(frame.maxX <= rightVisible.maxX - MenuBarPanelPlacement.defaultEdgeMargin)
    }

    @Test("Negative-X secondary display keeps dropdown left-aligned within its own bounds")
    func negativeXDisplayStaysWithinBounds() {
        let leftMonitorVisible = NSRect(x: -1920, y: 0, width: 1920, height: 1055)
        let anchor = NSRect(x: -60, y: 1055, width: 28, height: 25)
        let panelSize = NSSize(width: 396, height: 480)

        let frame = MenuBarPanelPlacement.panelFrame(
            anchorFrame: anchor,
            panelSize: panelSize,
            screenVisibleFrame: leftMonitorVisible
        )

        #expect(frame.maxX == anchor.maxX)
        #expect(frame.minX == anchor.maxX - 396)
        #expect(frame.maxX <= leftMonitorVisible.maxX - MenuBarPanelPlacement.defaultEdgeMargin)
    }

    @Test("Screen matching finds the monitor whose full frame owns the menu bar icon")
    func screenFrameIndexMatchesMenuBarInFullFrame() {
        let screens = [
            NSRect(x: 0, y: 0, width: 2560, height: 1440),
            NSRect(x: 2560, y: 0, width: 1728, height: 1117),
        ]
        let leftIcon = NSRect(x: 2500, y: 1410, width: 28, height: 30)
        let rightIcon = NSRect(x: 4100, y: 1084, width: 28, height: 33)

        #expect(MenuBarPanelPlacement.screenFrameIndex(containing: leftIcon, screenFrames: screens) == 0)
        #expect(MenuBarPanelPlacement.screenFrameIndex(containing: rightIcon, screenFrames: screens) == 1)
    }

    @MainActor
    @Test("Dropdown panel uses transparent borderless dark chrome with no opaque white corners")
    func dropdownPanelIsTransparentBorderlessAndNonActivating() {
        _ = NSApplication.shared
        let panel = MenuBarPanelController.makeDropdownPanel(size: NSSize(width: 396, height: 500))

        #expect(!panel.isOpaque)
        #expect(panel.backgroundColor == .clear)
        #expect(panel.styleMask.contains(.borderless))
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.appearance?.name == .darkAqua)
        #expect(panel.canBecomeKey)
        #expect(!panel.canBecomeMain)
    }

    @MainActor
    @Test("MenuBarPanelController presents and dismisses cleanly without layout oscillation")
    func menuBarPanelControllerPresentsWithoutLayoutLoop() throws {
        _ = NSApplication.shared
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("onepane-menubar-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let suiteName = "com.cross.crosstool.menubar-test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.set(false, forKey: "autoStartServerOnLaunch")
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = AppModel(defaults: defaults, storageRoot: tempDir)
        let presenter = MainWindowPresenter()
        let controller = MenuBarPanelController(model: model, mainWindowPresenter: presenter)
        defer { controller.dismiss() }

        let anchorWindow = NSWindow(
            contentRect: NSRect(x: 900, y: 800, width: 28, height: 24),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let button = NSStatusBarButton(frame: NSRect(x: 0, y: 0, width: 28, height: 24))
        anchorWindow.contentView?.addSubview(button)
        anchorWindow.orderFront(nil)
        defer { anchorWindow.orderOut(nil) }

        controller.present(relativeTo: button)
        #expect(controller.isVisible)
        let frame = try #require(controller.currentPanelFrame)
        #expect(frame.width == MenuBarPanelController.panelWidth)
        #expect(frame.height >= 420 && frame.height <= 760)

        // Pump the main run loop briefly to verify there is no layout feedback loop.
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        #expect(controller.isVisible)

        controller.dismiss()
        #expect(!controller.isVisible)
    }

    @Test("MenuBarToggleGate prevents immediate reopen when resign-key closes on second icon click")
    func menuBarToggleGatePreventsDoubleTriggerReopen() {
        var gate = MenuBarToggleGate(debounceInterval: 0.25)
        #expect(gate.shouldOpenOnStatusClick(isVisible: false, at: 10.0))
        #expect(!gate.shouldOpenOnStatusClick(isVisible: true, at: 10.0))

        gate.suppressReopen(at: 10.0)
        #expect(!gate.shouldOpenOnStatusClick(isVisible: false, at: 10.05))
        #expect(!gate.shouldOpenOnStatusClick(isVisible: false, at: 10.20))
        #expect(gate.shouldOpenOnStatusClick(isVisible: false, at: 10.30))
    }
}
