public enum MacScrollDirection: String, CaseIterable, Hashable, Sendable {
    case system
    case natural
    case traditional

    public var title: String {
        switch self {
        case .system: "跟随系统"
        case .natural: "自然"
        case .traditional: "传统"
        }
    }

    public func shouldReverse(isNaturallyInverted: Bool) -> Bool {
        switch self {
        case .system: false
        case .natural: !isNaturallyInverted
        case .traditional: isNaturallyInverted
        }
    }
}

public struct MacScrollPreferences: Equatable, Sendable {
    public var isEnabled: Bool
    public var mouseDirection: MacScrollDirection
    public var trackpadDirection: MacScrollDirection

    public init(
        isEnabled: Bool = false,
        mouseDirection: MacScrollDirection = .traditional,
        trackpadDirection: MacScrollDirection = .natural
    ) {
        self.isEnabled = isEnabled
        self.mouseDirection = mouseDirection
        self.trackpadDirection = trackpadDirection
    }

    public var needsEventTap: Bool {
        isEnabled && (mouseDirection != .system || trackpadDirection != .system)
    }

    public func direction(
        sourceProcessID: Int64,
        isContinuous: Bool,
        hasScrollPhase: Bool,
        hasMomentumPhase: Bool
    ) -> MacScrollDirection {
        // Pass through identifiable app-posted events (including events
        // reposted by other remappers), and do not guess ambiguous inputs.
        guard needsEventTap, sourceProcessID == 0 else { return .system }
        switch (isContinuous, hasScrollPhase || hasMomentumPhase) {
        case (false, false): return mouseDirection
        case (true, true): return trackpadDirection
        default: return .system
        }
    }
}
