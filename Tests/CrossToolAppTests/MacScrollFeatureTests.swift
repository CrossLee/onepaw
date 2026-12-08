import CoreGraphics
import CrossToolCore
import Foundation
import Testing
@testable import CrossToolApp

@Suite("Mac scroll direction policy")
struct MacScrollDirectionTests {
    @Test("An explicit direction compares against the direction of this event")
    func reverseOnlyWhenNecessary() {
        #expect(!MacScrollDirection.system.shouldReverse(isNaturallyInverted: false))
        #expect(!MacScrollDirection.system.shouldReverse(isNaturallyInverted: true))
        #expect(MacScrollDirection.natural.shouldReverse(isNaturallyInverted: false))
        #expect(!MacScrollDirection.natural.shouldReverse(isNaturallyInverted: true))
        #expect(!MacScrollDirection.traditional.shouldReverse(isNaturallyInverted: false))
        #expect(MacScrollDirection.traditional.shouldReverse(isNaturallyInverted: true))
    }

    @Test("Wheel and touch-gesture scrolling use independent choices even when interleaved")
    func independentDirections() {
        let preferences = MacScrollPreferences(
            isEnabled: true,
            mouseDirection: .natural,
            trackpadDirection: .traditional
        )

        #expect(direction(preferences) == .natural)
        #expect(direction(preferences, continuous: true, phase: true) == .traditional)
        #expect(direction(preferences) == .natural)
        #expect(direction(preferences, continuous: true, momentum: true) == .traditional)
    }

    @Test("Unknown, inactive, and application-generated scrolling is left unchanged")
    func passThrough() {
        let active = MacScrollPreferences(isEnabled: true)
        let disabled = MacScrollPreferences(isEnabled: false)

        #expect(direction(active, continuous: true) == .system)
        #expect(direction(active, phase: true) == .system)
        #expect(direction(active, momentum: true) == .system)
        #expect(direction(active, pid: 123) == .system)
        #expect(direction(active, pid: 123, continuous: true, phase: true) == .system)
        #expect(direction(disabled) == .system)
        #expect(direction(disabled, continuous: true, phase: true) == .system)
    }

    @Test("Only an enabled override needs an event tap")
    func tapRequirement() {
        #expect(!MacScrollPreferences().needsEventTap)
        #expect(!MacScrollPreferences(
            isEnabled: true,
            mouseDirection: .system,
            trackpadDirection: .system
        ).needsEventTap)
        #expect(MacScrollPreferences(
            isEnabled: true,
            mouseDirection: .traditional,
            trackpadDirection: .system
        ).needsEventTap)
        #expect(MacScrollPreferences(
            isEnabled: true,
            mouseDirection: .system,
            trackpadDirection: .natural
        ).needsEventTap)
    }

    private func direction(
        _ preferences: MacScrollPreferences,
        pid: Int64 = 0,
        continuous: Bool = false,
        phase: Bool = false,
        momentum: Bool = false
    ) -> MacScrollDirection {
        preferences.direction(
            sourceProcessID: pid,
            isContinuous: continuous,
            hasScrollPhase: phase,
            hasMomentumPhase: momentum
        )
    }
}

@MainActor
@Suite("Mac scroll settings")
struct MacScrollSettingsModelTests {
    @Test("The first launch is opt-in and a saved preference does not install a tap during init")
    func optIn() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let tap = FakeMacScrollEventTap()
        let permission = FakeMacScrollPermission(isTrusted: true)
        let model = makeModel(defaults, tap: tap, permission: permission)

        #expect(!model.isEnabled)
        #expect(model.mouseDirection == .traditional)
        #expect(model.trackpadDirection == .natural)
        #expect(model.status == .disabled)
        #expect(tap.applied.isEmpty)

        model.setEnabled(true)

