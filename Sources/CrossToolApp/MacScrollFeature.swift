import AppKit
import ApplicationServices
import CoreGraphics
import CrossToolCore
import Foundation

enum MacScrollStatus: Equatable {
    case disabled
    case followsSystem
    case permissionRequired
    case active
    case unavailable
}

@MainActor
protocol MacScrollEventTapping: AnyObject {
    func apply(
        _ preferences: MacScrollPreferences,
        onInterruption: @escaping @MainActor () -> Void
    ) -> Bool
    func stop()
}

@MainActor
final class MacScrollSettingsModel: ObservableObject {
    private enum Keys {
        static let enabled = "MacScrollOverridesEnabled"
        static let mouse = "MacScrollMouseDirection"
        static let trackpad = "MacScrollTrackpadDirection"
    }

    @Published private(set) var isEnabled: Bool
    @Published private(set) var mouseDirection: MacScrollDirection
    @Published private(set) var trackpadDirection: MacScrollDirection
    @Published private(set) var status: MacScrollStatus = .disabled

    private let defaults: UserDefaults
    private let tap: any MacScrollEventTapping
    private let isAccessibilityTrusted: @MainActor () -> Bool
    private let promptForAccessibility: @MainActor () -> Void

    convenience init(defaults: UserDefaults) {
        self.init(
            defaults: defaults,
            tap: SystemMacScrollEventTap(),
            isAccessibilityTrusted: { AXIsProcessTrusted() },
            promptForAccessibility: {
                let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            }
        )
    }

    init(
        defaults: UserDefaults,
        tap: any MacScrollEventTapping,
        isAccessibilityTrusted: @escaping @MainActor () -> Bool,
        promptForAccessibility: @escaping @MainActor () -> Void
    ) {
        self.defaults = defaults
        self.tap = tap
        self.isAccessibilityTrusted = isAccessibilityTrusted
        self.promptForAccessibility = promptForAccessibility
        let initial = MacScrollPreferences()
        isEnabled = defaults.object(forKey: Keys.enabled) as? Bool ?? initial.isEnabled
        mouseDirection = defaults.string(forKey: Keys.mouse)
            .flatMap(MacScrollDirection.init(rawValue:)) ?? initial.mouseDirection
        trackpadDirection = defaults.string(forKey: Keys.trackpad)
            .flatMap(MacScrollDirection.init(rawValue:)) ?? initial.trackpadDirection
    }

    func setEnabled(_ value: Bool) {
        guard value != isEnabled else { return }
        isEnabled = value
        defaults.set(value, forKey: Keys.enabled)
        refresh()
    }

    func setMouseDirection(_ value: MacScrollDirection) {
        guard value != mouseDirection else { return }
        mouseDirection = value
        defaults.set(value.rawValue, forKey: Keys.mouse)
        refresh()
    }

    func setTrackpadDirection(_ value: MacScrollDirection) {
        guard value != trackpadDirection else { return }
        trackpadDirection = value
        defaults.set(value.rawValue, forKey: Keys.trackpad)
        refresh()
    }

    func requestPermission() {
        if preferences.needsEventTap && !isAccessibilityTrusted() {
            promptForAccessibility()
        }
        refresh()
    }

    func restartAfterWake() {
        guard preferences.needsEventTap else { return }
        // A session tap may still report enabled after wake even if delivery
        // has stopped. Rebuild it, preserving the saved choices.
        tap.stop()
        refresh()
    }

    func refresh() {
        guard isEnabled else {
            tap.stop()
            updateStatus(.disabled)
            return
        }
        guard preferences.needsEventTap else {
            tap.stop()
            updateStatus(.followsSystem)
            return
        }
        guard isAccessibilityTrusted() else {
            tap.stop()
            updateStatus(.permissionRequired)
            return
        }
        let started = tap.apply(preferences) { [weak self] in
            guard let self else { return }
            self.updateStatus(self.isAccessibilityTrusted() ? .unavailable : .permissionRequired)
        }
        updateStatus(started ? .active : .unavailable)
    }

    private var preferences: MacScrollPreferences {
        MacScrollPreferences(
            isEnabled: isEnabled,
            mouseDirection: mouseDirection,
            trackpadDirection: trackpadDirection
        )
    }

    private func updateStatus(_ next: MacScrollStatus) {
        if status != next { status = next }
    }
}

@MainActor
private final class SystemMacScrollEventTap: MacScrollEventTapping {
    private var preferences = MacScrollPreferences()
    private var onInterruption: (@MainActor () -> Void)?
    private var registration: Registration?

