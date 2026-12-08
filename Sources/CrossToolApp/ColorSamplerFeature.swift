import AppKit
import CrossToolCore
import SwiftUI

@MainActor
protocol ScreenColorSampling: AnyObject {
    func sampleColor() async -> NSColor?
}

/// Compatibility fallback for Macs where the real-time ScreenCaptureKit
/// sampler is unavailable. This does not retain the screen and therefore does
/// not require Screen Recording access.
@MainActor
final class NativeScreenColorSampler: ScreenColorSampling {
    func sampleColor() async -> NSColor? {
        await NSColorSampler().sample()
    }
}

extension ScreenSampledColor {
    init?(appKitColor: NSColor) {
        guard let color = appKitColor.usingColorSpace(.sRGB) else { return nil }

        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)

        self.init(
            sRGBRed: Double(red),
            green: Double(green),
            blue: Double(blue),
            alpha: Double(alpha)
        )
    }

    var appKitColor: NSColor {
        NSColor(
            srgbRed: CGFloat(red) / 255,
            green: CGFloat(green) / 255,
            blue: CGFloat(blue) / 255,
            alpha: CGFloat(alpha) / 255
        )
    }
}

@MainActor
final class ColorSamplerViewModel: ObservableObject {
    @Published private(set) var selectedColor: ScreenSampledColor?
    @Published private(set) var recentColors: [ScreenSampledColor]
    @Published private(set) var isSampling = false
    @Published private(set) var statusMessage: String?
    @Published var selectedFormat: ScreenColorTextFormat {
        didSet {
            defaults.set(selectedFormat.rawValue, forKey: Self.formatDefaultsKey)
        }
    }

    private static let recentColorsDefaultsKey = "colorSampler.recentColors.v1"
    private static let formatDefaultsKey = "colorSampler.copyFormat.v1"
    private static let maximumRecentColorCount = 12

    private let sampler: any ScreenColorSampling
    private let defaults: UserDefaults

    init(
        defaults: UserDefaults = .standard,
        sampler: (any ScreenColorSampling)? = nil
    ) {
        self.defaults = defaults
        self.sampler = sampler ?? RealtimeScreenColorSampler()

        if let rawFormat = defaults.string(forKey: Self.formatDefaultsKey),
           let format = ScreenColorTextFormat(rawValue: rawFormat) {
            selectedFormat = format
        } else {
            selectedFormat = .hex
        }

        if let data = defaults.data(forKey: Self.recentColorsDefaultsKey),
           let decoded = try? JSONDecoder().decode([ScreenSampledColor].self, from: data) {
            recentColors = Array(decoded.prefix(Self.maximumRecentColorCount))
        } else {
            recentColors = []
        }
        selectedColor = recentColors.first
    }

    @discardableResult
    func beginSampling() async -> ScreenSampledColor? {
        guard !isSampling else { return nil }
        isSampling = true
        statusMessage = "移动鼠标查看实时颜色，点击确认，按 Esc 可取消"

        let sampledColor = await sampler.sampleColor()
        isSampling = false

        guard let sampledColor else {
            statusMessage = "已取消取色"
            return nil
        }
        guard let color = ScreenSampledColor(appKitColor: sampledColor) else {
            statusMessage = "无法将所选颜色转换为标准 sRGB"
            return nil
        }

        select(color, addsToHistory: true)
        statusMessage = "已提取 \(color.hexText)"
        return color
    }

    /// Samples a fresh color and copies its HEX value. A cancelled sampling
    /// session never falls back to (and therefore never copies) an older color.
    @discardableResult
    func sampleAndCopyHex() async -> ScreenSampledColor? {
        guard let color = await beginSampling() else { return nil }
        copy(color, as: .hex)
        return color
    }

    func selectRecentColor(_ color: ScreenSampledColor) {
        select(color, addsToHistory: false)
        statusMessage = "已选择 \(color.hexText)"
    }

    func copySelectedColor() {
        guard let selectedColor else { return }
        copy(selectedColor, as: selectedFormat)
    }

    func copy(_ color: ScreenSampledColor, as format: ScreenColorTextFormat) {
        let value = color.text(for: format)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setString(value, forType: .string) else {
            statusMessage = "复制失败，请重试"
            return
        }
        statusMessage = "已复制 \(value)"
    }

    func clearRecentColors() {
        recentColors = []
        selectedColor = nil
        defaults.removeObject(forKey: Self.recentColorsDefaultsKey)
        statusMessage = "已清空最近颜色"
    }

    private func select(_ color: ScreenSampledColor, addsToHistory: Bool) {
        selectedColor = color
        guard addsToHistory else { return }

        recentColors.removeAll { $0 == color }
        recentColors.insert(color, at: 0)
        if recentColors.count > Self.maximumRecentColorCount {
            recentColors.removeLast(recentColors.count - Self.maximumRecentColorCount)
        }
        persistRecentColors()
    }

    private func persistRecentColors() {
        guard let data = try? JSONEncoder().encode(recentColors) else { return }
        defaults.set(data, forKey: Self.recentColorsDefaultsKey)
    }
}

/// A self-contained page that can be placed directly in OnePaw's sidebar.
@MainActor
struct ColorSamplerPage: View {
    @EnvironmentObject private var appModel: AppModel
    @ObservedObject private var model: ColorSamplerViewModel

