import AppKit
import CrossToolCore
import SwiftUI
import UniformTypeIdentifiers

enum SidebarDestination: String, CaseIterable, Identifiable {
    case home
    case screenshot
    case imageCompression
    case recording
    case colorSampler
    case translation
    case developerTools
    case sharing
    case inbox
    case history
    case macSettings
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "总览"
        case .screenshot: return "截图"
        case .imageCompression: return "图片压缩"
        case .recording: return "录屏"
        case .colorSampler: return "提取颜色"
        case .translation: return "翻译"
        case .developerTools: return "开发工具"
        case .sharing: return "局域网快传"
        case .inbox: return "外部传入"
        case .history: return "复制历史"
        case .macSettings: return "Mac 设置"
        case .settings: return "设置"
        }
    }

    var systemImage: String {
        switch self {
        case .home: return "square.grid.2x2"
        case .screenshot: return "camera.viewfinder"
        case .imageCompression: return "photo.badge.arrow.down"
        case .recording: return "record.circle"
        case .colorSampler: return "eyedropper"
        case .translation: return "bubble.left.and.bubble.right"
        case .developerTools: return "chevron.left.forwardslash.chevron.right"
        case .sharing: return "dot.radiowaves.left.and.right"
        case .inbox: return "tray.and.arrow.down"
        case .history: return "clock.arrow.circlepath"
        case .macSettings: return "laptopcomputer"
        case .settings: return "gearshape"
        }
    }

    static let settingsDestinations: [Self] = [.macSettings, .settings]
}

enum DashboardGreeting {
    static func text(
        for date: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> String {
        switch calendar.component(.hour, from: date) {
        case 5..<12:
            return "早上好"
        case 12..<18:
            return "下午好"
        default:
            return "晚上好"
        }
    }
}

private enum OnePaneMainTab: String, CaseIterable, Identifiable {
    case overview
    case media
    case transfer
    case tools

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "总览"
        case .media: return "影像"
        case .transfer: return "快传"
        case .tools: return "工具"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .media: return "camera.viewfinder"
        case .transfer: return "dot.radiowaves.left.and.right"
        case .tools: return "wrench.and.screwdriver"
        }
    }

    var defaultDestination: SidebarDestination {
        switch self {
        case .overview: return .home
        case .media: return .screenshot
        case .transfer: return .sharing
        case .tools: return .translation
        }
    }

    static func tab(for destination: SidebarDestination?) -> OnePaneMainTab {
        switch destination ?? .home {
        case .home, .settings, .macSettings:
            return .overview
        case .screenshot, .recording, .imageCompression, .colorSampler:
            return .media
        case .sharing, .inbox, .history:
            return .transfer
        case .translation, .developerTools:
            return .tools
        }
    }
}

struct MainWindowView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showingSettingsSheet = false
    @State private var lastNonSettingsDestination: SidebarDestination = .home
    @State private var mountedTabs: Set<OnePaneMainTab> = [.overview]
    @State private var memoryMB: Int = OnePaneProcessMetrics.physicalMemoryMB()

    private var activeTab: OnePaneMainTab {
        let dest = SidebarDestination.settingsDestinations.contains(model.selectedDestination ?? .home)
            ? lastNonSettingsDestination
            : (model.selectedDestination ?? .home)
        return OnePaneMainTab.tab(for: dest)
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Rectangle()
                .fill(OnePaneTheme.hairline)
                .frame(height: 1)

            ZStack {
                if mountedTabs.contains(.overview) {
                    PreservedTabContainer(isVisible: activeTab == .overview, model: model) {
                        OverviewTabView()
                    }
                    .accessibilityHidden(activeTab != .overview)
                }
                if mountedTabs.contains(.media) {
                    PreservedTabContainer(isVisible: activeTab == .media, model: model) {
                        MediaTabView()
                    }
                    .accessibilityHidden(activeTab != .media)
                }
                if mountedTabs.contains(.transfer) {
                    PreservedTabContainer(isVisible: activeTab == .transfer, model: model) {
                        TransferTabView()
                    }
                    .accessibilityHidden(activeTab != .transfer)
                }
                if mountedTabs.contains(.tools) {
                    PreservedTabContainer(isVisible: activeTab == .tools, model: model) {
                        ToolsTabView()
                    }
                    .accessibilityHidden(activeTab != .tools)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(
            WarmGlassBackdrop(material: .underWindowBackground)
                .equatable()
                .ignoresSafeArea()
        )
        .preferredColorScheme(.dark)
        .overlay {
            if showingSettingsSheet {
                ZStack {
                    Color.black.opacity(0.56)
                        .ignoresSafeArea()
                        .onTapGesture {
                            closeSettingsSheet()
                        }

                    UnifiedSettingsSheet(onDismiss: closeSettingsSheet)
                        .environmentObject(model)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color(red: 0.118, green: 0.106, blue: 0.082))
                                .shadow(color: .black.opacity(0.45), radius: 28, y: 12)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(OnePaneTheme.tileBorder, lineWidth: 1)
                                .allowsHitTesting(false)
                        }
                        .padding(24)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.985)))
                .onExitCommand {
                    closeSettingsSheet()
                }
            }
        }
        .animation(.easeOut(duration: 0.16), value: showingSettingsSheet)
        .overlay(alignment: .bottom) {
            if let notice = model.notice {
                NoticeToast(text: notice) {
                    model.notice = nil
                }
                .onHover { hovering in
                    model.setNoticeToastHovered(hovering)
                }
                .padding(.bottom, 18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.notice)
        .tint(OnePaneTheme.gold)
        .onAppear {
            syncSettingsDestinationIfNeeded(model.selectedDestination)
            mountedTabs.insert(activeTab)
        }
        .onChange(of: model.selectedDestination) { _, newValue in
            syncSettingsDestinationIfNeeded(newValue)
            mountedTabs.insert(activeTab)
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { return }
                let updated = OnePaneProcessMetrics.physicalMemoryMB()
                if updated != memoryMB {
                    memoryMB = updated
                }
            }
        }
    }

    private func closeSettingsSheet() {
        showingSettingsSheet = false
        if SidebarDestination.settingsDestinations.contains(model.selectedDestination ?? .home) {
            model.selectedDestination = lastNonSettingsDestination
        }
    }

    private func syncSettingsDestinationIfNeeded(_ destination: SidebarDestination?) {
        guard let destination else { return }
        if SidebarDestination.settingsDestinations.contains(destination) {
            showingSettingsSheet = true
        } else {
            lastNonSettingsDestination = destination
        }
    }

    // MARK: - Unobstructed Top Navigation Bar (Sits cleanly below macOS 28pt drag titlebar)

    private var topBar: some View {
        HStack(spacing: 14) {
            HStack(spacing: 8) {
                WarmSunMark(size: 19)
                Text(ApplicationBrand.displayName)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(OnePaneTheme.ink1)
            }
            .padding(.leading, 18)

            Spacer(minLength: 10)

            HStack(spacing: 4) {
                ForEach(OnePaneMainTab.allCases) { tab in
                    TopNavTabButton(
                        title: tab.title,
                        systemImage: tab.systemImage,
                        isSelected: activeTab == tab
                    ) {
                        mountedTabs.insert(tab)
                        if activeTab != tab {
                            model.selectedDestination = tab.defaultDestination
                        }
                    }
                }
            }
            .padding(3)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.black.opacity(0.26))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(OnePaneTheme.tileBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            }

            Spacer(minLength: 10)

            HStack(spacing: 8) {
                Button {
                    model.toggleFlashBar()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 10.5))
                            .foregroundStyle(OnePaneTheme.gold)
                        Text(model.compactShortcutLabel(for: .toggleFlashBar) ?? "⌥ Space")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(OnePaneTheme.ink2)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(OnePaneTheme.tileFill)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(OnePaneTheme.tileBorder, lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("打开全局闪窗")

                Button {
                    model.toggleServer()
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(model.isServerRunning ? OnePaneTheme.emerald : OnePaneTheme.ink3)
                            .frame(width: 6.5, height: 6.5)
                        Text(model.isServerRunning ? ":\(String(model.port))" : "未共享")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(model.isServerRunning ? OnePaneTheme.ink1 : OnePaneTheme.ink3)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(OnePaneTheme.tileFill)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(OnePaneTheme.tileBorder, lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(model.isServerRunning ? "点击停止局域网快传" : "点击开启局域网快传")

                WarmPillBadge(text: "\(memoryMB) MB")

                Button {
                    showingSettingsSheet = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(showingSettingsSheet ? OnePaneTheme.gold : OnePaneTheme.ink2)
                        .frame(width: 30, height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(showingSettingsSheet ? OnePaneTheme.goldSoft : OnePaneTheme.tileFill)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(showingSettingsSheet ? OnePaneTheme.goldBorder : OnePaneTheme.tileBorder, lineWidth: 1)
                                .allowsHitTesting(false)
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(",", modifiers: .command)
                .help("设置 (⌘,)")
            }
            .padding(.trailing, 18)
        }
        .padding(.top, 2)
        .padding(.bottom, 10)
    }
}

private struct TopNavTabButton: View {
    let title: String
    let systemImage: String
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .medium))
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
            }
            .foregroundStyle(isSelected ? Color.white : (isHovering ? OnePaneTheme.ink1 : OnePaneTheme.ink2))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? OnePaneTheme.goldSoft : (isHovering ? Color.white.opacity(0.06) : Color.clear))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? OnePaneTheme.goldBorder : Color.clear, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