        let nextTap = FakeMacScrollEventTap()
        let next = makeModel(defaults, tap: nextTap, permission: permission)
        #expect(next.isEnabled)
        #expect(nextTap.applied.isEmpty)
        next.refresh()
        #expect(next.status == .active)
    }

    @Test("Both choices persist independently across relaunch and master switch changes")
    func directionsPersist() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let tap = FakeMacScrollEventTap()
        let permission = FakeMacScrollPermission(isTrusted: true)
        let model = makeModel(defaults, tap: tap, permission: permission)

        model.setMouseDirection(.natural)
        model.setTrackpadDirection(.traditional)
        #expect(tap.applied.isEmpty)
        model.setEnabled(true)
        #expect(tap.applied.last == MacScrollPreferences(
            isEnabled: true,
            mouseDirection: .natural,
            trackpadDirection: .traditional
        ))
        model.setEnabled(false)

        let next = makeModel(defaults, tap: FakeMacScrollEventTap(), permission: permission)
        #expect(!next.isEnabled)
        #expect(next.mouseDirection == .natural)
        #expect(next.trackpadDirection == .traditional)
        #expect(!tap.isRunning)
    }

    @Test("The tap is not installed until Accessibility is granted and stops when revoked")
    func permissionTransition() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let tap = FakeMacScrollEventTap()
        let permission = FakeMacScrollPermission(isTrusted: false)
        let model = makeModel(defaults, tap: tap, permission: permission)

        model.setEnabled(true)
        #expect(model.status == .permissionRequired)
        #expect(!tap.isRunning)
        #expect(tap.applied.isEmpty)
        #expect(permission.promptCount == 0)

        model.requestPermission()
        #expect(permission.promptCount == 1)
        #expect(model.status == .permissionRequired)
        #expect(tap.applied.isEmpty)

        permission.isTrusted = true
        model.refresh()
        #expect(model.status == .active)
        #expect(tap.isRunning)

        permission.isTrusted = false
        model.refresh()
        #expect(model.status == .permissionRequired)
        #expect(!tap.isRunning)
        #expect(model.isEnabled)
        #expect(permission.promptCount == 1)
    }

    @Test("Following the system for both inputs immediately releases an active tap")
    func noTapForSystemDirections() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let tap = FakeMacScrollEventTap()
        let permission = FakeMacScrollPermission(isTrusted: true)
        let model = makeModel(defaults, tap: tap, permission: permission)

        model.setEnabled(true)
        model.setMouseDirection(.system)
        #expect(model.status == .active)
        #expect(tap.isRunning)
        model.setTrackpadDirection(.system)
        #expect(model.status == .followsSystem)
        #expect(!tap.isRunning)
        #expect(model.isEnabled)

        permission.isTrusted = false
        model.refresh()
        #expect(model.status == .followsSystem)
        #expect(permission.promptCount == 0)
    }

    @Test("A failed event-tap start can be retried without losing the user's choices")
    func tapFailureAndRetry() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let tap = FakeMacScrollEventTap()
        tap.canApply = false
        let permission = FakeMacScrollPermission(isTrusted: true)
        let model = makeModel(defaults, tap: tap, permission: permission)

        model.setMouseDirection(.natural)
        model.setEnabled(true)
        #expect(model.status == .unavailable)
        #expect(!tap.isRunning)

        tap.canApply = true
        model.refresh()
        #expect(model.status == .active)
        #expect(tap.isRunning)
        #expect(tap.applied.last?.mouseDirection == .natural)
    }

    @Test("Wake rebuilds the enabled tap but leaves disabled settings alone")
    func wakeRebuildsTap() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let tap = FakeMacScrollEventTap()
        let model = makeModel(defaults, tap: tap, permission: FakeMacScrollPermission(isTrusted: true))

        model.restartAfterWake()
        #expect(tap.actions.isEmpty)

        model.setEnabled(true)
        model.restartAfterWake()
        #expect(tap.actions == ["apply", "stop", "apply"])
        #expect(tap.applied == [MacScrollPreferences(isEnabled: true), MacScrollPreferences(isEnabled: true)])
        #expect(model.status == .active)
    }

    private func makeDefaults() throws -> (UserDefaults, String) {
        let suiteName = "MacScrollFeatureTests.\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName: suiteName)), suiteName)
    }

    private func makeModel(
        _ defaults: UserDefaults,
        tap: FakeMacScrollEventTap,
        permission: FakeMacScrollPermission
    ) -> MacScrollSettingsModel {
        MacScrollSettingsModel(
            defaults: defaults,
            tap: tap,
            isAccessibilityTrusted: { permission.isTrusted },
            promptForAccessibility: { permission.promptCount += 1 }
        )
    }
}

