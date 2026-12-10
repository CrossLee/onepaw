@testable import CrossToolApp
import AppKit
import Testing

@Suite("Menu bar status icon")
struct MenuBarStatusIconTests {
    @Test("Recording replaces the OnePane pane glyph with a low-frequency recording pulse")
    func recordingUsesDistinctPulseFrames() {
        #expect(MenuBarStatusState.idle.usesCustomPaneGlyph)
        #expect(MenuBarStatusState.sharing.usesCustomPaneGlyph)
        #expect(!MenuBarStatusState.recording.usesCustomPaneGlyph)

        #expect(MenuBarStatusState.idle.systemImageName == "onepane.menubar.pane")
        #expect(MenuBarStatusState.sharing.systemImageName == "onepane.menubar.pane")
        #expect(MenuBarStatusState.recording.systemImageName == "record.circle.fill")
        #expect(
            MenuBarStatusState.recording.systemImageName(
                recordingPulseIsFilled: false
            ) == "record.circle"
        )
        #expect(
            MenuBarStatusState.idle.systemImageName(
                recordingPulseIsFilled: false
            ) == "onepane.menubar.pane"
        )
    }

    @Test("Custom menu bar pane glyph renders as an 18pt monochrome template NSImage")
    func customMenuBarPaneTemplateImage() {
        let image = MenuBarStatusIconRenderer.paneTemplateImage
        #expect(image.isTemplate)
        #expect(image.size == NSSize(width: 18, height: 18))
        #expect(!image.representations.isEmpty)
    }

    @Test("Recording menu bar icon renders two non-template 18pt red pulse frames")
    func recordingPulseImagesAreColorNonTemplate() {
        let filled = MenuBarStatusIconRenderer.recordingImage(filled: true)
        let hollow = MenuBarStatusIconRenderer.recordingImage(filled: false)
        #expect(!filled.isTemplate)
        #expect(!hollow.isTemplate)
        #expect(filled.size == NSSize(width: 18, height: 18))
        #expect(hollow.size == NSSize(width: 18, height: 18))
        #expect(filled !== hollow)
    }

    @Test("Only sharing needs a badge because recording owns the main glyph")
    func statusBadges() {
        #expect(MenuBarStatusState.idle.badge == nil)
        #expect(MenuBarStatusState.sharing.badge == .sharing)
        #expect(MenuBarStatusState.recording.badge == nil)
    }

    @Test("Recording takes precedence over sharing")
    func stateResolution() {
        #expect(MenuBarStatusState(isRecording: false, isServerRunning: false) == .idle)
        #expect(MenuBarStatusState(isRecording: false, isServerRunning: true) == .sharing)
        #expect(MenuBarStatusState(isRecording: true, isServerRunning: false) == .recording)
        #expect(MenuBarStatusState(isRecording: true, isServerRunning: true) == .recording)
        #expect(
            MenuBarStatusState(isRecording: false, isServerRunning: false).systemImageName
                == "onepane.menubar.pane"
        )
    }

    @Test("Every status has a clear accessibility label")
    func accessibilityLabels() {
        #expect(MenuBarStatusState.idle.accessibilityLabel == "一镜")
        #expect(MenuBarStatusState.sharing.accessibilityLabel == "一镜正在共享")
        #expect(MenuBarStatusState.recording.accessibilityLabel == "一镜正在录屏")
    }
}
