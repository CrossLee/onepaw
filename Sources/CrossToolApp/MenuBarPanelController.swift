import AppKit
import Combine
import SwiftUI

enum MenuBarPanelPlacement {
    static let defaultEdgeMargin: CGFloat = 8
    static let defaultTopGap: CGFloat = 6

    /// Positions the menu bar dropdown so its right edge aligns with the status
    /// item icon (expanding leftward rather than rightward) and strictly clamps
    /// the frame inside the icon's current screen `visibleFrame` so it never
    /// straddles across adjacent displays.
    static func panelFrame(
        anchorFrame: NSRect,
        panelSize: NSSize,
        screenVisibleFrame: NSRect,
        edgeMargin: CGFloat = defaultEdgeMargin,
        topGap: CGFloat = defaultTopGap
    ) -> NSRect {
        let width = max(1, ceil(panelSize.width))
        let height = max(1, ceil(panelSize.height))

        let minX = screenVisibleFrame.minX + edgeMargin
        let maxX = max(minX, screenVisibleFrame.maxX - width - edgeMargin)
        let desiredX = anchorFrame.maxX - width
        let originX = min(max(desiredX, minX), maxX)

        let topAnchorY = min(anchorFrame.minY, screenVisibleFrame.maxY) - topGap
        let minY = screenVisibleFrame.minY + edgeMargin
        let maxY = max(minY, screenVisibleFrame.maxY - height - topGap)
        let desiredY = topAnchorY - height
        let originY = min(max(desiredY, minY), maxY)

        return NSRect(
            x: round(originX),
            y: round(originY),
            width: width,
            height: height
        )
    }

    static func screenFrameIndex(
        containing anchorFrame: NSRect,
        screenFrames: [NSRect]
    ) -> Int? {
        guard !screenFrames.isEmpty else { return nil }
        let anchorCenter = NSPoint(x: anchorFrame.midX, y: anchorFrame.midY)
        if let exactIndex = screenFrames.firstIndex(where: { $0.contains(anchorCenter) }) {
            return exactIndex
        }

        // Fall back to the display with the largest horizontal overlap with the
        // status item, then the closest display horizontally.
        var bestOverlapIndex: Int?
        var bestOverlap: CGFloat = 0
        for (index, frame) in screenFrames.enumerated() {
            let overlap = max(0, min(anchorFrame.maxX, frame.maxX) - max(anchorFrame.minX, frame.minX))
            if overlap > bestOverlap {
                bestOverlap = overlap
                bestOverlapIndex = index
            }
        }
        if let bestOverlapIndex {
            return bestOverlapIndex
        }

        return screenFrames.enumerated().min { lhs, rhs in
            horizontalDistance(from: anchorCenter.x, to: lhs.element)
                < horizontalDistance(from: anchorCenter.x, to: rhs.element)
        }?.offset
    }

    private static func horizontalDistance(from x: CGFloat, to rect: NSRect) -> CGFloat {
        if x < rect.minX {
            return rect.minX - x
        }
        if x > rect.maxX {
            return x - rect.maxX
        }
        return 0
    }
}

struct MenuBarToggleGate {
    private(set) var suppressedReopenUntilUptime: TimeInterval = 0
    let debounceInterval: TimeInterval

    init(debounceInterval: TimeInterval = 0.25) {
        self.debounceInterval = debounceInterval
    }

    mutating func suppressReopen(at uptime: TimeInterval) {
        suppressedReopenUntilUptime = uptime + debounceInterval
    }

    func shouldOpenOnStatusClick(isVisible: Bool, at uptime: TimeInterval) -> Bool {
        guard !isVisible else { return false }
        return uptime >= suppressedReopenUntilUptime
    }
}

@MainActor
final class MenuBarDropdownPanel: NSPanel {
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        guard attachedSheet == nil else {
            super.cancelOperation(sender)
            return
        }
        onCancel?()
    }
}

