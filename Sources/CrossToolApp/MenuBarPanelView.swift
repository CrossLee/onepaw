import AppKit
import CrossToolCore
import SwiftUI
import UniformTypeIdentifiers

enum MenuBarPanelLayout {
    enum RecordingControlPlacement: Equatable {
        case top
        case tools
    }

    enum Action: Hashable {
        case copyShareLink
        case toggleServer
        case openMainWindow
        case terminate
    }

    static let statusActions: [Action] = [.copyShareLink, .toggleServer]
    static let footerActions: [Action] = [.openMainWindow, .terminate]

    static func recordingControlPlacement(
        for state: ScreenRecordingFeatureState
    ) -> RecordingControlPlacement {
        switch state {
        case .choosingSource, .starting, .recording, .stopping:
            .top
        case .idle, .completed, .cancelled, .failed:
            .tools
        }
    }

    static func stopRecordingShortcutHint(
        dedicatedShortcut: String?,
        activeSourceShortcut: String?
    ) -> String? {
        if let dedicatedShortcut {
            return "快捷键 \(dedicatedShortcut)"
        }
        if let activeSourceShortcut {
            return "再次按 \(activeSourceShortcut) 停止"
        }
        return nil
    }
}

struct MenuBarPanelView: View {
    @EnvironmentObject private var model: AppModel
    var onDismissPanel: (() -> Void)? = nil

    var body: some View {
        MenuBarPanelContentView(
            model: model,
            recording: model.screenRecording,
            colorSampler: model.colorSampler,
            imageCompression: model.imageCompression,
            clipboardHistory: model.clipboardHistory,
            scrollSettings: model.macScrollSettings,
            onDismissPanel: onDismissPanel
        )
    }
}

private enum MenuToolToggleOption: Hashable {
    case translate
    case json
    case scroll
}