    func apply(
        _ preferences: MacScrollPreferences,
        onInterruption: @escaping @MainActor () -> Void
    ) -> Bool {
        if let registration, CFMachPortIsValid(registration.port),
           CGEvent.tapIsEnabled(tap: registration.port) {
            self.preferences = preferences
            self.onInterruption = onInterruption
            return true
        }

        stop()
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(1) << CGEventType.scrollWheel.rawValue,
            callback: { _, type, event, info in
                // The source is installed only on the main run loop. Fail open
                // rather than assume actor isolation on any unexpected thread.
                if let info, Thread.isMainThread {
                    MainActor.assumeIsolated {
                        let owner = Unmanaged<SystemMacScrollEventTap>.fromOpaque(info).takeUnretainedValue()
                        owner.handle(type, event: event)
                    }
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            CFMachPortInvalidate(port)
            return false
        }

        self.preferences = preferences
        self.onInterruption = onInterruption
        registration = Registration(port: port, source: source)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        guard CGEvent.tapIsEnabled(tap: port) else {
            stop()
            return false
        }
        return true
    }

    func stop() {
        registration = nil
        onInterruption = nil
        preferences = MacScrollPreferences()
    }

    private func handle(_ type: CGEventType, event: CGEvent) {
        guard let registration else { return }
        switch type {
        case .scrollWheel:
            let direction = preferences.direction(
                sourceProcessID: event.getIntegerValueField(.eventSourceUnixProcessID),
                isContinuous: event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0,
                hasScrollPhase: event.getIntegerValueField(.scrollWheelEventScrollPhase) != 0,
                hasMomentumPhase: event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0
            )
            guard direction != .system,
                  let appKitEvent = NSEvent(cgEvent: event),
                  direction.shouldReverse(isNaturallyInverted: appKitEvent.isDirectionInvertedFromDevice)
            else { return }
            MacScrollEventTransform.reverseDeltas(in: event)
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if type == .tapDisabledByTimeout, AXIsProcessTrusted() {
                CGEvent.tapEnable(tap: registration.port, enable: true)
                if CGEvent.tapIsEnabled(tap: registration.port) { return }
            }
            // Invalidation and UI publication cannot re-enter the tap callback.
            DispatchQueue.main.async { [weak self, weak registration] in
                guard let self, let registration, self.registration === registration else { return }
                let report = self.onInterruption
                self.stop()
                report?()
            }
        default:
            break
        }
    }

    private final class Registration {
        let port: CFMachPort
        let source: CFRunLoopSource

        init(port: CFMachPort, source: CFRunLoopSource) {
            self.port = port
            self.source = source
        }

        deinit {
            // Invalidating removes the run-loop source and its unretained
            // callback context before the owner can receive any more events.
            CFRunLoopSourceInvalidate(source)
            CFMachPortInvalidate(port)
        }
    }
}

enum MacScrollEventTransform {
    static func reverseDeltas(in event: CGEvent) {
        let lineY = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        let lineX = event.getIntegerValueField(.scrollWheelEventDeltaAxis2)
        let pointY = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
        let pointX = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)
        let fixedY = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        let fixedX = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2)
        var acceleratedY = 0.0
        var acceleratedX = 0.0
        if #available(macOS 15, *) {
            acceleratedY = event.getDoubleValueField(.scrollWheelEventAcceleratedDeltaAxis1)
            acceleratedX = event.getDoubleValueField(.scrollWheelEventAcceleratedDeltaAxis2)
        }

        guard lineY != Int64.min, lineX != Int64.min, pointY != Int64.min, pointX != Int64.min,
              fixedY.isFinite, fixedX.isFinite, acceleratedY.isFinite, acceleratedX.isFinite else { return }

        // Line writes recompute some of the other representations. Write
        // line, then fixed, then point to preserve each original magnitude.
        // Raw device values, flags, and scroll/momentum phases stay intact.
        event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: -lineY)
        event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: -lineX)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -fixedY)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: -fixedX)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: -pointY)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: -pointX)
        if #available(macOS 15, *) {
            if acceleratedY != 0 {
                event.setDoubleValueField(.scrollWheelEventAcceleratedDeltaAxis1, value: -acceleratedY)
            }
            if acceleratedX != 0 {
                event.setDoubleValueField(.scrollWheelEventAcceleratedDeltaAxis2, value: -acceleratedX)
            }
        }
    }
}