@MainActor
final class MenuBarPanelController: NSObject, NSWindowDelegate {
    static let panelWidth: CGFloat = 396
    static let panelCornerRadius: CGFloat = 16

    private let model: AppModel
    private let mainWindowPresenter: MainWindowPresenter
    private var statusItem: NSStatusItem?
    private var sharingBadgeView: NSView?
    private var panel: MenuBarDropdownPanel?
    private var hostingController: NSHostingController<AnyView>?
    private var activeAnchorFrame: NSRect?
    private var activeScreenVisibleFrame: NSRect?
    private var suppressedBackgroundMainWindows: [NSWindow] = []
    private var previousFrontmostApplication: NSRunningApplication?

    private var cancellables: Set<AnyCancellable> = []
    private var recordingPulseTask: Task<Void, Never>?
    private var recordingPulseIsFilled = true
    private var localMouseMonitor: Any?
    private var globalMouseMonitor: Any?
    private var sheetObserver: NSObjectProtocol?
    private var appDeactivateObserver: NSObjectProtocol?
    private var isRepositioningPanel = false
    private var lastAppliedPanelSize: NSSize?
    private var toggleGate = MenuBarToggleGate()

    var isVisible: Bool {
        panel?.isVisible == true
    }

    var currentPanelFrame: NSRect? {
        panel?.frame
    }

    init(model: AppModel, mainWindowPresenter: MainWindowPresenter) {
        self.model = model
        self.mainWindowPresenter = mainWindowPresenter
        super.init()
        configureStatusItem()
        bindModelAndNotifications()
        openMainWindowIfNeeded(for: model.mainWindowOpenRequestID)
    }

    deinit {
        recordingPulseTask?.cancel()
    }

