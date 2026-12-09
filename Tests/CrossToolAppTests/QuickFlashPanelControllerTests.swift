import AppKit
import Testing
@testable import CrossToolApp

@MainActor
@Suite("Quick Flash panel window policy")
struct QuickFlashPanelControllerTests {
    @Test("Flash panel uses nonactivating floating panel policy so it never pulls the main window forward")
    func flashPanelUsesNonactivatingFloatingPolicy() {
        let panel = QuickFlashPanelController.makePanel(size: NSSize(width: 660, height: 220))
        defer { panel.orderOut(nil) }

        #expect(panel.styleMask.contains(.borderless))
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.isFloatingPanel)
        #expect(panel.canBecomeKey)
        #expect(!panel.canBecomeMain)
        #expect(panel.level == .floating)
        #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        #expect(panel.collectionBehavior.contains(.ignoresCycle))
        #expect(!panel.hidesOnDeactivate)
    }

    @Test("MainWindowActivationPolicy ignores QuickFlashPanel and keeps accessory policy when main window is closed")
    func activationPolicyIgnoresQuickFlashPanel() {
        let panel = QuickFlashPanelController.makePanel(size: NSSize(width: 660, height: 220))
        defer { panel.orderOut(nil) }

        #expect(
            MainWindowActivationPolicy.desiredPolicy(
                hasActiveMainWindow: false,
                hasActiveScreenshotEditor: false
            ) == .accessory
        )
        let window: NSWindow = panel
        #expect(!(window is OnePawMainWindow))
        #expect(!(window is ScreenshotEditorWindow))
    }
}