@MainActor
private final class FakeMacScrollEventTap: MacScrollEventTapping {
    var canApply = true
    private(set) var applied: [MacScrollPreferences] = []
    private(set) var isRunning = false
    private(set) var actions: [String] = []

    func apply(
        _ preferences: MacScrollPreferences,
        onInterruption: @escaping @MainActor () -> Void
    ) -> Bool {
        actions.append("apply")
        applied.append(preferences)
        isRunning = canApply
        return canApply
    }

    func stop() {
        actions.append("stop")
        isRunning = false
    }
}

@MainActor
private final class FakeMacScrollPermission {
    var isTrusted: Bool
    var promptCount = 0

    init(isTrusted: Bool) {
        self.isTrusted = isTrusted
    }
}

@MainActor
@Suite("Mac scroll event transform")
struct MacScrollEventTransformTests {
    @Test("All delivered X/Y deltas invert together while raw input and event metadata stay intact")
    func directionChangePreservesEventMetadata() throws {
        let event = try #require(CGEvent(
            scrollWheelEvent2Source: nil,
            units: .pixel,
            wheelCount: 2,
            wheel1: 13,
            wheel2: -9,
            wheel3: 0
        ))
        let integerFields: [CGEventField] = [
            .scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2,
            .scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2,
        ]
        var fractionalFields: [CGEventField] = [
            .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2,
        ]
        var expectedFractions = [1.25, -2.5]
        var rawFields: [CGEventField] = []
        var expectedRaw: [Double] = []
        if #available(macOS 15, *) {
            fractionalFields += [.scrollWheelEventAcceleratedDeltaAxis1, .scrollWheelEventAcceleratedDeltaAxis2]
            expectedFractions += [3.75, -4.25]
            rawFields = [.scrollWheelEventRawDeltaAxis1, .scrollWheelEventRawDeltaAxis2]
            expectedRaw = [5.5, -6.75]
        }
        let preservedFields: [CGEventField] = [
            .scrollWheelEventScrollPhase, .scrollWheelEventMomentumPhase,
            .scrollWheelEventIsContinuous,
        ]
        for (field, value) in zip(integerFields, [Int64(3), -4, 17, -21]) {
            event.setIntegerValueField(field, value: value)
        }
        for (field, value) in zip(fractionalFields, expectedFractions) {
            event.setDoubleValueField(field, value: value)
        }
        for (field, value) in zip(preservedFields, [Int64(2), 1, 1]) {
            event.setIntegerValueField(field, value: value)
        }
        for (field, value) in zip(rawFields, expectedRaw) {
            event.setDoubleValueField(field, value: value)
        }
        event.flags = [.maskShift, .maskAlternate]
        event.timestamp = 42_000
        let integers = integerFields.map { event.getIntegerValueField($0) }
        let fractional = fractionalFields.map { event.getDoubleValueField($0) }
        let preserved = preservedFields.map { event.getIntegerValueField($0) }
        let raw = rawFields.map { event.getDoubleValueField($0) }
        #expect(integers == [3, -4, 17, -21])
        #expect(fractional == expectedFractions)
        #expect(raw == expectedRaw)

        MacScrollEventTransform.reverseDeltas(in: event)

        #expect(integerFields.map { event.getIntegerValueField($0) } == integers.map { -$0 })
        #expect(fractionalFields.map { event.getDoubleValueField($0) } == fractional.map { -$0 })
        #expect(preservedFields.map { event.getIntegerValueField($0) } == preserved)
        #expect(rawFields.map { event.getDoubleValueField($0) } == raw)
        #expect(event.flags == [.maskShift, .maskAlternate])
        #expect(event.timestamp == 42_000)
        #expect(event.type == .scrollWheel)
    }
}