    static func makeDropdownPanel(size: NSSize) -> MenuBarDropdownPanel {
        let panel = MenuBarDropdownPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.level = .statusBar
        panel.acceptsMouseMovedEvents = true
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .transient,
            .ignoresCycle,
        ]
        return panel
    }

    // MARK: - Status Item

    private func configureStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item

        if let button = item.button {
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(handleStatusButtonClick(_:))
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])

            let badge = NSView(frame: .zero)
            badge.translatesAutoresizingMaskIntoConstraints = false
            badge.wantsLayer = true
            badge.layer?.backgroundColor = NSColor.systemGreen.cgColor
            badge.layer?.cornerRadius = 2.5
            badge.isHidden = true
            button.addSubview(badge)
            NSLayoutConstraint.activate([
                badge.widthAnchor.constraint(equalToConstant: 5),
                badge.heightAnchor.constraint(equalToConstant: 5),
                badge.topAnchor.constraint(equalTo: button.topAnchor, constant: 3.5),
                badge.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -3.5),
            ])
            sharingBadgeView = badge
        }

        updateStatusButtonAppearance()
    }

    private var currentStatusState: MenuBarStatusState {
        MenuBarStatusState(
            isRecording: model.screenRecording.isRecording,
            isServerRunning: model.isServerRunning
        )
    }

    private func updateStatusButtonAppearance() {
        guard let button = statusItem?.button else { return }
        let state = currentStatusState

        let image = MenuBarStatusIconRenderer.paneTemplateImage
        image.isTemplate = true
        if button.image !== image {
            button.image = image
        }

        button.toolTip = state.accessibilityLabel
        button.setAccessibilityLabel(state.accessibilityLabel)

        if let badge = sharingBadgeView {
            switch state.badge {
            case .sharing:
                badge.isHidden = false
                badge.layer?.backgroundColor = NSColor.systemGreen.cgColor
                badge.alphaValue = 1.0
            case .recording:
                badge.isHidden = false
                badge.layer?.backgroundColor = NSColor(
                    calibratedRed: 0.96,
                    green: 0.26,
                    blue: 0.23,
                    alpha: 1.0
                ).cgColor
                badge.alphaValue = recordingPulseIsFilled ? 1.0 : 0.15
            case nil:
                badge.isHidden = true
                badge.alphaValue = 1.0
            }
        }

        updateRecordingPulseIfNeeded(for: state)
    }

    private func updateRecordingPulseIfNeeded(for state: MenuBarStatusState) {
        if state != .recording {
            recordingPulseTask?.cancel()
            recordingPulseTask = nil
            recordingPulseIsFilled = true
            return
        }
        guard recordingPulseTask == nil else { return }
        recordingPulseIsFilled = true
        recordingPulseTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .milliseconds(600))
                } catch {
                    return
                }
                guard !Task.isCancelled, let self else { return }
                guard self.currentStatusState == .recording else {
                    self.recordingPulseTask = nil
                    self.recordingPulseIsFilled = true
                    return
                }
                self.recordingPulseIsFilled.toggle()
                self.updateStatusButtonAppearance()
            }
        }
    }

    private func bindModelAndNotifications() {
        model.$serverState
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateStatusButtonAppearance()
                self?.schedulePanelResizeIfVisible()
            }
            .store(in: &cancellables)

        model.screenRecording.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateStatusButtonAppearance()
                self?.schedulePanelResizeIfVisible()
            }
            .store(in: &cancellables)

        model.$publicItems
            .map(\.count)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.schedulePanelResizeIfVisible()
            }
            .store(in: &cancellables)

        model.$mainWindowOpenRequestID
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] requestID in
                self?.openMainWindowIfNeeded(for: requestID)
            }
            .store(in: &cancellables)

        model.$mainWindowDismissRequestID
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] requestID in
                guard requestID > 0 else { return }
                self?.mainWindowPresenter.dismiss()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.model.macScrollSettings.refresh()
            }
            .store(in: &cancellables)

        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.model.macScrollSettings.restartAfterWake()
            }
            .store(in: &cancellables)
    }

    private func openMainWindowIfNeeded(for requestID: Int) {
        guard model.claimMainWindowOpenRequest(requestID) else { return }
        dismiss()
        mainWindowPresenter.present(model: model)
    }

    // MARK: - Presentation

    @objc private func handleStatusButtonClick(_ sender: NSStatusBarButton) {
        let now = ProcessInfo.processInfo.systemUptime
        if isVisible {
            toggleGate.suppressReopen(at: now)
            dismiss()
            return
        }
        guard toggleGate.shouldOpenOnStatusClick(isVisible: false, at: now) else {
            return
        }
        present(relativeTo: sender)
    }

    func present(relativeTo button: NSStatusBarButton) {
        guard let anchorFrame = statusButtonScreenFrame(button) else { return }
        let screens = NSScreen.screens
        let targetScreen: NSScreen? = {
            if let index = MenuBarPanelPlacement.screenFrameIndex(
                containing: anchorFrame,
                screenFrames: screens.map(\.frame)
            ) {
                return screens[index]
            }
            return button.window?.screen ?? NSScreen.main ?? screens.first
        }()
        let visibleFrame = targetScreen?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        activeAnchorFrame = anchorFrame
        activeScreenVisibleFrame = visibleFrame

        let rootView = AnyView(
            MenuBarPanelView(onDismissPanel: { [weak self] in
                self?.dismiss()
            })
            .environmentObject(model)
            .fixedSize(horizontal: false, vertical: true)
            .preferredColorScheme(.dark)
        )
        let hosting = NSHostingController(rootView: rootView)
        // Own panel sizing explicitly so AppKit preferredContentSize updates
        // never fight `panel.setFrame` in a layout feedback loop.
        hosting.sizingOptions = []
        configureClearRoundedHostView(hosting.view)

        let maxAllowedHeight = max(240, visibleFrame.height - MenuBarPanelPlacement.defaultEdgeMargin - MenuBarPanelPlacement.defaultTopGap)
        let measured = hosting.sizeThatFits(
            in: CGSize(width: Self.panelWidth, height: maxAllowedHeight)
        )
        let panelSize = NSSize(
            width: Self.panelWidth,
            height: min(maxAllowedHeight, max(160, ceil(measured.height)))
        )

        let dropdown = Self.makeDropdownPanel(size: panelSize)
        dropdown.contentViewController = hosting
        dropdown.delegate = self
        dropdown.onCancel = { [weak self] in
            self?.dismiss()
        }
        configureClearRoundedHostView(hosting.view)

        let targetFrame = MenuBarPanelPlacement.panelFrame(
            anchorFrame: anchorFrame,
            panelSize: panelSize,
            screenVisibleFrame: visibleFrame
        )
        dropdown.setFrame(targetFrame, display: true)
        dropdown.invalidateShadow()

        self.hostingController = hosting
        self.panel = dropdown
        self.lastAppliedPanelSize = panelSize

        dropdown.orderFrontRegardless()
        dropdown.makeKey()
        DispatchQueue.main.async { [weak self, weak button] in
            guard let self, self.isVisible else { return }
            button?.highlight(true)
        }
        installObservers(for: dropdown)
    }

    func dismiss() {
        removeObservers()
        statusItem?.button?.highlight(false)

        if let panel {
            panel.delegate = nil
            panel.onCancel = nil
            panel.orderOut(nil)
            panel.contentViewController = nil
        }
        panel = nil
        hostingController = nil
        activeAnchorFrame = nil
        activeScreenVisibleFrame = nil
        lastAppliedPanelSize = nil

        restoreSuppressedBackgroundMainWindows()
    }

    // MARK: - Dynamic Resize & Sheet Safety

    private func schedulePanelResizeIfVisible() {
        guard isVisible else { return }
        DispatchQueue.main.async { [weak self] in
            self?.repositionPanelForUpdatedContentSize()
        }
    }

    private func repositionPanelForUpdatedContentSize() {
        guard !isRepositioningPanel,
              let panel,
              panel.isVisible,
              let hostingController,
              let anchorFrame = activeAnchorFrame,
              let visibleFrame = activeScreenVisibleFrame else {
            return
        }
        isRepositioningPanel = true
        defer { isRepositioningPanel = false }

        let maxAllowedHeight = max(
            240,
            visibleFrame.height - MenuBarPanelPlacement.defaultEdgeMargin * 2 - MenuBarPanelPlacement.defaultTopGap
        )
        let measured = hostingController.sizeThatFits(
            in: CGSize(width: Self.panelWidth, height: maxAllowedHeight)
        )
        let nextSize = NSSize(
            width: Self.panelWidth,
            height: min(maxAllowedHeight, max(160, ceil(measured.height)))
        )
        if let lastAppliedPanelSize,
           abs(lastAppliedPanelSize.width - nextSize.width) <= 1,
           abs(lastAppliedPanelSize.height - nextSize.height) <= 1
        {
            return
        }
        let nextFrame = MenuBarPanelPlacement.panelFrame(
            anchorFrame: anchorFrame,
            panelSize: nextSize,
            screenVisibleFrame: visibleFrame
        )
        lastAppliedPanelSize = nextSize
        panel.setFrame(nextFrame, display: true)
        panel.invalidateShadow()
    }

    private func configureClearRoundedHostView(_ view: NSView) {
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        view.layer?.cornerRadius = Self.panelCornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
    }

    private func statusButtonScreenFrame(_ button: NSStatusBarButton) -> NSRect? {
        guard let buttonWindow = button.window else { return nil }
        let frameInWindow = button.convert(button.bounds, to: nil)
        let frameOnScreen = buttonWindow.convertToScreen(frameInWindow)
        if frameOnScreen.width > 0, frameOnScreen.height > 0 {
            return frameOnScreen
        }
        return buttonWindow.frame
    }

    private var hasAttachedModalOrSheet: Bool {
        if panel?.attachedSheet != nil {
            return true
        }
        if let modal = NSApp.modalWindow, modal.isVisible {
            return true
        }
        return false
    }

    private func installObservers(for panel: MenuBarDropdownPanel) {
        removeObservers()

        // If a SwiftUI sheet (e.g. ShareTextSheet) attaches while OnePane is
        // inactive, suppress any background OnePawMainWindow before activating
        // so the user can type into the sheet without raising the main window.
        sheetObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willBeginSheetNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.prepareAppActivationForAttachedSheet()
            }
        }

        appDeactivateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let activatedApp = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                as? NSRunningApplication
            let isOwnApp = activatedApp?.processIdentifier == ProcessInfo.processInfo.processIdentifier
            Task { @MainActor [weak self] in
                guard let self, !isOwnApp, !self.hasAttachedModalOrSheet else { return }
                self.dismiss()
            }
        }

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isVisible, !self.hasAttachedModalOrSheet else { return }
                let clickPoint = NSEvent.mouseLocation
                if let panelFrame = self.panel?.frame, panelFrame.contains(clickPoint) {
                    return
                }
                if self.isPointInStatusButton(clickPoint) {
                    self.toggleGate.suppressReopen(at: ProcessInfo.processInfo.systemUptime)
                }
                self.dismiss()
            }
        }

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            guard let self, self.isVisible, let panel = self.panel else { return event }
            if self.hasAttachedModalOrSheet {
                return event
            }
            if let eventWindow = event.window {
                if eventWindow === panel
                    || eventWindow.sheetParent === panel
                    || eventWindow.level == .popUpMenu
                {
                    return event
                }
                if eventWindow === self.statusItem?.button?.window {
                    // Let handleStatusButtonClick cleanly toggle closed.
                    return event
                }
            }
            self.dismiss()
            return event
        }
    }

    private func isPointInStatusButton(_ screenPoint: NSPoint) -> Bool {
        guard let button = statusItem?.button,
              let buttonFrame = statusButtonScreenFrame(button) else {
            return false
        }
        return buttonFrame.insetBy(dx: -4, dy: -4).contains(screenPoint)
    }

    private func removeObservers() {
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let sheetObserver {
            NotificationCenter.default.removeObserver(sheetObserver)
            self.sheetObserver = nil
        }
        if let appDeactivateObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appDeactivateObserver)
            self.appDeactivateObserver = nil
        }
    }

    private func prepareAppActivationForAttachedSheet() {
        guard !NSApp.isActive else { return }
        if previousFrontmostApplication == nil {
            let frontmost = NSWorkspace.shared.frontmostApplication
            if frontmost?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                previousFrontmostApplication = frontmost
            }
        }
        let windowsToSuppress = QuickFlashPanelController.backgroundMainWindowsToSuppress(
            isAppActive: false,
            windows: NSApp.windows
        )
        for window in windowsToSuppress {
            if !suppressedBackgroundMainWindows.contains(where: { $0 === window }) {
                suppressedBackgroundMainWindows.append(window)
            }
            window.orderOut(nil)
        }
        _ = NSRunningApplication.current.activate()
    }

    private func restoreSuppressedBackgroundMainWindows() {
        let windows = suppressedBackgroundMainWindows
        let previousApp = previousFrontmostApplication
        suppressedBackgroundMainWindows.removeAll()
        previousFrontmostApplication = nil

        if let previousApp,
           !previousApp.isTerminated,
           previousApp.processIdentifier != ProcessInfo.processInfo.processIdentifier
        {
            _ = previousApp.activate()
        }
        guard !windows.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            for window in windows where !window.isVisible && !NSApp.isActive {
                window.orderBack(nil)
            }
        }
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        guard isVisible, !hasAttachedModalOrSheet else { return }
        // Keep the panel open while a native SwiftUI context menu is tracking.
        let hasActiveContextMenu = NSApp.windows.contains {
            $0.isVisible && $0.level == .popUpMenu
        }
        guard !hasActiveContextMenu else { return }
        if isPointInStatusButton(NSEvent.mouseLocation) {
            toggleGate.suppressReopen(at: ProcessInfo.processInfo.systemUptime)
        }
        dismiss()
    }
}