// MARK: - Tab 1: Overview (总览)

private enum OverviewToolOption: Hashable {
    case translate
    case json
    case scroll
}

private struct OverviewTabView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showingImporter = false
    @State private var showingTextSheet = false
    @State private var showingQRCode = false
    @State private var activeTool: OverviewToolOption = .scroll

    private let bentoColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                LazyVGrid(columns: bentoColumns, spacing: 12) {
                    captureTile
                    recordTile
                    compressTile
                    colorTile
                    lanTile
                    toolsTile
                }

                HStack(spacing: 12) {
                    SharingStatusCard(showingQRCode: $showingQRCode)
                        .frame(maxWidth: .infinity)
                    HStack(spacing: 8) {
                        FileDropZone {
                            showingImporter = true
                        }
                        Button {
                            showingTextSheet = true
                        } label: {
                            VStack(spacing: 5) {
                                Image(systemName: "text.bubble")
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(OnePaneTheme.gold)
                                Text("传文字")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(OnePaneTheme.ink2)
                            }
                            .frame(width: 74, height: 66)
                            .background(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .fill(OnePaneTheme.tileFill)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .strokeBorder(OnePaneTheme.tileBorder, lineWidth: 1)
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(width: 340)
                }

                recentSection

                quietFooter
            }
            .padding(22)
        }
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

    private var captureTile: some View {
        Button {
            model.capture(.region)
        } label: {
            WarmBentoTile(interactive: true) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Label("区域截图", systemImage: "viewfinder")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(OnePaneTheme.emerald)
                        Spacer()
                        if let key = model.compactShortcutLabel(for: .screenshotRegion) {
                            WarmKeycap(text: key)
                        }
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(model.isCapturing ? "截图中…" : "截选")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(OnePaneTheme.ink1)
                        Text("标注 · OCR · 贴图")
                            .font(.system(size: 11.5))
                            .foregroundStyle(OnePaneTheme.ink3)
                    }
                    WarmEqualizerBars(
                        levels: [0.92, 0.86, 0.62, 0.48, 0.42, 0.34, 0.52, 0.28, 0.18, 0.14],
                        color: OnePaneTheme.emerald,
                        height: 16
                    )
                    HStack {
                        Text("长图 / 窗口 / 带壳")
                            .font(.system(size: 11))
                            .foregroundStyle(OnePaneTheme.ink3)
                        Spacer()
                        Button("更多") {
                            model.selectedDestination = .screenshot
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(OnePaneTheme.emerald)
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var recordTile: some View {
        let recording = model.screenRecording
        return Button {
            if recording.isRecording {
                model.stopRecording()
            } else if recording.isBusy {
                model.cancelRecording()
            } else {
                model.startRecording(.currentDisplay)
            }
        } label: {
            WarmBentoTile(interactive: true, isSelected: recording.isRecording) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Label(
                            recording.isRecording ? "停止录屏" : "屏幕录屏",
                            systemImage: recording.isRecording ? "stop.circle.fill" : "record.circle"
                        )
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(recording.isRecording ? OnePaneTheme.danger : OnePaneTheme.amber)
                        Spacer()
                        WarmPillBadge(
                            text: recording.isRecording ? recording.elapsedText : "60 fps",
                            foreground: recording.isRecording ? OnePaneTheme.danger : OnePaneTheme.ink2
                        )
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(recording.isRecording ? "录制中" : "MP4")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(OnePaneTheme.ink1)
                        Text("屏幕 · 区域 · 窗口")
                            .font(.system(size: 11.5))
                            .foregroundStyle(OnePaneTheme.ink3)
                    }
                    WarmSparkline(
                        points: [0.20, 0.22, 0.62, 0.38, 0.30, 0.24, 0.26, 0.34, 0.22, 0.20],
                        color: recording.isRecording ? OnePaneTheme.danger : OnePaneTheme.amber,
                        height: 16
                    )
                    HStack {
                        Text("系统音频 + 麦克风")
                            .font(.system(size: 11))
                            .foregroundStyle(OnePaneTheme.ink3)
                        Spacer()
                        Button("成片") {
                            model.selectedDestination = .recording
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(OnePaneTheme.amber)
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var compressTile: some View {
        let saved: Int64 = model.imageCompression.items.reduce(0) { sum, item in
            if case .completed(let res) = item.state { return sum + res.savedBytes }
            return sum
        }
        return Button {
            model.selectedDestination = .imageCompression
        } label: {
            WarmBentoTile(interactive: true) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Label("图片压缩", systemImage: "photo.badge.arrow.down")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(OnePaneTheme.sandGold)
                        Spacer()
                        WarmPillBadge(text: "\(model.imageCompression.items.count) 张")
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(
                            saved > 0
                                ? ByteCountFormatter.string(fromByteCount: saved, countStyle: .file)
                                : "减重"
                        )
                        .font(.system(size: 24, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(OnePaneTheme.ink1)
                        Text(saved > 0 ? "已节省" : "批量处理")
                            .font(.system(size: 11.5))
                            .foregroundStyle(OnePaneTheme.ink3)
                    }
                    WarmThermalLevelBar(
                        fraction: model.imageCompression.items.isEmpty ? 0.65 : 0.85,
                        color: OnePaneTheme.sandGold,
                        height: 16
                    )
                    Text("\(model.imageCompression.outputFormat.title) · \(model.imageCompression.targetSize.title)")
                        .font(.system(size: 11))
                        .foregroundStyle(OnePaneTheme.ink3)
                        .lineLimit(1)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var colorTile: some View {
        let sampled = model.colorSampler.selectedColor
        let hex = sampled?.hexText ?? "#F0B857"
        let swatch = sampled.map {
            Color(red: Double($0.red) / 255, green: Double($0.green) / 255, blue: Double($0.blue) / 255)
        } ?? OnePaneTheme.gold

        return Button {
            model.sampleAndCopyColor()
        } label: {
            WarmBentoTile(interactive: true) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Label("屏幕取色", systemImage: "eyedropper")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(OnePaneTheme.sky)
                        Spacer()
                        WarmPillBadge(text: "\(model.colorSampler.recentColors.count) 色")
                    }
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(swatch)
                            .frame(width: 20, height: 20)
                            .overlay {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.9)
                            }
                        Text(hex)
                            .font(.system(size: 21, weight: .semibold, design: .monospaced))
                            .foregroundStyle(OnePaneTheme.ink1)
                    }
                    .frame(height: 29, alignment: .leading)

                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [OnePaneTheme.sky, swatch, OnePaneTheme.gold],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(height: 7)
                        .padding(.vertical, 4.5)

                    HStack {
                        Text("取色即复制 HEX")
                            .font(.system(size: 11))
                            .foregroundStyle(OnePaneTheme.ink3)
                        Spacer()
                        Button("色板") {
                            model.selectedDestination = .colorSampler
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(OnePaneTheme.sky)
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var lanTile: some View {
        Button {
            model.selectedDestination = .sharing
        } label: {
            WarmBentoTile(interactive: true) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Label("局域网快传", systemImage: "dot.radiowaves.left.and.right")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(OnePaneTheme.cyan)
                        Spacer()
                        WarmPillBadge(
                            text: model.isServerRunning ? ":\(String(model.port))" : "已停",
                            foreground: model.isServerRunning ? OnePaneTheme.emerald : OnePaneTheme.ink3
                        )
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(model.publicItems.count)")
                            .font(.system(size: 24, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(OnePaneTheme.ink1)
                        Text("共享 · 传入 \(model.receivedItems.count)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(OnePaneTheme.ink3)
                    }
                    WarmSparkline(
                        points: [0.16, 0.28, 0.44, 0.62, 0.80, 0.68, 0.46, 0.34, 0.26],
                        color: OnePaneTheme.cyan,
                        fillArea: true,
                        height: 16
                    )
                    Text(model.shareAddress)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(OnePaneTheme.ink3)
                        .lineLimit(1)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var toolsTile: some View {
        WarmBentoTile {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label("常用工具", systemImage: "slider.horizontal.3")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(OnePaneTheme.bronze)
                    Spacer()
                    WarmPillBadge(
                        text: model.macScrollSettings.isEnabled ? "滚轮开" : "滚轮关",
                        foreground: model.macScrollSettings.isEnabled ? OnePaneTheme.gold : OnePaneTheme.ink3
                    )
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(model.clipboardHistory.items.count)")
                        .font(.system(size: 24, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(OnePaneTheme.ink1)
                    Text("条复制历史")
                        .font(.system(size: 11.5))
                        .foregroundStyle(OnePaneTheme.ink3)
                }
                Spacer(minLength: 0)
                WarmTriToggle(
                    options: [
                        ("翻译", OverviewToolOption.translate),
                        ("JSON", OverviewToolOption.json),
                        ("滚轮", OverviewToolOption.scroll),
                    ],
                    selection: $activeTool
                ) { option in
                    switch option {
                    case .translate:
                        model.presentTextTranslation()
                    case .json:
                        model.presentClipboardJSONFormatter()
                    case .scroll:
                        model.macScrollSettings.setEnabled(!model.macScrollSettings.isEnabled)
                    }
                }
            }
        }
    }

    private var recentSection: some View {
        ContentSection(title: "最近共享") {
            if model.publicItems.isEmpty {
                EmptyContentRow(systemImage: "square.and.arrow.up", text: "拖入文件或从局域网传入后会显示在这里")
            } else {
                ForEach(model.publicItems.prefix(5)) { item in
                    SharedItemRow(item: item, showsRemove: true)
                    if item.id != model.publicItems.prefix(5).last?.id {
                        Rectangle()
                            .fill(OnePaneTheme.hairline)
                            .frame(height: 1)
                    }
                }
            }
        }
    }

    private var quietFooter: some View {
        HStack(spacing: 14) {
            Button {
                model.toggleFlashBar()
            } label: {
                HStack(spacing: 6) {
                    WarmKeycap(text: model.compactShortcutLabel(for: .toggleFlashBar) ?? "⌥ Space")
                    Text("全局闪窗")
                        .font(.system(size: 12))
                        .foregroundStyle(OnePaneTheme.ink2)
                }
            }
            .buttonStyle(.plain)

            Button {
                model.macScrollSettings.setEnabled(!model.macScrollSettings.isEnabled)
            } label: {
                Label(
                    model.macScrollSettings.isEnabled ? "滚轮方向分离：已开启" : "滚轮方向分离：已关闭",
                    systemImage: "computermouse"
                )
                .font(.system(size: 12))
                .foregroundStyle(model.macScrollSettings.isEnabled ? OnePaneTheme.gold : OnePaneTheme.ink3)
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                model.selectedDestination = .history
            } label: {
                Text("复制历史 \(model.clipboardHistory.items.count) 条")
                    .font(.system(size: 12))
                    .foregroundStyle(OnePaneTheme.ink2)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }
}

// MARK: - Tab 2: Media (影像 = 截录 + 图片压缩 + 取色板)

private enum MediaSubTab: String, CaseIterable, Identifiable {
    case capture
    case compress
    case color

    var id: String { rawValue }

    var title: String {
        switch self {
        case .capture: return "截录"
        case .compress: return "图片压缩"
        case .color: return "取色板"
        }
    }
}

private struct MediaTabView: View {
    @EnvironmentObject private var model: AppModel
    @State private var mountedSubTabs: Set<MediaSubTab> = [.capture]

    private var subTab: MediaSubTab {
        switch model.selectedDestination {
        case .imageCompression: return .compress
        case .colorSampler: return .color
        default: return .capture
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            SubSegmentBar(
                items: MediaSubTab.allCases.map { ($0.title, $0) },
                selection: subTab
            ) { chosen in
                mountedSubTabs.insert(chosen)
                switch chosen {
                case .capture:
                    model.selectedDestination = .screenshot
                case .compress:
                    model.selectedDestination = .imageCompression
                case .color:
                    model.selectedDestination = .colorSampler
                }
            }

            ZStack {
                if mountedSubTabs.contains(.capture) {
                    PreservedTabContainer(isVisible: subTab == .capture, model: model) {
                        CaptureAndRecordingWorkspace()
                    }
                    .accessibilityHidden(subTab != .capture)
                }
                if mountedSubTabs.contains(.compress) {
                    PreservedTabContainer(isVisible: subTab == .compress, model: model) {
                        ImageCompressionPage(model: model.imageCompression)
                    }
                    .accessibilityHidden(subTab != .compress)
                }
                if mountedSubTabs.contains(.color) {
                    PreservedTabContainer(isVisible: subTab == .color, model: model) {
                        ColorSamplerPage(model: model.colorSampler)
                    }
                    .accessibilityHidden(subTab != .color)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { mountedSubTabs.insert(subTab) }
        .onChange(of: model.selectedDestination) { _, _ in
            mountedSubTabs.insert(subTab)
        }
    }
}

private struct CaptureAndRecordingWorkspace: View {
    @EnvironmentObject private var model: AppModel
    @State private var showsRecordingFiles = false

    private let primaryScreenshotModes: [ScreenshotMode] = [.region, .window, .scrolling]
    private let secondaryScreenshotModes: [ScreenshotMode] = [.screen, .delayedScreen, .framedScreen, .multiWindow]

    private let threeColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
    ]

    private let fourColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !model.hasScreenCapturePermission {
                    WarmScreenCapturePermissionCard()
                }

                if model.screenRecording.isBusy {
                    activeRecordingCard
                }

                // MARK: Section 1 — 屏幕截图
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Label("屏幕截图", systemImage: "camera.viewfinder")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(OnePaneTheme.ink1)
                        WarmPillBadge(
                            text: "7 种模式",
                            foreground: OnePaneTheme.emerald,
                            background: OnePaneTheme.emerald.opacity(0.14)
                        )
                        Spacer()
                        Text("自动复制剪贴板 · 支持标注 / OCR / 贴图")
                            .font(.system(size: 11.5))
                            .foregroundStyle(OnePaneTheme.ink3)
                    }

                    LazyVGrid(columns: threeColumns, spacing: 12) {
                        ForEach(primaryScreenshotModes) { mode in
                            CaptureModeBentoCard(mode: mode, isFeatured: true)
                        }
                    }

                    LazyVGrid(columns: fourColumns, spacing: 12) {
                        ForEach(secondaryScreenshotModes) { mode in
                            CaptureModeBentoCard(mode: mode, isFeatured: false)
                        }
                    }
                }

                // MARK: Section 2 — 屏幕录屏
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Label("屏幕录屏", systemImage: "record.circle")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(OnePaneTheme.ink1)
                        WarmPillBadge(
                            text: model.screenRecording.isRecording
                                ? "录制中 · \(model.screenRecording.elapsedText)"
                                : "60 fps · MP4",
                            foreground: model.screenRecording.isRecording ? OnePaneTheme.danger : OnePaneTheme.amber,
                            background: (model.screenRecording.isRecording ? OnePaneTheme.danger : OnePaneTheme.amber).opacity(0.14)
                        )
                        Spacer()
                        WarmActionButton(
                            title: showsRecordingFiles ? "收起录屏管理" : "录屏设置与成片",
                            systemImage: showsRecordingFiles ? "chevron.up" : "film",
                            role: .ghost,
                            compact: true
                        ) {
                            withAnimation(.easeOut(duration: 0.16)) {
                                showsRecordingFiles.toggle()
                            }
                        }
                    }

                    LazyVGrid(columns: threeColumns, spacing: 12) {
                        ForEach(ScreenRecordingSource.allCases) { source in
                            RecordingSourceBentoCard(source: source)
                        }
                    }

                    if showsRecordingFiles || model.selectedDestination == .recording {
                        ScreenRecordingPage(model: model.screenRecording) { url in
                            model.shareRecording(url)
                        } onRecordingDeleted: { url in
                            model.recordingWasDeleted(url)
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }

                // MARK: Section 3 — 最近截图
                ContentSection(title: "最近截图") {
                    let screenshots = model.sharedItems.filter { $0.kind == .image }
                    if screenshots.isEmpty {
                        EmptyContentRow(systemImage: "camera", text: "编辑并共享的截图会显示在这里")
                    } else {
                        ForEach(screenshots.prefix(8)) { item in
                            SharedItemRow(item: item, showsRemove: true)
                            if item.id != screenshots.prefix(8).last?.id {
                                Rectangle().fill(OnePaneTheme.hairline).frame(height: 1)
                            }
                        }
                    }
                }
            }
            .padding(22)
        }
    }

    private var activeRecordingCard: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(model.screenRecording.isRecording ? OnePaneTheme.danger : OnePaneTheme.amber)
                .frame(width: 9, height: 9)
            Text(model.screenRecording.isRecording ? "正在录屏 \(model.screenRecording.elapsedText)" : (model.screenRecording.statusMessage ?? "正在准备录屏…"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(OnePaneTheme.ink1)
            Spacer()
            if model.screenRecording.isRecording {
                WarmActionButton(title: "停止并保存", systemImage: "stop.fill", role: .destructive) {
                    model.stopRecording()
                }
            } else if model.screenRecording.state != .stopping {
                WarmActionButton(title: "取消", role: .secondary) {
                    model.cancelRecording()
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(OnePaneTheme.danger.opacity(0.14))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(OnePaneTheme.danger.opacity(0.35), lineWidth: 1)
        }
    }
}

private struct CaptureModeBentoCard: View {
    @EnvironmentObject private var model: AppModel
    let mode: ScreenshotMode
    let isFeatured: Bool

    private var accentColor: Color {
        isFeatured ? OnePaneTheme.emerald : OnePaneTheme.gold
    }

    var body: some View {
        Button {
            model.capture(mode)
        } label: {
            WarmBentoTile(
                padding: EdgeInsets(
                    top: isFeatured ? 13 : 11,
                    leading: 14,
                    bottom: isFeatured ? 13 : 11,
                    trailing: 14
                ),
                interactive: true
            ) {
                VStack(alignment: .leading, spacing: isFeatured ? 8 : 6) {
                    HStack(spacing: 6) {
                        Image(systemName: mode.systemImage)
                            .font(.system(size: isFeatured ? 16 : 14.5, weight: .medium))
                            .foregroundStyle(accentColor)
                            .frame(width: isFeatured ? 28 : 24, height: isFeatured ? 28 : 24)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(accentColor.opacity(0.13))
                            )
                        Spacer(minLength: 4)
                        if let key = model.compactShortcutLabel(for: mode.shortcutCommand) {
                            WarmKeycap(text: key)
                        }
                    }

                    Text(mode.title)
                        .font(.system(size: isFeatured ? 14.5 : 13.5, weight: .semibold))
                        .foregroundStyle(OnePaneTheme.ink1)
                        .lineLimit(1)

                    Text(mode.summary)
                        .font(.system(size: 11.5))
                        .foregroundStyle(OnePaneTheme.ink3)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: isFeatured ? 94 : 84, alignment: .topLeading)
            }
        }
        .buttonStyle(.plain)
        .disabled(model.isCapturing || model.screenRecording.isBusy)
    }
}

private struct RecordingSourceBentoCard: View {
    @EnvironmentObject private var model: AppModel
    let source: ScreenRecordingSource

    private var isActiveSource: Bool {
        model.screenRecording.isRecording && model.screenRecording.activeSource == source
    }

    var body: some View {
        let rec = model.screenRecording
        Button {
            if isActiveSource {
                model.stopRecording()
            } else if rec.isBusy {
                model.cancelRecording()
            } else {
                model.startRecording(source)
            }
        } label: {
            WarmBentoTile(
                padding: EdgeInsets(top: 13, leading: 14, bottom: 13, trailing: 14),
                interactive: true,
                isSelected: isActiveSource
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: isActiveSource ? "stop.circle.fill" : source.systemImage)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(isActiveSource ? OnePaneTheme.danger : OnePaneTheme.amber)
                            .frame(width: 28, height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill((isActiveSource ? OnePaneTheme.danger : OnePaneTheme.amber).opacity(0.14))
                            )
                        Spacer(minLength: 4)
                        if isActiveSource {
                            WarmPillBadge(
                                text: rec.elapsedText,
                                foreground: OnePaneTheme.danger,
                                background: OnePaneTheme.danger.opacity(0.18)
                            )
                        } else if let key = model.compactShortcutLabel(for: source.shortcutCommand) {
                            WarmKeycap(text: key)
                        }
                    }

                    Text(isActiveSource ? "停止并保存" : source.title)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(OnePaneTheme.ink1)
                        .lineLimit(1)

                    Text(isActiveSource ? "点击立即结束录制并保存成片" : source.summary)
                        .font(.system(size: 11.5))
                        .foregroundStyle(OnePaneTheme.ink3)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: 94, alignment: .topLeading)
            }
        }
        .buttonStyle(.plain)
        .disabled(model.isCapturing || (rec.isBusy && !isActiveSource))
    }
}

// MARK: - Tab 3: Transfer (快传 = 局域网快传 + 复制历史)

private enum TransferSubTab: String, CaseIterable, Identifiable {
    case lan
    case clipboard

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lan: return "局域网"
        case .clipboard: return "复制历史"
        }
    }
}

private enum TransferFilter: String, CaseIterable, Identifiable {
    case all
    case outgoing
    case incoming

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .outgoing: return "本机发出"
        case .incoming: return "外部传入"
        }
    }
}

private struct TransferTabView: View {
    @EnvironmentObject private var model: AppModel
    @State private var mountedSubTabs: Set<TransferSubTab> = [.lan]

    private var subTab: TransferSubTab {
        model.selectedDestination == .history ? .clipboard : .lan
    }

    var body: some View {
        VStack(spacing: 0) {
            SubSegmentBar(
                items: TransferSubTab.allCases.map { ($0.title, $0) },
                selection: subTab
            ) { chosen in
                mountedSubTabs.insert(chosen)
                model.selectedDestination = chosen == .lan ? .sharing : .history
            }

            ZStack {
                if mountedSubTabs.contains(.lan) {
                    PreservedTabContainer(isVisible: subTab == .lan, model: model) {
                        UnifiedLANTransferView(initialFilter: model.selectedDestination == .inbox ? .incoming : .all)
                    }
                    .accessibilityHidden(subTab != .lan)
                }
                if mountedSubTabs.contains(.clipboard) {
                    PreservedTabContainer(isVisible: subTab == .clipboard, model: model) {
                        HistoryPage()
                    }
                    .accessibilityHidden(subTab != .clipboard)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { mountedSubTabs.insert(subTab) }
        .onChange(of: model.selectedDestination) { _, _ in
            mountedSubTabs.insert(subTab)
        }
    }
}

private struct UnifiedLANTransferView: View {
    @EnvironmentObject private var model: AppModel
    @State private var filter: TransferFilter
    @State private var selectedDayKey: String?
    @State private var showingImporter = false
    @State private var showingTextSheet = false
    @State private var showingQRCode = false

    init(initialFilter: TransferFilter = .all) {
        _filter = State(initialValue: initialFilter)
    }

    private var baseItems: [SharedItem] {
        switch filter {
        case .all:
            return model.publicItems
        case .outgoing:
            return model.sharedItems
        case .incoming:
            return model.receivedItems
        }
    }

    private var displayedItems: [SharedItem] {
        TransferCalendarHeatmap.filterItems(
            baseItems,
            selectedDayKey: selectedDayKey,
            defaultLimit: TransferCalendarHeatmap.defaultRecentLimit
        )
    }

    private var listHeaderTitle: String {
        if let selectedDayKey {
            if let sample = displayedItems.first {
                let label = TransferCalendarHeatmap.displayDate(for: sample.createdAt)
                return "\(label)（\(displayedItems.count) 项）"
            }
            return "\(selectedDayKey)（0 项）"
        }
        if baseItems.count > TransferCalendarHeatmap.defaultRecentLimit {
            return "最近 \(TransferCalendarHeatmap.defaultRecentLimit) 项 · 共 \(baseItems.count) 项"
        }
        return "最近共享（\(baseItems.count)）"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SharingStatusCard(showingQRCode: $showingQRCode)

                WarmActivityHeatmapCard(
                    items: baseItems,
                    selectedDayKey: $selectedDayKey
                )

                HStack(spacing: 8) {
                    WarmActionButton(title: "添加文件", systemImage: "plus", role: .primary, compact: true) {
                        showingImporter = true
                    }
                    WarmActionButton(title: "分享文字", systemImage: "text.bubble", role: .secondary, compact: true) {
                        showingTextSheet = true
                    }
                    WarmActionButton(title: "接收箱", systemImage: "folder", role: .secondary, compact: true) {
                        model.openInboxDirectory()
                    }

                    Spacer()

                    WarmSegmentedControl(
                        options: TransferFilter.allCases.map { ($0.title, $0) },
                        selection: $filter
                    )

                    WarmActionButton(
                        title: "清空",
                        systemImage: "trash",
                        role: .destructive,
                        isDisabled: baseItems.isEmpty,
                        compact: true
                    ) {
                        if filter == .incoming {
                            model.clearInbox()
                        } else {
                            model.clearPublicItems()
                        }
                        selectedDayKey = nil
                    }
                }

                FileDropZone {
                    showingImporter = true
                }

                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Text(listHeaderTitle)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(OnePaneTheme.ink2)
                        Spacer()
                        if selectedDayKey != nil {
                            WarmActionButton(
                                title: "返回最近 \(TransferCalendarHeatmap.defaultRecentLimit) 项",
                                systemImage: "arrow.uturn.backward",
                                role: .ghost,
                                compact: true
                            ) {
                                selectedDayKey = nil
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    Rectangle()
                        .fill(OnePaneTheme.hairline)
                        .frame(height: 1)

                    if displayedItems.isEmpty {
                        EmptyContentRow(
                            systemImage: selectedDayKey == nil ? "doc.on.doc" : "calendar",
                            text: selectedDayKey == nil ? "暂无内容" : "当天没有共享记录"
                        )
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(displayedItems) { item in
                                let isPublic = model.publicItems.contains(where: { $0.id == item.id })
                                SharedItemRow(
                                    item: item,
                                    showsRemove: isPublic,
                                    showsPublish: !isPublic && item.direction == .incoming
                                )
                                if item.id != displayedItems.last?.id {
                                    Rectangle().fill(OnePaneTheme.hairline).frame(height: 1)
                                }
                            }
                        }
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(OnePaneTheme.tileFill)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(OnePaneTheme.tileBorder, lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .padding(22)
        }
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result { model.addFiles(urls) }
        }
        .sheet(isPresented: $showingTextSheet) {
            ShareTextSheet().environmentObject(model)
        }
        .sheet(isPresented: $showingQRCode) {
            QRCodeSheet(value: model.shareURL, accessCode: model.sessionToken)
        }
    }
}

/// GitHub-style square activity heatmap for LAN Transfer history.
private struct WarmActivityHeatmapCard: View {
    let items: [SharedItem]
    @Binding var selectedDayKey: String?

    @State private var hoveredDay: TransferCalendarDay?

    private let weekCount = 26
    private let cellSize: CGFloat = 12
    private let cellSpacing: CGFloat = 3.5

    var body: some View {
        let weeks = TransferCalendarHeatmap.buildWeeks(items: items, weeks: weekCount)
        let activeDays = TransferCalendarHeatmap.activeDayCount(in: items)
        let selectedDay = weeks.flatMap(\.days).first(where: { $0.id == selectedDayKey })

        WarmBentoTile(padding: EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Label("共享日历", systemImage: "calendar")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(OnePaneTheme.ink1)

                    if let hovered = hoveredDay {
                        WarmPillBadge(
                            text: "\(TransferCalendarHeatmap.displayDate(for: hovered.date)) · \(hovered.count) 项",
                            foreground: hovered.count > 0 ? OnePaneTheme.emerald : OnePaneTheme.ink2
                        )
                    } else if let selected = selectedDay {
                        WarmPillBadge(
                            text: "已选 \(TransferCalendarHeatmap.displayDate(for: selected.date)) · \(selected.count) 项",
                            foreground: OnePaneTheme.gold,
                            background: OnePaneTheme.goldSoft
                        )
                    } else {
                        WarmPillBadge(text: "\(activeDays) 天有记录 · 共 \(items.count) 项")
                    }

                    Spacer()

                    if selectedDayKey != nil {
                        WarmActionButton(title: "清除筛选", systemImage: "xmark", role: .ghost, compact: true) {
                            selectedDayKey = nil
                        }
                    }

                    HStack(spacing: 4) {
                        Text("少")
                            .font(.system(size: 10))
                            .foregroundStyle(OnePaneTheme.ink3)
                        ForEach(0...4, id: \.self) { level in
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(cellColor(for: level))
                                .frame(width: 9, height: 9)
                        }
                        Text("多")
                            .font(.system(size: 10))
                            .foregroundStyle(OnePaneTheme.ink3)
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 5) {
                        // Month labels aligned to week columns
                        HStack(spacing: cellSpacing) {
                            Color.clear.frame(width: 18, height: 12)
                            ForEach(weeks) { week in
                                Text(week.monthLabel ?? "")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(OnePaneTheme.ink3)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .frame(width: cellSize, alignment: .leading)
                            }
                        }

                        // Weekday axis + 26x7 square matrix
                        HStack(alignment: .top, spacing: cellSpacing) {
                            VStack(spacing: cellSpacing) {
                                weekdayAxisLabel("一")
                                weekdayAxisLabel("")
                                weekdayAxisLabel("三")
                                weekdayAxisLabel("")
                                weekdayAxisLabel("五")
                                weekdayAxisLabel("")
                                weekdayAxisLabel("日")
                            }
                            .frame(width: 18)

                            ForEach(weeks) { week in
                                VStack(spacing: cellSpacing) {
                                    ForEach(week.days) { day in
                                        heatmapCell(day)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .background(ArrowCursorRectView())
    }

    private func weekdayAxisLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9.5))
            .foregroundStyle(OnePaneTheme.ink3)
            .frame(height: cellSize)
    }

    @ViewBuilder
    private func heatmapCell(_ day: TransferCalendarDay) -> some View {
        let isSelected = selectedDayKey == day.id
        if day.isFuture {
            Color.clear
                .frame(width: cellSize, height: cellSize)
        } else {
            Button {
                if selectedDayKey == day.id {
                    selectedDayKey = nil
                } else {
                    selectedDayKey = day.id
                }
            } label: {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(cellColor(for: day.level))
                    .frame(width: cellSize, height: cellSize)
                    .overlay {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .strokeBorder(OnePaneTheme.gold, lineWidth: 1.6)
                        } else if day.isToday {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .strokeBorder(OnePaneTheme.ink2.opacity(0.65), lineWidth: 1)
                        }
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                if hovering {
                    NSCursor.arrow.set()
                    hoveredDay = day
                } else if hoveredDay?.id == day.id {
                    hoveredDay = nil
                }
            }
            .help("\(TransferCalendarHeatmap.displayDate(for: day.date))：\(day.count) 项")
        }
    }

    private func cellColor(for level: Int) -> Color {
        switch level {
        case 0:
            return Color(red: 1.0, green: 0.97, blue: 0.91).opacity(0.065)
        case 1:
            return OnePaneTheme.emerald.opacity(0.32)
        case 2:
            return OnePaneTheme.emerald.opacity(0.55)
        case 3:
            return OnePaneTheme.emerald.opacity(0.78)
        default:
            return OnePaneTheme.emerald
        }
    }
}

// MARK: - Tab 4: Tools (工具 = 翻译 + 开发工具)

private enum ToolsSubTab: String, CaseIterable, Identifiable {
    case translation
    case developer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .translation: return "文本翻译"
        case .developer: return "开发工具"
        }
    }
}

private struct ToolsTabView: View {
    @EnvironmentObject private var model: AppModel
    @State private var mountedSubTabs: Set<ToolsSubTab> = [.translation]

    private var subTab: ToolsSubTab {
        model.selectedDestination == .developerTools ? .developer : .translation
    }

    var body: some View {
        VStack(spacing: 0) {
            SubSegmentBar(
                items: ToolsSubTab.allCases.map { ($0.title, $0) },
                selection: subTab
            ) { chosen in
                mountedSubTabs.insert(chosen)
                model.selectedDestination = chosen == .translation ? .translation : .developerTools
            }

            ZStack {
                if mountedSubTabs.contains(.translation) {
                    PreservedTabContainer(isVisible: subTab == .translation, model: model) {
                        TextTranslationPage()
                    }
                    .accessibilityHidden(subTab != .translation)
                }
                if mountedSubTabs.contains(.developer) {
                    PreservedTabContainer(isVisible: subTab == .developer, model: model) {
                        DeveloperToolsPage(model: model.developerTools)
                    }
                    .accessibilityHidden(subTab != .developer)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { mountedSubTabs.insert(subTab) }
        .onChange(of: model.selectedDestination) { _, _ in
            mountedSubTabs.insert(subTab)
        }
    }
}

// MARK: - Shared Sub-Segment Bar

private struct SubSegmentBar<Option: Hashable>: View {
    let items: [(title: String, value: Option)]
    let selection: Option
    let onSelect: (Option) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                SubSegmentItemButton(
                    title: item.title,
                    isSelected: item.value == selection
                ) {
                    onSelect(item.value)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.14))
        .overlay(alignment: .bottom) {
            Rectangle().fill(OnePaneTheme.hairline).frame(height: 1)
        }
    }
}

private struct SubSegmentItemButton: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? OnePaneTheme.gold : (isHovering ? OnePaneTheme.ink1 : OnePaneTheme.ink2))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isSelected ? OnePaneTheme.goldSoft : (isHovering ? Color.white.opacity(0.05) : Color.clear))
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(isSelected ? OnePaneTheme.goldBorder : Color.clear, lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

// MARK: - Unified Settings Sheet (Merging Mac 设置 + 设置)

private struct UnifiedSettingsSheet: View {
    @EnvironmentObject private var model: AppModel
    let onDismiss: () -> Void
    @StateObject private var loginItemSettings = LoginItemSettingsModel()
    @State private var showingAccessCodeEditor = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                WarmSunMark(size: 18)
                Text("设置")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(OnePaneTheme.ink1)
                Spacer()
                WarmActionButton(title: "完成", role: .primary, compact: true) {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(Color.black.opacity(0.24))

            Rectangle().fill(OnePaneTheme.hairline).frame(height: 1)

            Form {
                LoginItemSettingsSection(model: loginItemSettings)

                Section("局域网快传") {
                    Toggle(
                        "启动时自动开启局域网快传",
                        isOn: Binding(
                            get: { model.autoStartServerOnLaunch },
                            set: { model.setAutoStartServerOnLaunch($0) }
                        )
                    )
                    LabeledContent("端口", value: String(model.port))
                    LabeledContent("访问码") {
                        HStack(spacing: 10) {
                            Text(model.sessionToken)
                                .font(.system(.body, design: .monospaced))
                                .textSelection(.enabled)
                            Button("修改") {
                                showingAccessCodeEditor = true
                            }
                        }
                    }
                }

                GlobalShortcutSettingsSection()

                Section("屏幕录制权限") {
                    LabeledContent("状态") {
                        HStack(spacing: 8) {
                            WarmPillBadge(
                                text: model.hasScreenCapturePermission ? "已授权" : "未授权",
                                foreground: model.hasScreenCapturePermission ? OnePaneTheme.emerald : OnePaneTheme.amber
                            )
                            WarmActionButton(title: "打开系统设置", role: .secondary, compact: true) {
                                model.openScreenCaptureSettings()
                            }
                            if !model.hasScreenCapturePermission {
                                WarmActionButton(title: "立即重启生效", systemImage: "arrow.clockwise", role: .primary, compact: true) {
                                    model.relaunchAppForPermissions()
                                }
                            }
                        }
                    }
                    if !model.hasScreenCapturePermission {
                        WarmDraggableAppBundleBar(hint: "拖入「屏幕录制」列表，勾选后点重启生效") {
                            model.notice = "应用路径已复制"
                        }
                    }
                }

                MacScrollSettingsSection(model: model.macScrollSettings)

                ClipboardHistorySettingsSection(model: model.clipboardHistory)

                Section("Finder 右键服务") {
                    LabeledContent("服务项", value: "服务 → 复制路径")
                    Text("将\(ApplicationBrand.displayName)放入“应用程序”并打开一次即可在 Finder 右键使用。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Section("存储与关于") {
                    LabeledContent("数据目录", value: "~/Library/Application Support/crosstool")
                        .font(.system(.callout, design: .monospaced))
                    LabeledContent("版本", value: appVersion)
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 640, height: 640)
        .preferredColorScheme(.dark)
        .overlay {
            if showingAccessCodeEditor {
                ZStack {
                    Color.black.opacity(0.55)
                        .onTapGesture {
                            showingAccessCodeEditor = false
                        }

                    ShareAccessCodeEditor(accessCode: model.sessionToken) {
                        showingAccessCodeEditor = false
                    }
                    .environmentObject(model)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color(red: 0.118, green: 0.106, blue: 0.082))
                            .shadow(color: .black.opacity(0.45), radius: 22, y: 8)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(OnePaneTheme.tileBorder, lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                }
                .onExitCommand {
                    showingAccessCodeEditor = false
                }
            }
        }
    }

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        switch (version, build) {
        case let (.some(version), .some(build)):
            return "\(version) (\(build))"
        case let (.some(version), .none):
            return version
        default:
            return "2.0"
        }
    }
}

// MARK: - AppKit-Backed Tab Visibility & Cursor Helpers

private struct PreservedTabRoot<Content: View>: View {
    let model: AppModel
    let content: Content

    var body: some View {
        content
            .environmentObject(model)
            .preferredColorScheme(.dark)
            .tint(OnePaneTheme.gold)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Keeps inactive tabs mounted while truly hiding their AppKit `NSView` hierarchy.
/// SwiftUI `.opacity(0)` + `.allowsHitTesting(false)` leaves underlying `NSTextView`
/// and selectable-text cursor rects active on macOS, causing I-beam cursors from
/// hidden tabs (such as Translation) to bleed onto visible tabs (such as the
/// transfer calendar heatmap).
private struct PreservedTabContainer<Content: View>: NSViewRepresentable {
    let isVisible: Bool
    let model: AppModel
    let content: Content

    init(isVisible: Bool, model: AppModel, @ViewBuilder content: () -> Content) {
        self.isVisible = isVisible
        self.model = model
        self.content = content()
    }

    func makeNSView(context: Context) -> NSHostingView<PreservedTabRoot<Content>> {
        let hostingView = NSHostingView(
            rootView: PreservedTabRoot(model: model, content: content)
        )
        hostingView.sizingOptions = []
        hostingView.isHidden = !isVisible
        return hostingView
    }

    func updateNSView(_ nsView: NSHostingView<PreservedTabRoot<Content>>, context: Context) {
        nsView.rootView = PreservedTabRoot(model: model, content: content)
        let shouldHide = !isVisible
        if nsView.isHidden != shouldHide {
            if shouldHide,
               let window = nsView.window,
               let responderView = window.firstResponder as? NSView,
               responderView.isDescendant(of: nsView) {
                window.makeFirstResponder(nil)
            }
            nsView.isHidden = shouldHide
            nsView.window?.invalidateCursorRects(for: nsView)
            if !shouldHide {
                nsView.window?.resetCursorRects()
                NSCursor.arrow.set()
            }
        }
    }
}

/// Registers an explicit default arrow cursor rect without intercepting pointer events.
private struct ArrowCursorRectView: NSViewRepresentable {
    func makeNSView(context: Context) -> ArrowCursorNSView {
        ArrowCursorNSView()
    }

    func updateNSView(_ nsView: ArrowCursorNSView, context: Context) {
        nsView.window?.invalidateCursorRects(for: nsView)
    }
}

private final class ArrowCursorNSView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .arrow)
    }
}
