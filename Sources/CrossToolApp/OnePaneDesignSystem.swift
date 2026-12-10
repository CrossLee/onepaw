import AppKit
import Darwin
import ImageIO
import SwiftUI

/// Warm Espresso Modular design tokens for 一镜 (OnePane 2.0).
/// Strictly minimal, high-craft dark translucent glass surfaces with zero decorative noise.
enum OnePaneTheme {
    // Primary semantic palette (low-saturation jewel accents on warm dark glass)
    static let gold = Color(red: 0.941, green: 0.722, blue: 0.341)       // #F0B857
    static let goldSoft = Color(red: 0.941, green: 0.722, blue: 0.341).opacity(0.18)
    static let goldBorder = Color(red: 0.941, green: 0.722, blue: 0.341).opacity(0.36)
    static let emerald = Color(red: 0.212, green: 0.788, blue: 0.510)    // #36C982
    static let amber = Color(red: 0.886, green: 0.608, blue: 0.349)      // #E29B59
    static let sandGold = Color(red: 0.906, green: 0.784, blue: 0.451)   // #E7C873
    static let sky = Color(red: 0.333, green: 0.553, blue: 0.910)        // #558DE8
    static let cyan = Color(red: 0.282, green: 0.722, blue: 0.816)       // #48B8D0
    static let bronze = Color(red: 0.847, green: 0.635, blue: 0.369)     // #D8A25E
    static let danger = Color(red: 0.941, green: 0.369, blue: 0.369)     // #F05E5E

    // Warm translucent surfaces
    static let shellTop = Color(red: 0.212, green: 0.173, blue: 0.082).opacity(0.84)
    static let shellMid = Color(red: 0.118, green: 0.106, blue: 0.082).opacity(0.90)
    static let shellBottom = Color(red: 0.071, green: 0.071, blue: 0.075).opacity(0.95)

    static let tileFill = Color(red: 1.0, green: 0.973, blue: 0.918).opacity(0.055)
    static let tileHover = Color(red: 1.0, green: 0.973, blue: 0.918).opacity(0.095)
    static let tileBorder = Color(red: 1.0, green: 0.965, blue: 0.878).opacity(0.088)
    static let tileBorderHover = Color(red: 1.0, green: 0.941, blue: 0.784).opacity(0.22)
    static let pillFill = Color(red: 1.0, green: 0.973, blue: 0.910).opacity(0.09)
    static let hairline = Color(red: 1.0, green: 0.961, blue: 0.878).opacity(0.075)

    // Warm ivory ink ramp
    static let ink1 = Color(red: 0.988, green: 0.976, blue: 0.949).opacity(0.95)
    static let ink2 = Color(red: 0.922, green: 0.890, blue: 0.831).opacity(0.68)
    static let ink3 = Color(red: 0.863, green: 0.824, blue: 0.753).opacity(0.45)

    static let shellGradient = LinearGradient(
        stops: [
            .init(color: shellTop, location: 0.0),
            .init(color: shellMid, location: 0.34),
            .init(color: shellBottom, location: 1.0),
        ],
        startPoint: .top,
        endPoint: .bottom
    )
}

/// Native macOS frosted glass material backed by `NSVisualEffectView`.
struct WarmVisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var cornerRadius: CGFloat = 0

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        applyCornerMask(to: view)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        if nsView.material != material {
            nsView.material = material
        }
        if nsView.blendingMode != blendingMode {
            nsView.blendingMode = blendingMode
        }
        if nsView.state != .active {
            nsView.state = .active
        }
        applyCornerMask(to: nsView)
    }

    private func applyCornerMask(to view: NSVisualEffectView) {
        if cornerRadius > 0 {
            view.wantsLayer = true
            if view.layer?.backgroundColor != NSColor.clear.cgColor {
                view.layer?.backgroundColor = NSColor.clear.cgColor
            }
            if view.layer?.cornerRadius != cornerRadius {
                view.layer?.cornerRadius = cornerRadius
                view.layer?.cornerCurve = .continuous
                view.layer?.masksToBounds = true
                view.maskImage = Self.cachedRoundedMaskImage(cornerRadius: cornerRadius)
            } else if view.maskImage == nil {
                view.maskImage = Self.cachedRoundedMaskImage(cornerRadius: cornerRadius)
            }
        } else if view.maskImage != nil || view.layer?.cornerRadius != 0 {
            view.maskImage = nil
            view.layer?.cornerRadius = 0
            view.layer?.masksToBounds = false
        }
    }

    @MainActor
    private static var maskImageCache: [CGFloat: NSImage] = [:]

    @MainActor
    private static func cachedRoundedMaskImage(cornerRadius: CGFloat) -> NSImage {
        let key = round(cornerRadius * 2) / 2
        if let cached = maskImageCache[key] {
            return cached
        }
        let image = makeRoundedMaskImage(cornerRadius: key)
        maskImageCache[key] = image
        return image
    }

    private static func makeRoundedMaskImage(cornerRadius: CGFloat) -> NSImage {
        let radius = max(1, cornerRadius)
        let edgeLength = radius * 2 + 2
        let size = NSSize(width: edgeLength, height: edgeLength)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(
            top: radius,
            left: radius,
            bottom: radius,
            right: radius
        )
        image.resizingMode = .stretch
        return image
    }
}

