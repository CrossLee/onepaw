import AppKit
import CrossToolCore
import SwiftUI

struct ScreenshotEditorView: View {
    @ObservedObject var model: ScreenshotEditorViewModel
    @State private var showsOCRInspector = false
    @State private var currentFitScale: Double = 1.0

    private var effectiveZoomScale: Double {
        model.zoomScale ?? currentFitScale
    }

    var body: some View {
        VStack(spacing: 0) {
            topToolbar
            Rectangle()
                .fill(OnePaneTheme.hairline)
                .frame(height: 1)

            HStack(spacing: 0) {
                ZStack {
                    ScreenshotEditorCanvas(
                        model: model,
                        currentFitScale: $currentFitScale
                    )

                    // Top-center floating toast feedback
                    if let message = model.statusMessage {
                        VStack {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(OnePaneTheme.gold)
                                    .frame(width: 6, height: 6)
                                Text(message)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(OnePaneTheme.ink1)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color(red: 0.11, green: 0.10, blue: 0.085).opacity(0.92))
                            )
                            .overlay {
                                Capsule(style: .continuous)
                                    .strokeBorder(OnePaneTheme.goldBorder, lineWidth: 1)
                            }
                            .shadow(color: .black.opacity(0.32), radius: 10, y: 4)
                            .padding(.top, 10)
                            Spacer()
                        }
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    // Bottom floating HUD: centered style pill + zoom pill with zero overlap
                    VStack {
                        Spacer()
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 10) {
                                floatingStylePill
                                zoomControlPill
                            }
                            VStack(spacing: 6) {
                                floatingStylePill
                                zoomControlPill
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 12)
                    }
                }
                .animation(.easeOut(duration: 0.14), value: model.statusMessage)
                .animation(.easeOut(duration: 0.14), value: model.selectedTool)
                .animation(.easeOut(duration: 0.14), value: model.pendingCrop != nil)

                if showsOCRInspector {
                    Rectangle()
                        .fill(OnePaneTheme.hairline)
                        .frame(width: 1)
                    textRecognitionInspector
                        .frame(width: 280)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.16), value: showsOCRInspector)
        }
        .frame(minWidth: 880, minHeight: 560)
        .background(OnePaneTheme.shellBottom)
        .preferredColorScheme(.dark)
        .tint(OnePaneTheme.gold)
        .background(hiddenKeyboardShortcuts)
        .task(id: model.statusMessage) {
            guard let message = model.statusMessage,
                  model.activeTextEntry == nil,
                  model.pendingCrop == nil else {
                return
            }
            do {
                try await Task.sleep(for: .seconds(2.8))
            } catch {
                return
            }
            guard !Task.isCancelled,
                  model.statusMessage == message,
                  model.activeTextEntry == nil,
                  model.pendingCrop == nil else {
                return
            }
            model.dismissStatusMessage()
        }
        .task(id: model.textCopyMessage) {
            guard let message = model.textCopyMessage,
                  !message.hasPrefix("复制文字失败") else {
                return
            }
            do {
                try await Task.sleep(for: .seconds(2.5))
            } catch {
                return
            }
            guard !Task.isCancelled,
                  model.textCopyMessage == message else {
                return
            }
            model.dismissTextCopyMessage()
        }
    }

    // MARK: - Hidden Keyboard Shortcuts (Zoom & Crop Confirm)

    private var hiddenKeyboardShortcuts: some View {
        Group {
            Button("") { model.zoomIn(from: effectiveZoomScale) }
                .keyboardShortcut("=", modifiers: .command)
            Button("") { model.zoomIn(from: effectiveZoomScale) }
                .keyboardShortcut("+", modifiers: .command)
            Button("") { model.zoomOut(from: effectiveZoomScale) }
                .keyboardShortcut("-", modifiers: .command)
            Button("") { model.resetZoomToFit() }
                .keyboardShortcut("0", modifiers: .command)
            Button("") { model.setActualSizeZoom() }
                .keyboardShortcut("1", modifiers: .command)
            Button("") {
                if !model.cancelTextEditing() && !model.cancelPendingCrop() {
                    model.requestClose?()
                }
            }
            .keyboardShortcut(.cancelAction)
            if model.pendingCrop != nil {
                Button("") { _ = model.applyPendingCrop() }
                    .keyboardShortcut(.return, modifiers: [])
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    // MARK: - Single Slim Top Toolbar

    private var topToolbar: some View {
        HStack(spacing: 8) {
            // Grouped mainstream annotation tools
            HStack(spacing: 2) {
                toolButton(.rectangle)
                toolButton(.ellipse)
                toolButton(.arrow)
                toolButton(.line)
                toolbarGroupDivider
                toolButton(.pen)
                toolButton(.highlighter)
                toolButton(.mosaic)
                toolbarGroupDivider
                toolButton(.text)
                toolButton(.sequence)
                toolButton(.crop)
            }
            .padding(3)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.white.opacity(0.045))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(OnePaneTheme.tileBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            }

            // History + OCR
            HStack(spacing: 3) {
                WarmIconButton(
                    systemImage: "arrow.uturn.backward",
                    isDisabled: !model.canUndo || model.activeTextEntry != nil,
                    size: 28,
                    help: "撤销（⌘Z）"
                ) {
                    model.undo()
                }
                .keyboardShortcut("z", modifiers: .command)

                WarmIconButton(
                    systemImage: "arrow.uturn.forward",
                    isDisabled: !model.canRedo || model.activeTextEntry != nil,
                    size: 28,
                    help: "重做（⇧⌘Z）"
                ) {
                    model.redo()
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])

                WarmIconButton(
                    systemImage: "trash",
                    isDestructive: true,
                    isDisabled: !model.hasAnnotations && model.activeTextEntry == nil && model.pendingCrop == nil,
                    size: 28,
                    help: "清空全部标注"
                ) {
                    model.clearAnnotations()
                }

                toolbarGroupDivider

                Button {
                    showsOCRInspector.toggle()
                    if showsOCRInspector {
                        model.startAutomaticTextRecognition()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "text.viewfinder")
                            .font(.system(size: 12, weight: .medium))
                        Text("OCR")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(showsOCRInspector ? OnePaneTheme.gold : OnePaneTheme.ink2)
                    .padding(.horizontal, 9)
                    .frame(height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(showsOCRInspector ? OnePaneTheme.goldSoft : Color.white.opacity(0.04))
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(
                                showsOCRInspector ? OnePaneTheme.goldBorder : OnePaneTheme.tileBorder.opacity(0.6),
                                lineWidth: 1
                            )
                            .allowsHitTesting(false)
                    }
                }
                .buttonStyle(.plain)
                .help("提取截图中的文字（OCR）")
                .accessibilityLabel("提取文字")
            }

            Spacer(minLength: 6)

            // Primary Output Actions (inline, eliminating the 72pt bottom bar)
            HStack(spacing: 6) {
                WarmIconButton(
                    systemImage: "pin",
                    tint: OnePaneTheme.ink2,
                    size: 28,
                    help: "贴到屏幕（S）"
                ) {
                    model.pinCurrentImage()
                }

                WarmActionButton(
                    title: "保存",
                    systemImage: "square.and.arrow.down",
                    role: .secondary,
                    compact: true
                ) {
                    model.saveAsPNG()
                }
                .keyboardShortcut("s", modifiers: .command)
                .help("另存为 PNG（⌘S）")

                WarmActionButton(
                    title: "共享",
                    systemImage: "dot.radiowaves.left.and.right",
                    role: .secondary,
                    compact: true
                ) {
                    model.addToShare()
                }
                .help("加入局域网共享")

                WarmActionButton(
                    title: "复制",
                    systemImage: "doc.on.doc",
                    role: .primary,
                    compact: true
                ) {
                    model.copyToPasteboard()
                }
                .help("复制图片并关闭（⌘C）")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
        .background(OnePaneTheme.shellMid)
    }

    private var toolbarGroupDivider: some View {
        Rectangle()
            .fill(OnePaneTheme.hairline)
            .frame(width: 1, height: 16)
            .padding(.horizontal, 3)
    }

    private func toolButton(_ tool: ScreenshotEditTool) -> some View {
        let isSelected = model.selectedTool == tool
        return Button {
            model.selectTool(tool)
        } label: {
            Image(systemName: tool.systemImage)
                .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? OnePaneTheme.gold : OnePaneTheme.ink2)
                .frame(width: 30, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(isSelected ? OnePaneTheme.goldSoft : Color.clear)
                )
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                            .strokeBorder(OnePaneTheme.goldBorder, lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(tool.helpText)
        .accessibilityLabel(tool.title)
        .accessibilityValue(isSelected ? "已选择" : "未选择")
    }

    // MARK: - Floating Contextual Style Pill

    private var floatingStylePill: some View {
        HStack(spacing: 10) {
            switch model.selectedTool {
            case .crop:
                cropStyleControls
            case .mosaic:
                mosaicStyleControls
            case .rectangle, .ellipse:
                colorPaletteStrip
                pillDivider
                shapeFillToggle
                if !model.shapeIsFilled {
                    pillDivider
                    strokeWidthControls(value: $model.lineWidth, range: 2...28)
                }
            case .arrow, .line, .pen:
                colorPaletteStrip
                pillDivider
                strokeWidthControls(value: $model.lineWidth, range: 2...28)
            case .highlighter:
                colorPaletteStrip
                pillDivider
                strokeWidthControls(value: $model.highlighterWidth, range: 14...64)
            case .text:
                colorPaletteStrip
                pillDivider
                textBackgroundToggle
                pillDivider
                fontSizeControls
            case .sequence:
                colorPaletteStrip
                pillDivider
                fontSizeControls
                pillDivider
                Text("#\(model.nextSequenceNumber)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(OnePaneTheme.gold)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(OnePaneTheme.goldSoft))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(
            Capsule(style: .continuous)
                .fill(Color(red: 0.11, green: 0.10, blue: 0.085).opacity(0.92))
        )
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(OnePaneTheme.tileBorder, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.38), radius: 14, y: 5)
    }

    private var pillDivider: some View {
        Rectangle()
            .fill(OnePaneTheme.hairline)
            .frame(width: 1, height: 18)
    }

    private var colorPaletteStrip: some View {
        HStack(spacing: 5) {
            ForEach(Self.palette, id: \.self) { color in
                paletteButton(color)
            }
            ColorPicker(
                "自定义颜色",
                selection: selectedColorBinding,
                supportsOpacity: false
            )
            .labelsHidden()
            .fixedSize()
            .padding(.leading, 3)
            .help("自定义颜色")
        }
    }

    private var shapeFillToggle: some View {
        HStack(spacing: 3) {
            miniPillToggle("描边", isSelected: !model.shapeIsFilled) {
                model.shapeIsFilled = false
            }
            miniPillToggle("填充", isSelected: model.shapeIsFilled) {
                model.shapeIsFilled = true
            }
        }
    }

    private var textBackgroundToggle: some View {
        HStack(spacing: 3) {
            miniPillToggle("无底色", isSelected: !model.textHasBackground) {
                model.textHasBackground = false
            }
            miniPillToggle("底色", isSelected: model.textHasBackground) {
                model.textHasBackground = true
            }
        }
    }

    private var mosaicStyleControls: some View {
        HStack(spacing: 8) {
            HStack(spacing: 3) {
                miniPillToggle("马赛克", isSelected: model.mosaicStyle == .pixelate) {
                    model.mosaicStyle = .pixelate
                }
                miniPillToggle("模糊", isSelected: model.mosaicStyle == .blur) {
                    model.mosaicStyle = .blur
                }
            }
            pillDivider
            HStack(spacing: 3) {
                miniPillToggle("框选", isSelected: model.mosaicMode == .box) {
                    model.mosaicMode = .box
                }
                miniPillToggle("涂抹", isSelected: model.mosaicMode == .brush) {
                    model.mosaicMode = .brush
                }
            }
            pillDivider
            HStack(spacing: 6) {
                Text("强度")
                    .font(.system(size: 11))
                    .foregroundStyle(OnePaneTheme.ink3)
                Slider(value: mosaicPixelSizeBinding, in: 6...42, step: 2)
                    .frame(width: 68)
            }
            if model.mosaicMode == .brush {
                pillDivider
                HStack(spacing: 6) {
                    Text("笔刷")
                        .font(.system(size: 11))
                        .foregroundStyle(OnePaneTheme.ink3)
                    Slider(value: $model.mosaicBrushDiameter, in: 16...120, step: 2)
                        .frame(width: 68)
                }
            }
        }
    }

    private var cropStyleControls: some View {
        HStack(spacing: 8) {
            if let crop = model.pendingCrop {
                Text("\(Int(crop.width.rounded())) × \(Int(crop.height.rounded())) px")
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(OnePaneTheme.gold)
                pillDivider
                WarmActionButton(title: "取消", role: .ghost, compact: true) {
                    _ = model.cancelPendingCrop()
                }
                WarmActionButton(title: "应用裁剪", systemImage: "checkmark", role: .primary, compact: true) {
                    _ = model.applyPendingCrop()
                }
            } else {
                Image(systemName: "crop")
                    .font(.system(size: 12))
                    .foregroundStyle(OnePaneTheme.gold)
                Text("在图片上拖动框选裁剪区域")
                    .font(.system(size: 12))
                    .foregroundStyle(OnePaneTheme.ink2)
            }
        }
    }

    private func strokeWidthControls(
        value: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        let presets: [Double] = range.upperBound > 40 ? [20, 32, 48] : [3, 6, 12]
        return HStack(spacing: 6) {
            ForEach(presets, id: \.self) { preset in
                let isSelected = abs(value.wrappedValue - preset) < 1.5
                let dotSize: CGFloat = preset == presets[0] ? 5 : (preset == presets[1] ? 8 : 11)
                Button {
                    value.wrappedValue = preset
                } label: {
                    Circle()
                        .fill(isSelected ? OnePaneTheme.gold : OnePaneTheme.ink2)
                        .frame(width: dotSize, height: dotSize)
                        .frame(width: 20, height: 20)
                        .background(
                            Circle().fill(isSelected ? OnePaneTheme.goldSoft : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .help("\(Int(preset)) px")
            }
            Slider(value: value, in: range, step: 1)
                .frame(width: 66)
            Text("\(Int(value.wrappedValue))")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(OnePaneTheme.ink3)
                .frame(width: 22, alignment: .trailing)
        }
    }

    private var fontSizeControls: some View {
        HStack(spacing: 6) {
            Text("字号")
                .font(.system(size: 11))
                .foregroundStyle(OnePaneTheme.ink3)
            Slider(value: $model.textFontSize, in: 18...140, step: 1)
                .frame(width: 82)
            Text("\(Int(model.textFontSize))")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(OnePaneTheme.ink3)
                .frame(width: 26, alignment: .trailing)
        }
    }

    private func miniPillToggle(
        _ title: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? OnePaneTheme.gold : OnePaneTheme.ink2)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill(isSelected ? OnePaneTheme.goldSoft : Color.white.opacity(0.04))
                )
                .overlay {
                    if isSelected {
                        Capsule(style: .continuous)
                            .strokeBorder(OnePaneTheme.goldBorder, lineWidth: 0.8)
                    }
                }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Bottom-Right Floating Zoom & Dimension Pill

    private var zoomControlPill: some View {
        let percent = Int((effectiveZoomScale * 100).rounded())
        return HStack(spacing: 5) {
            Text("\(String(model.pixelWidth))×\(String(model.pixelHeight))")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(OnePaneTheme.ink3)
                .padding(.trailing, 3)

            Rectangle()
                .fill(OnePaneTheme.hairline)
                .frame(width: 1, height: 16)

            Button {
                model.zoomOut(from: effectiveZoomScale)
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(OnePaneTheme.ink2)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("缩小（⌘-）")

            Button {
                if model.zoomScale == nil {
                    model.setActualSizeZoom()
                } else {
                    model.resetZoomToFit()
                }
            } label: {
                Text(model.zoomScale == nil ? "适配 \(percent)%" : "\(percent)%")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(model.zoomScale == nil ? OnePaneTheme.ink2 : OnePaneTheme.gold)
                    .fixedSize()
                    .frame(minWidth: 48)
            }
            .buttonStyle(.plain)
            .help(model.zoomScale == nil ? "切换至 100% 原始比例（⌘1）" : "切换回适应窗口（⌘0）")

            Button {
                model.zoomIn(from: effectiveZoomScale)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(OnePaneTheme.ink2)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("放大（⌘+）")
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(
            Capsule(style: .continuous)
                .fill(Color(red: 0.11, green: 0.10, blue: 0.085).opacity(0.92))
        )
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(OnePaneTheme.tileBorder, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.38), radius: 14, y: 5)
    }

    // MARK: - Dark Warm Espresso OCR Inspector Drawer

    private var textRecognitionInspector: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "text.viewfinder")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(OnePaneTheme.gold)
                Text("文字识别")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(OnePaneTheme.ink1)
                Spacer()
                WarmIconButton(systemImage: "xmark", size: 24, help: "收起文字识别侧栏") {
                    showsOCRInspector = false
                }
            }

            Group {
                switch model.textRecognitionState {
                case .idle, .recognizing:
                    VStack(spacing: 12) {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在本机识别中…")
                            .font(.system(size: 12.5))
                            .foregroundStyle(OnePaneTheme.ink2)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                case .recognized:
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            WarmPillBadge(text: "\(model.recognizedCharacterCount) 字")
                            Spacer()
                            WarmActionButton(
                                title: "重新识别",
                                systemImage: "arrow.clockwise",
                                role: .ghost,
                                compact: true
                            ) {
                                model.retryTextRecognition()
                            }
                        }

                        ScrollView {
                            Text(model.recognizedText)
                                .font(.system(size: 12.5))
                                .foregroundStyle(OnePaneTheme.ink1)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                                .padding(10)
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.black.opacity(0.28))
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(OnePaneTheme.tileBorder, lineWidth: 1)
                                .allowsHitTesting(false)
                        }

                        WarmActionButton(
                            title: "复制全部文字",
                            systemImage: "doc.on.doc",
                            role: .primary,
                            compact: true
                        ) {
                            model.copyRecognizedText()
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    }

                case .empty:
                    recognitionPlaceholder(
                        systemImage: "text.magnifyingglass",
                        title: "没有识别到文字",
                        detail: "请确认截图里有清晰文字后再试一次"
                    )

                case .failed(let message):
                    recognitionPlaceholder(
                        systemImage: "exclamationmark.triangle",
                        title: "文字识别失败",
                        detail: message
                    )
                }
            }

            if let message = model.textCopyMessage {
                Text(message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(
                        message.hasPrefix("复制文字失败") ? OnePaneTheme.danger : OnePaneTheme.emerald
                    )
            }
        }
        .padding(14)
        .background(OnePaneTheme.shellMid)
    }

    private func recognitionPlaceholder(
        systemImage: String,
        title: String,
        detail: String
    ) -> some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 24))
                .foregroundStyle(OnePaneTheme.ink3)
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(OnePaneTheme.ink1)
            Text(detail)
                .font(.system(size: 11.5))
                .foregroundStyle(OnePaneTheme.ink3)
                .multilineTextAlignment(.center)
            WarmActionButton(title: "重新识别", systemImage: "arrow.clockwise", role: .secondary, compact: true) {
                model.retryTextRecognition()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Palette & Bindings

    private func paletteButton(_ color: ScreenshotRGBAColor) -> some View {
        let isSelected = model.selectedColor == color
        return Button {
            model.selectedColor = color
        } label: {
            Circle()
                .fill(color.swiftUIColor)
                .frame(width: 15, height: 15)
                .overlay {
                    Circle()
                        .stroke(Color.white.opacity(0.22), lineWidth: 0.8)
                }
                .padding(2.5)
                .overlay {
                    if isSelected {
                        Circle()
                            .stroke(OnePaneTheme.gold, lineWidth: 1.8)
                    }
                }
        }
        .buttonStyle(.plain)
        .help("选择颜色")
    }

    private var selectedColorBinding: Binding<Color> {
        Binding(
            get: { model.selectedColor.swiftUIColor },
            set: { color in
                guard let converted = NSColor(color).usingColorSpace(.sRGB) else { return }
                model.selectedColor = ScreenshotRGBAColor(
                    red: converted.redComponent,
                    green: converted.greenComponent,
                    blue: converted.blueComponent,
                    alpha: 1
                )
            }
        )
    }

    private var mosaicPixelSizeBinding: Binding<Double> {
        Binding(
            get: { model.mosaicPixelSize },
            set: { model.chooseMosaicPixelSize($0) }
        )
    }

    private static let palette: [ScreenshotRGBAColor] = [
        .red, .orange, .yellow, .green, .blue, .purple, .white, .black
    ]
}

// MARK: - Full-Bleed Zoomable Editor Canvas

private struct ScreenshotEditorCanvas: View {
    @ObservedObject var model: ScreenshotEditorViewModel
    @Binding var currentFitScale: Double

    private static let canvasCoordinateSpaceName = "ScreenshotEditorCanvas"

    private var screenBackingScale: CGFloat {
        max(1, NSScreen.main?.backingScaleFactor ?? 2)
    }

    var body: some View {
        GeometryReader { proxy in
            let backingScale = screenBackingScale
            let logicalWidth = CGFloat(max(1, model.pixelWidth)) / backingScale
            let logicalHeight = CGFloat(max(1, model.pixelHeight)) / backingScale
            let fitScale = computeFitScale(
                logicalWidth: logicalWidth,
                logicalHeight: logicalHeight,
                viewport: proxy.size
            )
            let appliedScale = CGFloat(model.zoomScale ?? Double(fitScale))
            let displayWidth = max(1, logicalWidth * appliedScale)
            let displayHeight = max(1, logicalHeight * appliedScale)
            let stageWidth = max(proxy.size.width, displayWidth + 32)
            let stageHeight = max(proxy.size.height, displayHeight + 84)
            let imageRect = CGRect(
                x: (stageWidth - displayWidth) / 2,
                y: max(12, (stageHeight - displayHeight - 40) / 2),
                width: displayWidth,
                height: displayHeight
            )

            ScrollView([.horizontal, .vertical], showsIndicators: model.zoomScale != nil) {
                ZStack {
                    Color(red: 0.068, green: 0.064, blue: 0.058)

                    Image(decorative: model.previewImage, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: imageRect.width, height: imageRect.height)
                        .position(x: imageRect.midX, y: imageRect.midY)
                        .shadow(color: .black.opacity(0.45), radius: 18, y: 6)

                    ScreenshotDraftOverlay(
                        operation: activeVisualOperation,
                        mosaicImage: model.mosaicPreviewImage,
                        imageRect: imageRect,
                        pixelWidth: model.pixelWidth,
                        pixelHeight: model.pixelHeight
                    )

                    Rectangle()
                        .fill(Color.white.opacity(0.001))
                        .contentShape(Rectangle())
                        .frame(width: imageRect.width, height: imageRect.height)
                        .position(x: imageRect.midX, y: imageRect.midY)
                        .highPriorityGesture(drawingGesture(imageRect: imageRect))
                        .accessibilityHidden(true)

                    if let entry = model.activeTextEntry {
                        ScreenshotTextEntryEditor(model: model, entryID: entry.id)
                            .frame(width: entry.kind == .sequence ? 390 : 300)
                            .position(
                                textEditorPosition(
                                    for: entry,
                                    imageRect: imageRect
                                )
                            )
                            .id(entry.id)
                    }

                    Rectangle()
                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                        .frame(width: imageRect.width, height: imageRect.height)
                        .position(x: imageRect.midX, y: imageRect.midY)
                        .allowsHitTesting(false)
                }
                .frame(width: stageWidth, height: stageHeight)
                .coordinateSpace(name: Self.canvasCoordinateSpaceName)
            }
            .background(Color(red: 0.068, green: 0.064, blue: 0.058))
            .onAppear {
                updateFitScaleIfNeeded(Double(fitScale))
            }
            .onChange(of: proxy.size) { _, _ in
                updateFitScaleIfNeeded(Double(fitScale))
            }
            .onChange(of: model.pixelWidth) { _, _ in
                updateFitScaleIfNeeded(Double(fitScale))
            }
            .onChange(of: model.pixelHeight) { _, _ in
                updateFitScaleIfNeeded(Double(fitScale))
            }
        }
    }

    private var activeVisualOperation: ScreenshotEditOperation? {
        if let draft = model.draftOperation {
            return draft
        }
        if let pendingCrop = model.pendingCrop {
            return .crop(pendingCrop)
        }
        return nil
    }

    private func updateFitScaleIfNeeded(_ value: Double) {
        guard value.isFinite, value > 0 else { return }
        if abs(currentFitScale - value) > 0.002 {
            DispatchQueue.main.async {
                currentFitScale = value
            }
        }
    }

    private func computeFitScale(
        logicalWidth: CGFloat,
        logicalHeight: CGFloat,
        viewport: CGSize
    ) -> CGFloat {
        // Reserve only tight breathing margins so the screenshot stays as large as possible.
        let availableWidth = max(1, viewport.width - 24)
        let availableHeight = max(1, viewport.height - 64)
        return min(
            availableWidth / max(1, logicalWidth),
            availableHeight / max(1, logicalHeight)
        )
    }

    private func drawingGesture(imageRect: CGRect) -> some Gesture {
        DragGesture(
            minimumDistance: 0,
            coordinateSpace: .named(Self.canvasCoordinateSpaceName)
        )
        .onChanged { value in
            let router = ScreenshotEditorCanvasInteractionRouter(
                coordinateMapper: coordinateMapper(for: imageRect)
            )
            perform(router.actions(
                for: .changed(
                    startLocation: displayPoint(value.startLocation),
                    location: displayPoint(value.location),
                    hasDraftOperation: model.draftOperation != nil
                ),
                selectedTool: model.selectedTool
            ))
        }
        .onEnded { value in
            let router = ScreenshotEditorCanvasInteractionRouter(
                coordinateMapper: coordinateMapper(for: imageRect)
            )
            perform(router.actions(
                for: .ended(
                    startLocation: displayPoint(value.startLocation),
                    location: displayPoint(value.location)
                ),
                selectedTool: model.selectedTool
            ))
        }
    }

    private func displayPoint(_ point: CGPoint) -> ScreenshotEditDisplayPoint {
        ScreenshotEditDisplayPoint(x: Double(point.x), y: Double(point.y))
    }

    private func perform(
        _ actions: [ScreenshotEditorCanvasInteractionRouter.Action]
    ) {
        for action in actions {
            switch action {
            case .beginInteraction(let point):
                model.beginInteraction(at: point)
            case .updateInteraction(let point):
                model.updateInteraction(to: point)
            case .endInteraction(let point):
                model.endInteraction(at: point)
            case .beginTextEditing(let point):
                model.beginTextEditing(at: point)
            }
        }
    }

    private func coordinateMapper(for imageRect: CGRect) -> ScreenshotEditCoordinateMapper {
        ScreenshotEditCoordinateMapper(
            displayOriginX: Double(imageRect.minX),
            displayOriginY: Double(imageRect.minY),
            displayWidth: Double(imageRect.width),
            displayHeight: Double(imageRect.height),
            imagePixelWidth: model.pixelWidth,
            imagePixelHeight: model.pixelHeight
        )
    }

    private func textEditorPosition(
        for entry: ScreenshotTextEditingDraft,
        imageRect: CGRect
    ) -> CGPoint {
        let mapper = coordinateMapper(for: imageRect)
        let mapped = mapper.displayPoint(from: entry.origin)
        let editorWidth: CGFloat = entry.kind == .sequence ? 390 : 300
        let editorHeight: CGFloat = 48
        let markerHeight: CGFloat
        if entry.kind == .sequence,
           case .sequence(let annotation) = entry.operation {
            markerHeight = CGFloat(
                mapper.displayLength(fromImagePixels: annotation.badgeDiameter)
            )
        } else {
            markerHeight = CGFloat(
                mapper.displayLength(fromImagePixels: entry.fontSize)
            )
        }

        let minimumX = imageRect.minX + editorWidth / 2 + 4
        let maximumX = imageRect.maxX - editorWidth / 2 - 4
        let x = minimumX <= maximumX
            ? min(max(CGFloat(mapped.x) + editorWidth / 2, minimumX), maximumX)
            : imageRect.midX

        let below = CGFloat(mapped.y) + markerHeight + 8 + editorHeight / 2
        let above = CGFloat(mapped.y) - 8 - editorHeight / 2
        let y: CGFloat
        if below + editorHeight / 2 <= imageRect.maxY - 4 {
            y = below
        } else {
            y = max(imageRect.minY + editorHeight / 2 + 4, above)
        }
        return CGPoint(x: x, y: y)
    }
}

// MARK: - Inline Text & Sequence Editor Popover

private struct ScreenshotTextEntryEditor: View {
    private enum Field: Hashable {
        case number
        case text
    }

    @ObservedObject var model: ScreenshotEditorViewModel
    let entryID: UUID
    @FocusState private var focusedField: Field?

    var body: some View {
        if let entry = model.activeTextEntry, entry.id == entryID {
            HStack(spacing: 7) {
                if entry.kind == .sequence {
                    TextField("1", text: numberBinding)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundStyle(OnePaneTheme.gold)
                        .multilineTextAlignment(.center)
                        .frame(width: 58, height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.white.opacity(0.08))
                        )
                        .focused($focusedField, equals: .number)
                        .onSubmit { focusedField = .text }
                        .accessibilityLabel("序号")
                        .accessibilityHint("可输入 1 到 999999，完成后下一项会自动加一")
                }

                TextField(
                    entry.kind == .sequence ? "输入说明（可选）" : "输入文字",
                    text: textBinding
                )
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(OnePaneTheme.ink1)
                .focused($focusedField, equals: .text)
                .onSubmit {
                    model.commitTextEditing()
                    focusedField = nil
                }
                .accessibilityLabel(
                    entry.kind == .sequence ? "说明文字" : "标注文字"
                )

                Button {
                    model.commitTextEditing()
                    focusedField = nil
                } label: {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16))
                }
                .buttonStyle(.plain)
                .foregroundStyle(OnePaneTheme.gold)
                .help("完成文字标注（Return）")
                .accessibilityLabel("完成文字标注")

                Button {
                    model.cancelTextEditing()
                    focusedField = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                }
                .buttonStyle(.plain)
                .foregroundStyle(OnePaneTheme.ink3)
                .help("取消本次文字标注（Esc）")
                .accessibilityLabel("取消本次文字标注")
            }
            .padding(.horizontal, 10)
            .frame(height: 42)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(red: 0.12, green: 0.11, blue: 0.09).opacity(0.95))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(OnePaneTheme.goldBorder, lineWidth: 1.2)
            }
            .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
            .onExitCommand {
                model.cancelTextEditing()
                focusedField = nil
            }
            .task(id: entryID) {
                await Task.yield()
                guard model.activeTextEntry?.id == entryID else { return }
                focusedField = .text
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(
                entry.kind == .sequence
                    ? "编辑序号 \(entry.resolvedNumber) 和说明文字"
                    : "编辑文字标注"
            )
        }
    }

    private var textBinding: Binding<String> {
        Binding(
            get: { model.activeTextEntry?.text ?? "" },
            set: { model.updateActiveText($0) }
        )
    }

    private var numberBinding: Binding<String> {
        Binding(
            get: { model.activeTextEntry?.numberText ?? "" },
            set: { model.updateActiveSequenceNumber($0) }
        )
    }
}