    init(model: ColorSamplerViewModel) {
        self.model = model
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                selectionCard
                recentColorsCard
            }
            .padding(22)
        }
    }

    private var selectionCard: some View {
        WarmBentoTile(padding: EdgeInsets(top: 18, leading: 18, bottom: 18, trailing: 18)) {
            HStack(alignment: .top, spacing: 20) {
                colorPreview
                    .frame(width: 164, height: 164)

                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(model.selectedColor == nil ? "屏幕取色" : "当前颜色")
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(OnePaneTheme.ink1)
                            if let status = model.statusMessage {
                                Text(status)
                                    .font(.system(size: 12))
                                    .foregroundStyle(OnePaneTheme.ink2)
                            }
                        }
                        Spacer()
                        if let key = appModel.compactShortcutLabel(for: .pickColor) {
                            WarmKeycap(text: key)
                        }
                        WarmActionButton(
                            title: model.isSampling ? "取色中…" : "开始取色",
                            systemImage: "eyedropper",
                            role: .primary,
                            isDisabled: model.isSampling
                        ) {
                            appModel.beginColorSampling()
                        }
                    }

                    if let color = model.selectedColor {
                        WarmSegmentedControl(
                            options: ScreenColorTextFormat.allCases.map { ($0.title, $0) },
                            selection: $model.selectedFormat,
                            fullWidth: true
                        )

                        HStack(spacing: 10) {
                            Text(color.text(for: model.selectedFormat))
                                .font(.system(size: 17, weight: .medium, design: .monospaced))
                                .foregroundStyle(OnePaneTheme.ink1)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            WarmActionButton(title: "复制", systemImage: "doc.on.doc", role: .secondary, compact: true) {
                                model.copySelectedColor()
                            }
                            .keyboardShortcut("c", modifiers: [.command, .shift])
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.black.opacity(0.24))
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(OnePaneTheme.tileBorder, lineWidth: 1)
                                .allowsHitTesting(false)
                        }

                        VStack(spacing: 0) {
                            ForEach(ScreenColorTextFormat.allCases) { format in
                                ColorValueRow(
                                    title: format.title,
                                    value: color.text(for: format)
                                ) {
                                    model.copy(color, as: format)
                                }
                                if format != ScreenColorTextFormat.allCases.last {
                                    Rectangle().fill(OnePaneTheme.hairline).frame(height: 1)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private var colorPreview: some View {
        if let color = model.selectedColor {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(nsColor: color.appKitColor))
                .overlay(alignment: .bottomLeading) {
                    Text(color.hexText)
                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.black.opacity(0.55), in: Capsule())
                        .padding(10)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.2), lineWidth: 1)
                }
        } else {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.black.opacity(0.20))
                .overlay {
                    VStack(spacing: 8) {
                        Image(systemName: "eyedropper")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(OnePaneTheme.gold)
                        Text("等待取色")
                            .font(.system(size: 12.5))
                            .foregroundStyle(OnePaneTheme.ink3)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(OnePaneTheme.tileBorderHover, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                }
        }
    }

    private var recentColorsCard: some View {
        WarmBentoTile(padding: EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("最近颜色")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(OnePaneTheme.ink1)
                    WarmPillBadge(text: "\(model.recentColors.count)/12")
                    Spacer()
                    if !model.recentColors.isEmpty {
                        WarmActionButton(title: "清空", systemImage: "trash", role: .destructive, compact: true) {
                            model.clearRecentColors()
                        }
                    }
                }

                if model.recentColors.isEmpty {
                    EmptyContentRow(systemImage: "clock", text: "提取的颜色会显示在这里")
                } else {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 108), spacing: 10)],
                        spacing: 10
                    ) {
                        ForEach(model.recentColors) { color in
                            Button {
                                model.selectRecentColor(color)
                            } label: {
                                VStack(alignment: .leading, spacing: 7) {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Color(nsColor: color.appKitColor))
                                        .frame(height: 48)
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                                        }
                                    Text(color.hexText)
                                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                        .foregroundStyle(OnePaneTheme.ink1)
                                }
                                .padding(8)
                                .background(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(Color.black.opacity(0.22))
                                )
                                .overlay {
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .strokeBorder(
                                            model.selectedColor == color ? OnePaneTheme.goldBorder : OnePaneTheme.tileBorder,
                                            lineWidth: 1
                                        )
                                }
                                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                ForEach(ScreenColorTextFormat.allCases) { format in
                                    Button("复制 \(format.title)") {
                                        model.copy(color, as: format)
                                    }
                                }
                            }
                            .accessibilityLabel("最近颜色 \(color.hexText)")
                        }
                    }
                }
            }
        }
    }
}

private struct ColorValueRow: View {
    let title: String
    let value: String
    let copy: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(OnePaneTheme.ink3)
                .frame(width: 36, alignment: .leading)
            Text(value)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(OnePaneTheme.ink1)
                .textSelection(.enabled)
            Spacer()
            WarmIconButton(systemImage: "doc.on.doc", size: 26, help: "复制 \(title)", action: copy)
        }
        .padding(.vertical, 6)
    }
}