private struct MenuBarPanelContentView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var recording: ScreenRecordingFeatureModel
    @ObservedObject var colorSampler: ColorSamplerViewModel
    @ObservedObject var imageCompression: ImageCompressionFeatureModel
    @ObservedObject var clipboardHistory: ClipboardHistoryFeatureModel
    @ObservedObject var scrollSettings: MacScrollSettingsModel
    var onDismissPanel: (() -> Void)? = nil

    @State private var showingImporter = false
    @State private var showingTextSheet = false
    @State private var showingQRCode = false
    @State private var activeToolChoice: MenuToolToggleOption = .scroll

    private let bentoColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
    ]

    private var recordingControlPlacement: MenuBarPanelLayout.RecordingControlPlacement {
        MenuBarPanelLayout.recordingControlPlacement(for: recording.state)
    }

    private var savedCompressionBytes: Int64 {
        imageCompression.items.reduce(0) { sum, item in
            if case .completed(let result) = item.state {
                return sum + result.savedBytes
            }
            return sum
        }
    }

    var body: some View {
        WarmGlassSurface(cornerRadius: 16, showsBorder: true) {
            VStack(alignment: .leading, spacing: 10) {
                heroHeader

                if recordingControlPlacement == .top {
                    activeRecordingBanner
                }

                LazyVGrid(columns: bentoColumns, spacing: 8) {
                    screenshotTile
                    recordingTile
                    compressionTile
                    colorTile
                    lanTile
                    toolsTile
                }

                lanControlBanner
                recentListCard
                footerStrip
            }
            .padding(14)
        }
        .frame(width: 396)
        .tint(OnePaneTheme.gold)
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                model.addFiles(urls)
            }
        }
        .sheet(isPresented: $showingTextSheet) {
            ShareTextSheet().environmentObject(model)
        }
        .sheet(isPresented: $showingQRCode) {
            QRCodeSheet(value: model.shareURL, accessCode: model.sessionToken)
        }
    }

    // MARK: - Top Hero

    private var heroHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                WarmSunMark(size: 24)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("\(OnePaneProcessMetrics.physicalMemoryMB())")
                        .font(.system(size: 28, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(OnePaneTheme.ink1)
                    Text("MB")
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .foregroundStyle(OnePaneTheme.ink2)
                    Text(statusSummaryText)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(statusSummaryColor)
                        .padding(.leading, 2)
                }
                Spacer()
                Button {
                    onDismissPanel?()
                    model.toggleFlashBar()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(OnePaneTheme.gold)
                        Text(model.compactShortcutLabel(for: .toggleFlashBar) ?? "⌥ Space")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(OnePaneTheme.ink1)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(OnePaneTheme.goldSoft)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(OnePaneTheme.goldBorder, lineWidth: 1)
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("打开全局闪窗")
            }

            HStack(spacing: 6) {
                WarmPillBadge(text: ApplicationBrand.displayName, foreground: OnePaneTheme.ink1)
                WarmPillBadge(
                    text: model.isServerRunning ? ":\(String(model.port))" : "未共享",
                    foreground: model.isServerRunning ? OnePaneTheme.emerald : OnePaneTheme.ink3
                )
                WarmPillBadge(text: model.sessionToken, foreground: OnePaneTheme.gold)
                WarmPillBadge(text: "\(model.publicItems.count) 共享")
                Spacer(minLength: 0)
            }
        }
    }

    private var statusSummaryText: String {
        if recording.isRecording { return "录屏中" }
        if model.isServerRunning { return "运行中" }
        return "待命"
    }

    private var statusSummaryColor: Color {
        if recording.isRecording { return OnePaneTheme.danger }
        if model.isServerRunning { return OnePaneTheme.ink2 }
        return OnePaneTheme.ink3
    }

    // MARK: - Active Recording Bar

    private var activeRecordingBanner: some View {
        let stopShortcutHint = MenuBarPanelLayout.stopRecordingShortcutHint(
            dedicatedShortcut: model.configuredShortcutLabel(for: .stopRecording),
            activeSourceShortcut: recording.activeSource.flatMap {
                model.configuredShortcutLabel(for: $0.shortcutCommand)
            }
        )

        return Group {
            if recording.isRecording {
                Button {
                    model.stopRecording()
                } label: {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 8, height: 8)
                        Text("停止录屏")
                            .font(.system(size: 13, weight: .semibold))
                        Text(recording.elapsedText)
                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        Spacer()
                        if let stopShortcutHint {
                            Text(stopShortcutHint)
                                .font(.system(size: 10.5, design: .monospaced))
                                .opacity(0.9)
                        }
                        Image(systemName: "stop.fill")
                            .font(.system(size: 11))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(OnePaneTheme.danger)
                    )
                }
                .buttonStyle(.plain)
            } else {
                HStack(spacing: 9) {
                    ProgressView()
                        .controlSize(.small)
                    Text(recording.statusMessage ?? "正在准备录屏…")
                        .font(.system(size: 12))
                        .foregroundStyle(OnePaneTheme.ink1)
                        .lineLimit(1)
                    Spacer()
                    if recording.state != .stopping {
                        Button("取消") {
                            model.cancelRecording()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(OnePaneTheme.danger)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(OnePaneTheme.amber.opacity(0.18))
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(OnePaneTheme.amber.opacity(0.45), lineWidth: 1)
                }
            }
        }
    }

    // MARK: - 2×3 Bento Grid

    private var screenshotTile: some View {
        Button {
            onDismissPanel?()
            model.capture(.region)
        } label: {
            WarmBentoTile(
                padding: EdgeInsets(top: 10, leading: 11, bottom: 10, trailing: 11),
                cornerRadius: 12,
                interactive: true
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("截图", systemImage: "viewfinder")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(OnePaneTheme.emerald)
                        Spacer()
                        if let key = model.compactShortcutLabel(for: .screenshotRegion) {
                            WarmKeycap(text: key)
                        }
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(model.isCapturing ? "截图中" : "区域")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(OnePaneTheme.ink1)
                        Text("· 标注")
                            .font(.system(size: 11))
                            .foregroundStyle(OnePaneTheme.ink3)
                    }
                    WarmEqualizerBars(
                        levels: [0.92, 0.85, 0.56, 0.44, 0.36, 0.28, 0.48, 0.22, 0.16, 0.12],
                        color: OnePaneTheme.emerald,
                        height: 14
                    )
                    Text("右键切窗口 / 长图")
                        .font(.system(size: 10.5))
                        .foregroundStyle(OnePaneTheme.ink3)
                        .lineLimit(1)
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            ForEach(ScreenshotMode.allCases) { mode in
                Button(mode.title) {
                    onDismissPanel?()
                    model.capture(mode)
                }
            }
        }
    }

    private var recordingTile: some View {
        Button {
            if recording.isRecording {
                model.stopRecording()
            } else if recording.isBusy {
                model.cancelRecording()
            } else {
                onDismissPanel?()
                model.startRecording(.currentDisplay)
            }
        } label: {
            WarmBentoTile(
                padding: EdgeInsets(top: 10, leading: 11, bottom: 10, trailing: 11),
                cornerRadius: 12,
                interactive: true,
                isSelected: recording.isRecording
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("录屏", systemImage: recording.isRecording ? "stop.circle.fill" : "record.circle")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(recording.isRecording ? OnePaneTheme.danger : OnePaneTheme.amber)
                        Spacer()
                        WarmPillBadge(
                            text: recording.isRecording ? recording.elapsedText : "MP4",
                            foreground: recording.isRecording ? OnePaneTheme.danger : OnePaneTheme.ink2
                        )
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(recording.isRecording ? "停止" : "录制")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(OnePaneTheme.ink1)
                        Text("60 fps")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(OnePaneTheme.ink3)
                    }
                    WarmSparkline(
                        points: [0.22, 0.22, 0.58, 0.36, 0.28, 0.24, 0.24, 0.30, 0.22, 0.22],
                        color: recording.isRecording ? OnePaneTheme.danger : OnePaneTheme.amber,
                        height: 14
                    )
                    Text("右键切区域 / 窗口")
                        .font(.system(size: 10.5))
                        .foregroundStyle(OnePaneTheme.ink3)
                        .lineLimit(1)
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            ForEach(ScreenRecordingSource.allCases) { source in
                Button(source.title) {
                    onDismissPanel?()
                    model.startRecording(source)
                }
            }
        }
    }

    private var compressionTile: some View {
        Button {
            onDismissPanel?()
            model.presentImageCompression()
        } label: {
            WarmBentoTile(
                padding: EdgeInsets(top: 10, leading: 11, bottom: 10, trailing: 11),
                cornerRadius: 12,
                interactive: true
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("压缩", systemImage: "photo.badge.arrow.down")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(OnePaneTheme.sandGold)
                        Spacer()
                        WarmPillBadge(text: "\(imageCompression.items.count) 张")
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(
                            savedCompressionBytes > 0
                                ? ByteCountFormatter.string(fromByteCount: savedCompressionBytes, countStyle: .file)
                                : "减重"
                        )
                        .font(.system(size: 19, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(OnePaneTheme.ink1)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    }
                    WarmThermalLevelBar(
                        fraction: imageCompression.items.isEmpty ? 0.68 : 0.86,
                        color: OnePaneTheme.sandGold,
                        height: 14
                    )
                    Text(imageCompression.targetSize.title)
                        .font(.system(size: 10.5))
                        .foregroundStyle(OnePaneTheme.ink3)
                        .lineLimit(1)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var colorTile: some View {
        let sampled = colorSampler.selectedColor
        let hexLabel = sampled?.hexText ?? "#F0B857"
        let swatchColor: Color = sampled.map {
            Color(
                red: Double($0.red) / 255.0,
                green: Double($0.green) / 255.0,
                blue: Double($0.blue) / 255.0
            )
        } ?? OnePaneTheme.gold

        return Button {
            onDismissPanel?()
            model.sampleAndCopyColor()
        } label: {
            WarmBentoTile(
                padding: EdgeInsets(top: 10, leading: 11, bottom: 10, trailing: 11),
                cornerRadius: 12,
                interactive: true
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("取色", systemImage: "eyedropper")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(OnePaneTheme.sky)
                        Spacer()
                        WarmPillBadge(text: "\(colorSampler.recentColors.count) 色")
                    }
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(swatchColor)
                            .frame(width: 14, height: 14)
                            .overlay {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8)
                            }
                        Text(hexLabel)
                            .font(.system(size: 15.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(OnePaneTheme.ink1)
                            .lineLimit(1)
                    }
                    .frame(height: 23, alignment: .leading)

                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [OnePaneTheme.sky, swatchColor, OnePaneTheme.gold],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(height: 6)
                        .padding(.vertical, 4)

                    Text("点按取色并复制")
                        .font(.system(size: 10.5))
                        .foregroundStyle(OnePaneTheme.ink3)
                        .lineLimit(1)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var lanTile: some View {
        Button {
            onDismissPanel?()
            model.selectedDestination = .sharing
            model.presentMainWindow()
        } label: {
            WarmBentoTile(
                padding: EdgeInsets(top: 10, leading: 11, bottom: 10, trailing: 11),
                cornerRadius: 12,
                interactive: true
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("局域网", systemImage: "dot.radiowaves.left.and.right")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(OnePaneTheme.cyan)
                        Spacer()
                        WarmPillBadge(
                            text: model.isServerRunning ? "在线" : "关闭",
                            foreground: model.isServerRunning ? OnePaneTheme.emerald : OnePaneTheme.ink3
                        )
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(model.publicItems.count)")
                            .font(.system(size: 19, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(OnePaneTheme.ink1)
                        Text("项共享")
                            .font(.system(size: 11))
                            .foregroundStyle(OnePaneTheme.ink3)
                    }
                    WarmSparkline(
                        points: [0.18, 0.26, 0.42, 0.56, 0.78, 0.64, 0.45, 0.32, 0.24],
                        color: OnePaneTheme.cyan,
                        fillArea: true,
                        height: 14
                    )
                    Text("传入 \(model.receivedItems.count) 项")
                        .font(.system(size: 10.5))
                        .foregroundStyle(OnePaneTheme.ink3)
                        .lineLimit(1)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var toolsTile: some View {
        WarmBentoTile(
            padding: EdgeInsets(top: 10, leading: 11, bottom: 10, trailing: 11),
            cornerRadius: 12
        ) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("工具", systemImage: "slider.horizontal.3")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(OnePaneTheme.bronze)
                    Spacer()
                    WarmPillBadge(
                        text: scrollSettings.isEnabled ? "滚轮开" : "滚轮关",
                        foreground: scrollSettings.isEnabled ? OnePaneTheme.gold : OnePaneTheme.ink3
                    )
                }

                Text("快捷切换")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(OnePaneTheme.ink2)
                    .padding(.top, 2)

                Spacer(minLength: 2)

                WarmTriToggle(
                    options: [
                        ("翻译", MenuToolToggleOption.translate),
                        ("JSON", MenuToolToggleOption.json),
                        ("滚轮", MenuToolToggleOption.scroll),
                    ],
                    selection: $activeToolChoice
                ) { chosen in
                    switch chosen {
                    case .translate:
                        onDismissPanel?()
                        model.presentTextTranslation()
                    case .json:
                        onDismissPanel?()
                        model.presentClipboardJSONFormatter()
                    case .scroll:
                        scrollSettings.setEnabled(!scrollSettings.isEnabled)
                    }
                }
            }
        }
    }

    // MARK: - Full-Width LAN Banner

    private var lanControlBanner: some View {
        WarmBentoTile(
            padding: EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12),
            cornerRadius: 13
        ) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(model.isServerRunning ? OnePaneTheme.emerald : OnePaneTheme.ink3)
                            .frame(width: 7, height: 7)
                        Text(model.isServerRunning ? "局域网快传" : "快传已停止")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(OnePaneTheme.ink1)
                        Text("· \(model.sessionToken)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(OnePaneTheme.gold)
                    }
                    Text(model.shareAddress)
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .foregroundStyle(OnePaneTheme.ink2)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                HStack(spacing: 7) {
                    WarmRingButton(
                        systemImage: "qrcode",
                        accent: OnePaneTheme.cyan,
                        isPrimary: false,
                        size: 32,
                        help: "显示二维码"
                    ) {
                        showingQRCode = true
                    }
                    .disabled(!model.isServerRunning)
                    .opacity(model.isServerRunning ? 1 : 0.4)

                    ForEach(MenuBarPanelLayout.statusActions, id: \.self) { action in
                        actionButton(for: action)
                    }
                }
            }
        }
    }

    // MARK: - Compact 3-Column Recent List

    private var recentListCard: some View {
        WarmBentoTile(
            padding: EdgeInsets(top: 9, leading: 12, bottom: 9, trailing: 12),
            cornerRadius: 13
        ) {
            VStack(spacing: 6) {
                HStack {
                    Text("最近共享")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(OnePaneTheme.ink3)
                    Spacer()
                    Text("大小")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(OnePaneTheme.ink3)
                        .frame(width: 58, alignment: .trailing)
                    Text("来源")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(OnePaneTheme.ink3)
                        .frame(width: 34, alignment: .trailing)
                }

                if model.publicItems.isEmpty {
                    HStack {
                        Text("暂无共享内容")
                            .font(.system(size: 11.5))
                            .foregroundStyle(OnePaneTheme.ink3)
                        Spacer()
                        Button("添加文件") {
                            showingImporter = true
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(OnePaneTheme.gold)
                    }
                    .padding(.vertical, 4)
                } else {
                    ForEach(model.publicItems.prefix(3)) { item in
                        Button {
                            if item.kind == .text {
                                model.copyText(item)
                            } else {
                                model.reveal(item)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(item.title)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(OnePaneTheme.ink1)
                                    .lineLimit(1)
                                Spacer(minLength: 6)
                                Text(
                                    item.byteCount.map {
                                        ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
                                    } ?? "文字"
                                )
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(OnePaneTheme.ink2)
                                .frame(width: 58, alignment: .trailing)
                                Text(item.direction == .incoming ? "传入" : "本机")
                                    .font(.system(size: 11))
                                    .foregroundStyle(
                                        item.direction == .incoming ? OnePaneTheme.cyan : OnePaneTheme.ink3
                                    )
                                    .frame(width: 34, alignment: .trailing)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Bottom Unified Strip + 3 Stats

    private var footerStrip: some View {
        WarmBentoTile(
            padding: EdgeInsets(top: 9, leading: 12, bottom: 10, trailing: 12),
            cornerRadius: 13
        ) {
            VStack(spacing: 9) {
                HStack(spacing: 12) {
                    Button {
                        showingImporter = true
                    } label: {
                        Label("传文件", systemImage: "folder")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(OnePaneTheme.ink2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        showingTextSheet = true
                    } label: {
                        Label("传文字", systemImage: "text.bubble")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(OnePaneTheme.ink2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    ForEach(MenuBarPanelLayout.footerActions, id: \.self) { action in
                        actionButton(for: action)
                    }
                }

                Rectangle()
                    .fill(OnePaneTheme.hairline)
                    .frame(height: 1)

                HStack {
                    statColumn(value: "\(model.publicItems.count)", label: "共享")
                    Spacer()
                    statColumn(value: "\(clipboardHistory.items.count)", label: "剪贴板")
                    Spacer()
                    statColumn(value: "\(colorSampler.recentColors.count)", label: "色板")
                }
            }
        }
    }

    private func statColumn(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(OnePaneTheme.ink1)
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(OnePaneTheme.ink3)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func actionButton(for action: MenuBarPanelLayout.Action) -> some View {
        switch action {
        case .copyShareLink:
            WarmRingButton(
                systemImage: "doc.on.doc",
                accent: OnePaneTheme.gold,
                isPrimary: false,
                size: 32,
                help: "复制共享链接"
            ) {
                model.copyShareLink()
            }
            .disabled(!model.isServerRunning)
            .opacity(model.isServerRunning ? 1 : 0.4)
            .accessibilityLabel("复制链接")

        case .toggleServer:
            WarmRingButton(
                systemImage: model.isServerRunning ? "stop.fill" : "play.fill",
                accent: model.isServerRunning ? OnePaneTheme.emerald : OnePaneTheme.ink3,
                isPrimary: model.isServerRunning,
                size: 32,
                help: model.isServerRunning ? "停止共享" : "开始共享"
            ) {
                model.toggleServer()
            }
            .accessibilityLabel(model.isServerRunning ? "停止共享" : "开始共享")

        case .openMainWindow:
            Button {
                onDismissPanel?()
                model.presentMainWindow()
            } label: {
                Label("主窗口", systemImage: "macwindow")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(OnePaneTheme.ink1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

        case .terminate:
            Button {
                AppRelauncher.terminateCurrentApp()
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(OnePaneTheme.ink3)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("退出\(ApplicationBrand.displayName)")
            .help("完全退出\(ApplicationBrand.displayName)")
        }
    }
}