// MARK: - Live Vector & Redaction Draft Overlay

private struct ScreenshotDraftOverlay: View {
    let operation: ScreenshotEditOperation?
    let mosaicImage: CGImage?
    let imageRect: CGRect
    let pixelWidth: Int
    let pixelHeight: Int

    var body: some View {
        Canvas { context, _ in
            guard let operation else { return }
            switch operation {
            case .freehand(let stroke):
                drawFreehand(stroke, context: &context)
            case .highlighter(let stroke):
                drawHighlighter(stroke, context: &context)
            case .mosaic(let stroke):
                drawMosaic(stroke, context: &context)
            case .mosaicRect(let annotation):
                drawMosaicRect(annotation, context: &context)
            case .rectangle(let annotation):
                drawRectangle(annotation, context: &context)
            case .ellipse(let annotation):
                drawEllipse(annotation, context: &context)
            case .line(let annotation):
                drawLine(annotation, context: &context)
            case .arrow(let annotation):
                drawArrow(annotation, context: &context)
            case .text(let annotation):
                drawText(annotation, context: &context)
            case .sequence(let annotation):
                drawSequence(annotation, context: &context)
            case .crop(let annotation):
                drawCrop(annotation, context: &context)
            }
        }
        .allowsHitTesting(false)
    }