/// Static, Equatable Warm Espresso backdrop rasterized once to a GPU texture.
/// Avoids a live behind-window `NSVisualEffectView` blur behind opaque scrolling
/// content, keeping scroll and resize frame times locked on high-DPI displays.
struct WarmGlassBackdrop: View, Equatable {
    var material: NSVisualEffectView.Material = .underWindowBackground

    var body: some View {
        ZStack {
            Color(red: 0.08, green: 0.075, blue: 0.065)
            OnePaneTheme.shellGradient
            RadialGradient(
                colors: [
                    OnePaneTheme.gold.opacity(0.14),
                    Color.clear,
                ],
                center: UnitPoint(x: 0.25, y: 0.0),
                startRadius: 10,
                endRadius: 340
            )
        }
        .drawingGroup()
        .allowsHitTesting(false)
    }
}

/// Full-window Warm Espresso translucent backdrop with top golden-amber glow fading to deep charcoal.
struct WarmGlassSurface<Content: View>: View {
    var cornerRadius: CGFloat = 20
    var showsBorder: Bool = true
    @ViewBuilder let content: Content

    init(
        cornerRadius: CGFloat = 20,
        showsBorder: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.showsBorder = showsBorder
        self.content = content()
    }

    var body: some View {
        content
            .background {
                ZStack {
                    WarmVisualEffectView(cornerRadius: cornerRadius)
                    OnePaneTheme.shellGradient
                    RadialGradient(
                        colors: [
                            OnePaneTheme.gold.opacity(0.14),
                            Color.clear,
                        ],
                        center: UnitPoint(x: 0.25, y: 0.0),
                        startRadius: 10,
                        endRadius: 340
                    )
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                if showsBorder {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color(red: 1.0, green: 0.96, blue: 0.87).opacity(0.18),
                                    OnePaneTheme.tileBorder,
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1
                        )
                        .allowsHitTesting(false)
                }
            }
            .preferredColorScheme(.dark)
    }
}

/// Tactile warm smoky Bento tile with hover specular lift.
struct WarmBentoTile<Content: View>: View {
    var padding: EdgeInsets = EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)
    var cornerRadius: CGFloat = 14
    var interactive: Bool = false
    var isSelected: Bool = false
    @ViewBuilder let content: Content

    @State private var isHovering = false

    init(
        padding: EdgeInsets = EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14),
        cornerRadius: CGFloat = 14,
        interactive: Bool = false,
        isSelected: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.padding = padding
        self.cornerRadius = cornerRadius
        self.interactive = interactive
        self.isSelected = isSelected
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(fillColor)
            )
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .onHover { hovering in
                guard interactive else { return }
                isHovering = hovering
            }
    }

    private var fillColor: Color {
        if isSelected { return OnePaneTheme.goldSoft }
        return (interactive && isHovering) ? OnePaneTheme.tileHover : OnePaneTheme.tileFill
    }

    private var borderColor: Color {
        if isSelected { return OnePaneTheme.goldBorder }
        return (interactive && isHovering) ? OnePaneTheme.tileBorderHover : OnePaneTheme.tileBorder
    }
}