    private func drawFreehand(_ stroke: ScreenshotFreehandStroke, context: inout GraphicsContext) {
        guard let first = stroke.points.first else { return }
        let width = displayLength(stroke.lineWidth)
        if stroke.points.count == 1 {
            let center = displayPoint(first)
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - width / 2, y: center.y - width / 2, width: width, height: width)),
                with: .color(stroke.color.swiftUIColor)
            )
            return
        }

        var path = Path()
        path.move(to: displayPoint(first))
        for point in stroke.points.dropFirst() {
            path.addLine(to: displayPoint(point))
        }
        context.stroke(
            path,
            with: .color(stroke.color.swiftUIColor),
            style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
        )
    }

    private func drawHighlighter(_ stroke: ScreenshotHighlighterStroke, context: inout GraphicsContext) {
        guard let first = stroke.points.first else { return }
        let width = displayLength(stroke.lineWidth)
        let color = stroke.color.swiftUIColor.opacity(stroke.opacity)
        if stroke.points.count == 1 {
            let center = displayPoint(first)
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - width / 2, y: center.y - width / 2, width: width, height: width)),
                with: .color(color)
            )
            return
        }

        var path = Path()
        path.move(to: displayPoint(first))
        for point in stroke.points.dropFirst() {
            path.addLine(to: displayPoint(point))
        }
        context.stroke(
            path,
            with: .color(color),
            style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
        )
    }

    private func drawMosaic(_ stroke: ScreenshotMosaicStroke, context: inout GraphicsContext) {
        guard let first = stroke.points.first, let mosaicImage else { return }
        let diameter = displayLength(stroke.brushDiameter)
        let mask: Path
        if stroke.points.count == 1 {
            let center = displayPoint(first)
            mask = Path(ellipseIn: CGRect(
                x: center.x - diameter / 2,
                y: center.y - diameter / 2,
                width: diameter,
                height: diameter
            ))
        } else {
            var path = Path()
            path.move(to: displayPoint(first))
            for point in stroke.points.dropFirst() {
                path.addLine(to: displayPoint(point))
            }
            mask = path.strokedPath(StrokeStyle(
                lineWidth: diameter,
                lineCap: .round,
                lineJoin: .round
            ))
        }

        context.clip(to: mask)
        context.draw(Image(decorative: mosaicImage, scale: 1), in: imageRect)
    }

    private func drawMosaicRect(
        _ annotation: ScreenshotMosaicRectAnnotation,
        context: inout GraphicsContext
    ) {
        let start = displayPoint(annotation.start)
        let end = displayPoint(annotation.end)
        let rect = CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
        guard rect.width >= 1, rect.height >= 1 else { return }

        if let mosaicImage {
            context.drawLayer { layer in
                layer.clip(to: Path(rect))
                layer.draw(Image(decorative: mosaicImage, scale: 1), in: imageRect)
            }
        }
        context.stroke(
            Path(rect),
            with: .color(OnePaneTheme.gold.opacity(0.85)),
            style: StrokeStyle(lineWidth: 1.2, dash: [5, 3])
        )
    }

    private func drawRectangle(
        _ annotation: ScreenshotRectangleAnnotation,
        context: inout GraphicsContext
    ) {
        let start = displayPoint(annotation.start)
        let end = displayPoint(annotation.end)
        let rect = CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
        if annotation.isFilled {
            context.fill(Path(rect), with: .color(annotation.color.swiftUIColor))
        } else {
            context.stroke(
                Path(rect),
                with: .color(annotation.color.swiftUIColor),
                style: StrokeStyle(
                    lineWidth: displayLength(annotation.lineWidth),
                    lineCap: .round,
                    lineJoin: .round
                )
            )
        }
    }

    private func drawEllipse(
        _ annotation: ScreenshotEllipseAnnotation,
        context: inout GraphicsContext
    ) {
        let start = displayPoint(annotation.start)
        let end = displayPoint(annotation.end)
        let rect = CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
        if annotation.isFilled {
            context.fill(Path(ellipseIn: rect), with: .color(annotation.color.swiftUIColor))
        } else {
            context.stroke(
                Path(ellipseIn: rect),
                with: .color(annotation.color.swiftUIColor),
                style: StrokeStyle(lineWidth: displayLength(annotation.lineWidth))
            )
        }
    }

    private func drawLine(
        _ annotation: ScreenshotLineAnnotation,
        context: inout GraphicsContext
    ) {
        var path = Path()
        path.move(to: displayPoint(annotation.start))
        path.addLine(to: displayPoint(annotation.end))
        context.stroke(
            path,
            with: .color(annotation.color.swiftUIColor),
            style: StrokeStyle(lineWidth: displayLength(annotation.lineWidth), lineCap: .round)
        )
    }

    private func drawArrow(_ annotation: ScreenshotArrowAnnotation, context: inout GraphicsContext) {
        let start = displayPoint(annotation.start)
        let end = displayPoint(annotation.end)
        let width = displayLength(annotation.lineWidth)
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        let sourceLength = hypot(
            annotation.end.x - annotation.start.x,
            annotation.end.y - annotation.start.y
        )
        guard sourceLength >= 1, length > 0 else { return }
        let sourceHeadLength = min(
            max(annotation.lineWidth * 4.5, 12),
            max(12, sourceLength * 0.36)
        )
        let headLength = displayLength(sourceHeadLength)
        let angle = atan2(dy, dx)
        let spread = CGFloat.pi / 6

        var path = Path()
        path.move(to: start)
        path.addLine(to: end)
        path.move(to: CGPoint(
            x: end.x - headLength * cos(angle - spread),
            y: end.y - headLength * sin(angle - spread)
        ))
        path.addLine(to: end)
        path.addLine(to: CGPoint(
            x: end.x - headLength * cos(angle + spread),
            y: end.y - headLength * sin(angle + spread)
        ))
        context.stroke(
            path,
            with: .color(annotation.color.swiftUIColor),
            style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
        )
    }

    private func drawText(
        _ annotation: ScreenshotTextAnnotation,
        context: inout GraphicsContext
    ) {
        guard !annotation.text.isEmpty else { return }
        let fontSize = displayLength(annotation.fontSize)
        let origin = displayPoint(annotation.origin)
        let textColor = annotation.hasBackground
            ? annotation.color.contrastingTextColor.swiftUIColor
            : annotation.color.swiftUIColor
        let resolved = context.resolve(
            Text(annotation.text)
                .font(.system(size: fontSize, weight: .medium))
                .foregroundStyle(textColor)
        )
        if annotation.hasBackground {
            let textSize = resolved.measure(in: imageRect.size)
            let padX = max(4, displayLength(max(8, annotation.fontSize * 0.32)))
            let padY = max(2, displayLength(max(5, annotation.fontSize * 0.18)))
            let pillRect = CGRect(
                x: origin.x,
                y: origin.y,
                width: textSize.width + padX * 2,
                height: textSize.height + padY * 2
            )
            let radius = min(pillRect.height / 2, max(4, displayLength(max(6, annotation.fontSize * 0.24))))
            context.fill(
                Path(roundedRect: pillRect, cornerRadius: radius),
                with: .color(annotation.color.swiftUIColor)
            )
            context.draw(
                resolved,
                at: CGPoint(x: pillRect.minX + padX, y: pillRect.minY + padY),
                anchor: .topLeading
            )
        } else {
            context.draw(resolved, at: origin, anchor: .topLeading)
        }
    }

    private func drawSequence(
        _ annotation: ScreenshotSequenceAnnotation,
        context: inout GraphicsContext
    ) {
        let origin = displayPoint(annotation.origin)
        let diameter = displayLength(annotation.badgeDiameter)
        let badgeRect = CGRect(
            x: origin.x,
            y: origin.y,
            width: diameter,
            height: diameter
        )
        context.fill(
            Path(ellipseIn: badgeRect),
            with: .color(annotation.color.swiftUIColor)
        )
        context.draw(
            Text(String(annotation.number))
                .font(.system(
                    size: displayLength(annotation.badgeFontSize),
                    weight: .bold,
                    design: .rounded
                ))
                .monospacedDigit()
                .foregroundStyle(annotation.color.contrastingTextColor.swiftUIColor),
            at: CGPoint(x: badgeRect.midX, y: badgeRect.midY),
            anchor: .center
        )

        guard !annotation.text.isEmpty else { return }
        context.draw(
            Text(annotation.text)
                .font(.system(
                    size: displayLength(annotation.fontSize),
                    weight: .medium
                ))
                .foregroundStyle(annotation.color.swiftUIColor),
            at: CGPoint(
                x: badgeRect.maxX + displayLength(annotation.textGap),
                y: badgeRect.midY
            ),
            anchor: .leading
        )
    }

    private func drawCrop(
        _ annotation: ScreenshotCropAnnotation,
        context: inout GraphicsContext
    ) {
        let start = displayPoint(annotation.start)
        let end = displayPoint(annotation.end)
        let cropRect = CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
        guard cropRect.width >= 2, cropRect.height >= 2 else { return }

        // Dim exterior outside the selected crop box
        var scrim = Path()
        scrim.addRect(imageRect)
        scrim.addRect(cropRect)
        context.fill(scrim, with: .color(.black.opacity(0.56)), style: FillStyle(eoFill: true))

        // Rule-of-thirds grid inside crop box
        var thirds = Path()
        for step in 1...2 {
            let fraction = CGFloat(step) / 3
            thirds.move(to: CGPoint(x: cropRect.minX + cropRect.width * fraction, y: cropRect.minY))
            thirds.addLine(to: CGPoint(x: cropRect.minX + cropRect.width * fraction, y: cropRect.maxY))
            thirds.move(to: CGPoint(x: cropRect.minX, y: cropRect.minY + cropRect.height * fraction))
            thirds.addLine(to: CGPoint(x: cropRect.maxX, y: cropRect.minY + cropRect.height * fraction))
        }
        context.stroke(thirds, with: .color(.white.opacity(0.28)), lineWidth: 0.75)

        // Gold border around crop box
        context.stroke(
            Path(cropRect),
            with: .color(OnePaneTheme.gold),
            lineWidth: 1.6
        )

        // Crisp corner L-handles
        let handleLen = min(14, min(cropRect.width, cropRect.height) / 3)
        var handles = Path()
        let corners: [(CGPoint, CGFloat, CGFloat)] = [
            (CGPoint(x: cropRect.minX, y: cropRect.minY), 1, 1),
            (CGPoint(x: cropRect.maxX, y: cropRect.minY), -1, 1),
            (CGPoint(x: cropRect.minX, y: cropRect.maxY), 1, -1),
            (CGPoint(x: cropRect.maxX, y: cropRect.maxY), -1, -1),
        ]
        for (corner, dx, dy) in corners {
            handles.move(to: CGPoint(x: corner.x + dx * handleLen, y: corner.y))
            handles.addLine(to: corner)
            handles.addLine(to: CGPoint(x: corner.x, y: corner.y + dy * handleLen))
        }
        context.stroke(
            handles,
            with: .color(.white),
            style: StrokeStyle(lineWidth: 2.6, lineCap: .square, lineJoin: .miter)
        )
    }

    private func displayPoint(_ point: ScreenshotEditPoint) -> CGPoint {
        let point = coordinateMapper.displayPoint(from: point)
        return CGPoint(x: point.x, y: point.y)
    }

    private func displayLength(_ pixels: Double) -> CGFloat {
        CGFloat(coordinateMapper.displayLength(fromImagePixels: pixels))
    }

    private var coordinateMapper: ScreenshotEditCoordinateMapper {
        ScreenshotEditCoordinateMapper(
            displayOriginX: Double(imageRect.minX),
            displayOriginY: Double(imageRect.minY),
            displayWidth: Double(imageRect.width),
            displayHeight: Double(imageRect.height),
            imagePixelWidth: pixelWidth,
            imagePixelHeight: pixelHeight
        )
    }
}

private extension ScreenshotEditTool {
    var title: String {
        switch self {
        case .rectangle: "矩形"
        case .ellipse: "椭圆"
        case .arrow: "箭头"
        case .line: "直线"
        case .pen: "画笔"
        case .highlighter: "荧光笔"
        case .mosaic: "马赛克/模糊"
        case .text: "文字"
        case .sequence: "序号"
        case .crop: "裁剪"
        }
    }

    var systemImage: String {
        switch self {
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .arrow: "arrow.up.right"
        case .line: "line.diagonal"
        case .pen: "pencil.tip"
        case .highlighter: "highlighter"
        case .mosaic: "checkerboard.rectangle"
        case .text: "character.cursor.ibeam"
        case .sequence: "1.circle"
        case .crop: "crop"
        }
    }

    var helpText: String {
        switch self {
        case .rectangle: "矩形：支持描边或填充"
        case .ellipse: "椭圆：支持描边或填充"
        case .arrow: "箭头"
        case .line: "直线"
        case .pen: "画笔"
        case .highlighter: "荧光笔：半透明高亮标记"
        case .mosaic: "马赛克 / 模糊：支持框选或涂抹打码"
        case .text: "文字：单击图片输入，可选底色胶囊"
        case .sequence: "序号：单击自动递增，可附带说明文字"
        case .crop: "裁剪：拖动框选裁切区域，支持撤销"
        }
    }
}

private extension ScreenshotRGBAColor {
    var swiftUIColor: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    var contrastingTextColor: ScreenshotRGBAColor {
        let luminance = red * 0.2126 + green * 0.7152 + blue * 0.0722
        return luminance > 0.58 ? .black : .white
    }
}