/// Compact monospace badge pill (used for shortcuts, status, metrics).
struct WarmPillBadge: View {
    let text: String
    var foreground: Color = OnePaneTheme.ink2
    var background: Color = OnePaneTheme.pillFill

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundStyle(foreground)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(background)
            )
    }
}

/// Tactile macOS keycap badge (e.g. `⌥ Space`, `⌃⇧1`, `↵`).
struct WarmKeycap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundStyle(OnePaneTheme.ink2)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color(red: 1.0, green: 0.97, blue: 0.91).opacity(0.08))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color(red: 1.0, green: 0.95, blue: 0.85).opacity(0.14), lineWidth: 1)
            }
    }
}

/// Circular glowing ring button (used for quick link copy & QR code).
struct WarmRingButton: View {
    let systemImage: String
    var accent: Color = OnePaneTheme.emerald
    var isPrimary: Bool = true
    var size: CGFloat = 35
    let help: String
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.42, weight: .medium))
                .foregroundStyle(OnePaneTheme.ink1)
                .frame(width: size, height: size)
                .background(
                    Circle().fill(
                        isPrimary
                            ? accent.opacity(isHovering ? 0.22 : 0.10)
                            : Color(red: 1.0, green: 0.97, blue: 0.91).opacity(isHovering ? 0.12 : 0.04)
                    )
                )
                .overlay {
                    Circle().strokeBorder(
                        isPrimary
                            ? accent
                            : Color(red: 1.0, green: 0.97, blue: 0.91).opacity(isHovering ? 0.34 : 0.22),
                        lineWidth: 1.8
                    )
                    .allowsHitTesting(false)
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { isHovering = $0 }
    }
}

/// Three-state inline tactile pill toggle inside a Bento tile.
struct WarmTriToggle<Option: Hashable>: View {
    let options: [(title: String, value: Option)]
    @Binding var selection: Option
    var onSelect: ((Option) -> Void)?

    var body: some View {
        HStack(spacing: 5) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let isSelected = option.value == selection
                Button {
                    selection = option.value
                    onSelect?(option.value)
                } label: {
                    Text(option.title)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isSelected ? Color.white : OnePaneTheme.ink2)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(
                                    isSelected
                                        ? Color(red: 0.918, green: 0.729, blue: 0.384).opacity(0.28)
                                        : Color(red: 1.0, green: 0.973, blue: 0.918).opacity(0.07)
                                )
                        )
                        .overlay {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(OnePaneTheme.goldBorder, lineWidth: 0.75)
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Signature 一镜 (OnePane) "方镜斜光" vector mark used in the Top Bar, Menu Bar Hero, and Flash Bar.
struct WarmSunMark: View {
    var size: CGFloat = 24

    var body: some View {
        let scale = size / 18.0
        ZStack {
            RoundedRectangle(cornerRadius: 3.8 * scale, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color(red: 1.0, green: 0.878, blue: 0.569),
                            OnePaneTheme.gold,
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: max(1.3, 1.65 * scale)
                )
                .frame(width: 13.2 * scale, height: 13.2 * scale)

            Path { path in
                path.move(to: CGPoint(x: 5.4 * scale, y: 10.6 * scale))
                path.addLine(to: CGPoint(x: 10.6 * scale, y: 5.4 * scale))
            }
            .stroke(
                OnePaneTheme.ink1,
                style: StrokeStyle(lineWidth: max(1.2, 1.55 * scale), lineCap: .round)
            )

            Path { path in
                path.move(to: CGPoint(x: 8.6 * scale, y: 12.2 * scale))
                path.addLine(to: CGPoint(x: 12.2 * scale, y: 8.6 * scale))
            }
            .stroke(
                OnePaneTheme.gold.opacity(0.9),
                style: StrokeStyle(lineWidth: max(1.1, 1.45 * scale), lineCap: .round)
            )
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Pure SwiftUI Micro-Visuals for Bento Cards

struct WarmEqualizerBars: View {
    let levels: [CGFloat]
    var color: Color = OnePaneTheme.emerald
    var height: CGFloat = 18

    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(
                        level > 0.28
                            ? AnyShapeStyle(
                                LinearGradient(
                                    colors: [color.opacity(0.98), color.opacity(0.65)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            : AnyShapeStyle(color.opacity(0.32))
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: max(3, height * level))
            }
        }
        .frame(height: height, alignment: .bottom)
    }
}

struct WarmSparkline: View {
    let points: [CGFloat]
    var color: Color = OnePaneTheme.amber
    var fillArea: Bool = false
    var height: CGFloat = 18

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let step = points.count > 1 ? w / CGFloat(points.count - 1) : w

            let linePath = Path { path in
                for (index, value) in points.enumerated() {
                    let x = CGFloat(index) * step
                    let y = h - (max(0.05, min(0.95, value)) * h)
                    if index == 0 {
                        path.move(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                }
            }

            let areaPath = Path { path in
                for (index, value) in points.enumerated() {
                    let x = CGFloat(index) * step
                    let y = h - (max(0.05, min(0.95, value)) * h)
                    if index == 0 {
                        path.move(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                }
                path.addLine(to: CGPoint(x: w, y: h))
                path.addLine(to: CGPoint(x: 0, y: h))
                path.closeSubpath()
            }

            if fillArea {
                areaPath.fill(
                    LinearGradient(
                        colors: [color.opacity(0.24), color.opacity(0.0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }

            linePath.stroke(
                color,
                style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
            )
        }
        .frame(height: height)
    }
}

struct WarmThermalLevelBar: View {
    var fraction: CGFloat = 0.72
    var color: Color = OnePaneTheme.sandGold
    var height: CGFloat = 16

    var body: some View {
        GeometryReader { geo in
            let clamped = max(0.08, min(1.0, fraction))
            let barWidth = geo.size.width * clamped
            VStack(alignment: .leading, spacing: 0) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(color)
                    .frame(width: barWidth, height: 3)
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [color.opacity(0.32), color.opacity(0.0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: barWidth, height: max(4, height - 3))
            }
        }
        .frame(height: height)
    }
}

// MARK: - Warm Espresso Unified Interactive Controls

enum WarmButtonRole {
    case primary
    case secondary
    case destructive
    case ghost
}

/// Unified tactile Warm Espresso button with full-frame hit testing and hover feedback.
struct WarmActionButton: View {
    let title: String
    var systemImage: String? = nil
    var role: WarmButtonRole = .secondary
    var isWorking: Bool = false
    var isDisabled: Bool = false
    var minWidth: CGFloat? = nil
    var compact: Bool = false
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isWorking {
                    ProgressView()
                        .controlSize(.small)
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
                }
                Text(title)
                    .font(.system(size: compact ? 12 : 12.5, weight: role == .primary ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, compact ? 10 : 14)
            .padding(.vertical, compact ? 5.5 : 7.5)
            .frame(minWidth: minWidth)
            .background(
                RoundedRectangle(cornerRadius: compact ? 7.5 : 9, style: .continuous)
                    .fill(backgroundColor)
            )
            .overlay {
                if let borderColor {
                    RoundedRectangle(cornerRadius: compact ? 7.5 : 9, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: compact ? 7.5 : 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.42 : 1.0)
        .onHover { isHovering = $0 }
    }

    private var foregroundColor: Color {
        switch role {
        case .primary:
            return Color.white
        case .secondary:
            return isHovering ? OnePaneTheme.ink1 : OnePaneTheme.ink2
        case .destructive:
            return OnePaneTheme.danger
        case .ghost:
            return isHovering ? OnePaneTheme.gold : OnePaneTheme.ink2
        }
    }

    private var backgroundColor: Color {
        switch role {
        case .primary:
            return isHovering ? OnePaneTheme.gold.opacity(0.34) : OnePaneTheme.gold.opacity(0.22)
        case .secondary:
            return isHovering ? OnePaneTheme.tileHover : OnePaneTheme.tileFill
        case .destructive:
            return isHovering ? OnePaneTheme.danger.opacity(0.24) : OnePaneTheme.danger.opacity(0.13)
        case .ghost:
            return isHovering ? Color.white.opacity(0.07) : Color.clear
        }
    }

    private var borderColor: Color? {
        switch role {
        case .primary:
            return OnePaneTheme.gold.opacity(isHovering ? 0.65 : 0.46)
        case .secondary:
            return isHovering ? OnePaneTheme.tileBorderHover : OnePaneTheme.tileBorder
        case .destructive:
            return OnePaneTheme.danger.opacity(isHovering ? 0.50 : 0.30)
        case .ghost:
            return nil
        }
    }
}

/// Compact rounded square icon button for table rows and card headers.
struct WarmIconButton: View {
    let systemImage: String
    var tint: Color = OnePaneTheme.ink2
    var isDestructive: Bool = false
    var isDisabled: Bool = false
    var size: CGFloat = 28
    let help: String
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(resolvedForeground)
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(resolvedBackground)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(
                            isHovering ? (isDestructive ? OnePaneTheme.danger.opacity(0.35) : OnePaneTheme.tileBorderHover) : OnePaneTheme.tileBorder.opacity(0.6),
                            lineWidth: 1
                        )
                        .allowsHitTesting(false)
                }
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.38 : 1.0)
        .help(help)
        .accessibilityLabel(help)
        .onHover { isHovering = $0 }
    }

    private var resolvedForeground: Color {
        if isDestructive {
            return OnePaneTheme.danger.opacity(isHovering ? 1.0 : 0.85)
        }
        return isHovering ? OnePaneTheme.ink1 : tint
    }

    private var resolvedBackground: Color {
        if isDestructive {
            return isHovering ? OnePaneTheme.danger.opacity(0.18) : Color.white.opacity(0.04)
        }
        return isHovering ? Color.white.opacity(0.10) : Color.white.opacity(0.04)
    }
}

/// Warm Espresso segmented switcher replacing system `.pickerStyle(.segmented)`.
struct WarmSegmentedControl<Option: Hashable>: View {
    let options: [(title: String, value: Option, isDisabled: Bool)]
    @Binding var selection: Option
    var fullWidth: Bool = false

    init(
        options: [(title: String, value: Option)],
        selection: Binding<Option>,
        fullWidth: Bool = false
    ) {
        self.options = options.map { ($0.title, $0.value, false) }
        self._selection = selection
        self.fullWidth = fullWidth
    }

    init(
        optionsWithState: [(title: String, value: Option, isDisabled: Bool)],
        selection: Binding<Option>,
        fullWidth: Bool = false
    ) {
        self.options = optionsWithState
        self._selection = selection
        self.fullWidth = fullWidth
    }

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                WarmSegmentItem(
                    title: option.title,
                    isSelected: option.value == selection,
                    isDisabled: option.isDisabled,
                    fullWidth: fullWidth
                ) {
                    selection = option.value
                }
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.black.opacity(0.26))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(OnePaneTheme.tileBorder, lineWidth: 1)
                .allowsHitTesting(false)
        }
    }
}

private struct WarmSegmentItem: View {
    let title: String
    let isSelected: Bool
    let isDisabled: Bool
    let fullWidth: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.white : (isHovering ? OnePaneTheme.ink1 : OnePaneTheme.ink2))
                .lineLimit(1)
                .padding(.horizontal, 13)
                .padding(.vertical, 6.5)
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .background(
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .fill(isSelected ? OnePaneTheme.goldSoft : (isHovering ? Color.white.opacity(0.05) : Color.clear))
                )
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                            .strokeBorder(OnePaneTheme.goldBorder, lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.38 : 1.0)
        .onHover { isHovering = $0 }
    }
}

/// Warm Espresso full-area custom dropdown menu backed by native AppKit `NSMenu`
/// so 100% of the wireframe box opens the menu immediately on click.
struct WarmDropdownMenu<Option: Hashable>: View {
    let selectedTitle: String
    let options: [(title: String, value: Option)]
    let selection: Option
    var isDisabled: Bool = false
    var leadingLabel: String? = nil
    let onSelect: (Option) -> Void

    @State private var isHovering = false

    private var selectedIndex: Int? {
        options.firstIndex(where: { $0.value == selection })
    }

    var body: some View {
        HStack(spacing: 8) {
            if let leadingLabel {
                Text(leadingLabel)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(OnePaneTheme.ink3)
            }
            Text(selectedTitle)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(OnePaneTheme.ink1)
                .lineLimit(1)
            Spacer(minLength: 6)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(isHovering ? OnePaneTheme.gold : OnePaneTheme.ink3)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8.5)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isHovering ? OnePaneTheme.tileHover : OnePaneTheme.tileFill)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(isHovering ? OnePaneTheme.tileBorderHover : OnePaneTheme.tileBorder, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .overlay {
            WarmDropdownClickBridge(
                titles: options.map(\.title),
                selectedIndex: selectedIndex,
                isDisabled: isDisabled,
                onSelectIndex: { idx in
                    guard idx >= 0, idx < options.count else { return }
                    onSelect(options[idx].value)
                },
                onHoverChanged: { hovering in
                    isHovering = hovering
                }
            )
        }
        .opacity(isDisabled ? 0.45 : 1.0)
    }
}

private struct WarmDropdownClickBridge: NSViewRepresentable {
    let titles: [String]
    let selectedIndex: Int?
    let isDisabled: Bool
    let onSelectIndex: (Int) -> Void
    let onHoverChanged: (Bool) -> Void

    func makeNSView(context: Context) -> WarmDropdownTriggerNSView {
        let view = WarmDropdownTriggerNSView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ nsView: WarmDropdownTriggerNSView, context: Context) {
        nsView.titles = titles
        nsView.selectedIndex = selectedIndex
        nsView.isDisabled = isDisabled
        nsView.onSelectIndex = onSelectIndex
        nsView.onHoverChanged = onHoverChanged
    }
}

private final class WarmDropdownTriggerNSView: NSView {
    var titles: [String] = []
    var selectedIndex: Int?
    var isDisabled: Bool = false
    var onSelectIndex: ((Int) -> Void)?
    var onHoverChanged: ((Bool) -> Void)?

    private var trackingArea: NSTrackingArea?

    override var isFlipped: Bool { true }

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

    override func mouseEntered(with event: NSEvent) {
        guard !isDisabled else { return }
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }

    override func mouseDown(with event: NSEvent) {
        guard !isDisabled, !titles.isEmpty else { return }
        let menu = NSMenu()
        menu.minimumWidth = max(bounds.width, 160)
        menu.autoenablesItems = false
        for (index, title) in titles.enumerated() {
            let item = NSMenuItem(
                title: title,
                action: #selector(handleMenuSelection(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.tag = index
            item.state = (index == selectedIndex) ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height + 4), in: self)
        onHoverChanged?(false)
    }

    @objc private func handleMenuSelection(_ sender: NSMenuItem) {
        onSelectIndex?(sender.tag)
    }
}

/// Recessed Warm Espresso text well for editable and read-only text areas.
struct WarmTextWell<Content: View>: View {
    var minHeight: CGFloat = 200
    var isEditable: Bool = true
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(minHeight: minHeight, alignment: .topLeading)
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.black.opacity(isEditable ? 0.24 : 0.18))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(OnePaneTheme.tileBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}

/// Tactile Warm Espresso numeric stepper replacing legacy macOS Stepper.
struct WarmStepperControl: View {
    let label: String
    @Binding var value: Int
    let range: ClosedRange<Int>

    var body: some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(OnePaneTheme.ink2)

            HStack(spacing: 0) {
                Button {
                    if value > range.lowerBound { value -= 1 }
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(value > range.lowerBound ? OnePaneTheme.ink1 : OnePaneTheme.ink3)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(value <= range.lowerBound)

                Rectangle()
                    .fill(OnePaneTheme.hairline)
                    .frame(width: 1, height: 16)

                Text("\(value)")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(OnePaneTheme.gold)
                    .frame(minWidth: 34)
                    .multilineTextAlignment(.center)

                Rectangle()
                    .fill(OnePaneTheme.hairline)
                    .frame(width: 1, height: 16)

                Button {
                    if value < range.upperBound { value += 1 }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(value < range.upperBound ? OnePaneTheme.ink1 : OnePaneTheme.ink3)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(value >= range.upperBound)
            }
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.black.opacity(0.24))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(OnePaneTheme.tileBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
    }
}

// MARK: - Live Native Memory Footprint Reader

enum OnePaneProcessMetrics {
    /// Returns the real physical memory footprint of the current process in megabytes.
    static func physicalMemoryMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride
        )
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 24 }
        let mb = Int((Double(info.phys_footprint) / 1_048_576.0).rounded())
        return max(1, mb)
    }
}

// MARK: - Cached Main-Actor Formatters & Lightweight List Controls

@MainActor
enum OnePaneFormatters {
    private static let fileByteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    private static let shortDateTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    private static let timeOnlyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let monthDayTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    static func fileSize(_ bytes: Int64) -> String {
        fileByteFormatter.string(fromByteCount: bytes)
    }

    static func shortDateTime(_ date: Date) -> String {
        shortDateTimeFormatter.string(from: date)
    }

    /// Formats a static timestamp label suitable for scrolling lists without
    /// spawning per-row live `TimelineView` timers.
    static func conciseTimestamp(
        _ date: Date,
        relativeTo now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> String {
        let elapsed = now.timeIntervalSince(date)
        if elapsed >= 0 {
            if elapsed < 60 {
                return "刚刚"
            }
            if elapsed < 3_600 {
                return "\(Int(elapsed / 60)) 分钟前"
            }
            if calendar.isDate(date, inSameDayAs: now) {
                return "\(Int(elapsed / 3_600)) 小时前"
            }
            if calendar.isDateInYesterday(date) {
                return "昨天 \(timeOnlyFormatter.string(from: date))"
            }
        }
        return monthDayTimeFormatter.string(from: date)
    }
}

/// Lightweight list-row icon button with press feedback and zero per-row
/// `.onHover` AppKit tracking areas, preventing `updateTrackingAreas` storms
/// while scrolling large lists.
struct WarmRowIconButton: View {
    let systemImage: String
    var tint: Color = OnePaneTheme.ink2
    var isDestructive: Bool = false
    var isDisabled: Bool = false
    var size: CGFloat = 28
    var circular: Bool = false
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isDestructive ? OnePaneTheme.danger.opacity(0.9) : tint)
                .frame(width: size, height: size)
        }
        .buttonStyle(WarmRowIconButtonStyle(circular: circular, isDestructive: isDestructive))
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.38 : 1.0)
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct WarmRowIconButtonStyle: ButtonStyle {
    let circular: Bool
    let isDestructive: Bool

    func makeBody(configuration: Configuration) -> some View {
        let fill: Color = if isDestructive {
            configuration.isPressed ? OnePaneTheme.danger.opacity(0.24) : Color.white.opacity(0.045)
        } else {
            configuration.isPressed ? Color.white.opacity(0.14) : Color.white.opacity(0.045)
        }
        Group {
            if circular {
                configuration.label
                    .background(Circle().fill(fill))
                    .contentShape(Circle())
            } else {
                configuration.label
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(fill)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
    }
}

// MARK: - Asynchronous Downsampled Thumbnail Cache (Fixes sync main-thread image decode)

@MainActor
final class SharedThumbnailCache {
    static let shared = SharedThumbnailCache()
    private let cache: NSCache<NSURL, NSImage> = {
        let cache = NSCache<NSURL, NSImage>()
        cache.countLimit = 160
        return cache
    }()

    func cached(for url: URL) -> NSImage? {
        cache.object(forKey: url as NSURL)
    }

    func store(_ image: NSImage, for url: URL) {
        cache.setObject(image, forKey: url as NSURL)
    }
}

struct AsyncDownsampledThumbnail: View {
    let url: URL
    var maxPixelSize: Int = 128
    @State private var loadedImage: NSImage?

    var body: some View {
        let resolvedImage = loadedImage ?? SharedThumbnailCache.shared.cached(for: url)
        Group {
            if let resolvedImage {
                Image(nsImage: resolvedImage)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(OnePaneTheme.ink3)
            }
        }
        .task(id: url) {
            if let cached = SharedThumbnailCache.shared.cached(for: url) {
                if loadedImage !== cached {
                    loadedImage = cached
                }
                return
            }
            let targetURL = url
            let limit = maxPixelSize
            let loaded: CGImage? = await Task.detached(priority: .utility) {
                let isAccessing = targetURL.startAccessingSecurityScopedResource()
                defer {
                    if isAccessing {
                        targetURL.stopAccessingSecurityScopedResource()
                    }
                }
                guard let source = CGImageSourceCreateWithURL(targetURL as CFURL, nil) else {
                    return nil
                }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: limit,
                    kCGImageSourceShouldCacheImmediately: true,
                ]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            }.value
            guard !Task.isCancelled, let loaded else { return }
            let nsImage = NSImage(
                cgImage: loaded,
                size: NSSize(width: loaded.width, height: loaded.height)
            )
            SharedThumbnailCache.shared.store(nsImage, for: targetURL)
            loadedImage = nsImage
        }
    }
}
