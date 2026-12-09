import AppKit
import Carbon.HIToolbox
import CoreImage.CIFilterBuiltins
import CrossToolCore
import ImageIO
import SwiftUI
#if canImport(Translation)
import Translation
#endif
import UniformTypeIdentifiers

// MARK: - Flash Bar View Model

struct QuickFlashActionItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    let shortcutHint: String
    let perform: @MainActor () -> Void
}

@MainActor
final class QuickFlashViewModel: ObservableObject {
    @Published var query = "" {
        didSet {
            guard query != oldValue else { return }
            selectedIndex = 0
            inlineOutputTitle = nil
            inlineOutputText = nil
            inlineQRValue = nil
            scheduleAutoTranslationForTypedQueryIfNeeded()
        }
    }
    @Published var content: QuickFlashContent = .empty
    @Published var selectedIndex = 0
    @Published var isBusy = false
    @Published var inlineOutputTitle: String?
    @Published var inlineOutputText: String?
    @Published var inlineQRValue: String?
    @Published var previewImage: NSImage?
    @Published var attachedImageData: Data?
    @Published var attachedImageURL: URL?

    // Inline translation state (executed right inside Flash Bar on macOS 15+)
    @Published var inlineTranslationTriggerID: UUID?
    @Published var inlineTranslationSourceText: String?
    @Published var inlineTranslationDirection: QuickTranslationDirection?
    @Published var inlineTranslationResult: String?
    @Published var inlineTranslationError: String?
    @Published var isTranslatingInline = false

    private weak var appModel: AppModel?
    private let dismissPanel: () -> Void
    private var backgroundTask: Task<Void, Never>?
    private var autoTranslateDebounceTask: Task<Void, Never>?

    init(appModel: AppModel, dismissPanel: @escaping () -> Void) {
        self.appModel = appModel
        self.dismissPanel = dismissPanel
    }

    deinit {
        backgroundTask?.cancel()
        autoTranslateDebounceTask?.cancel()
    }

    func prepareOnOpen(shouldAutoAttachClipboard: Bool) {
        backgroundTask?.cancel()
        autoTranslateDebounceTask?.cancel()
        query = ""
        selectedIndex = 0
        isBusy = false
        inlineOutputTitle = nil
        inlineOutputText = nil
        inlineQRValue = nil
        resetInlineTranslation()
        clearAttachment()

        if shouldAutoAttachClipboard, !IsSecureEventInputEnabled() {
            attachFromPasteboard(NSPasteboard.general)
        }
    }

    func resetInlineTranslation() {
        autoTranslateDebounceTask?.cancel()
        autoTranslateDebounceTask = nil
        inlineTranslationTriggerID = nil
        inlineTranslationSourceText = nil
        inlineTranslationDirection = nil
        inlineTranslationResult = nil
        inlineTranslationError = nil
        isTranslatingInline = false
    }

    func triggerInlineTranslation(for rawText: String) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard #available(macOS 15.0, *) else {
            appModel?.presentTextTranslation(with: trimmed)
            dismissPanel()
            return
        }
        let direction = QuickTranslationDirectionResolver.direction(for: trimmed)
            ?? .englishToChinese
        inlineTranslationSourceText = trimmed
        inlineTranslationDirection = direction
        inlineTranslationResult = nil
        inlineTranslationError = nil
        isTranslatingInline = true
        inlineTranslationTriggerID = UUID()
    }

    func completeInlineTranslation(requestID: UUID, translatedText: String) {
        guard inlineTranslationTriggerID == requestID else { return }
        isTranslatingInline = false
        inlineTranslationError = nil
        inlineTranslationResult = translatedText
    }

    func failInlineTranslation(requestID: UUID, message: String) {
        guard inlineTranslationTriggerID == requestID else { return }
        isTranslatingInline = false
        inlineTranslationResult = nil
        inlineTranslationError = message
    }

    func copyInlineTranslationAndDismiss() {
        guard let result = inlineTranslationResult, !result.isEmpty else { return }
        copyStringAndDismiss(result, notice: "译文已复制")
    }

    func openInlineTranslationInMainWindow() {
        guard let source = inlineTranslationSourceText else { return }
        appModel?.presentTextTranslation(with: source)
        dismissPanel()
    }

    private func scheduleAutoTranslationForTypedQueryIfNeeded() {
        resetInlineTranslation()
        guard content == .empty else { return }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2,
              QuickFlashEngine.evaluateInline(trimmed) == nil else {
            return
        }
        let classified = QuickFlashEngine.classifyText(trimmed)
        guard case .text(let value) = classified,
              QuickFlashEngine.searchCommands(trimmed).isEmpty,
              QuickTranslationDirectionResolver.direction(for: value) != nil else {
            return
        }

        autoTranslateDebounceTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(340))
            } catch {
                return
            }
            guard !Task.isCancelled, let self else { return }
            guard self.content == .empty,
                  self.query.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed else {
                return
            }
            self.triggerInlineTranslation(for: value)
        }
    }

    func pasteFromClipboard() {
        guard !IsSecureEventInputEnabled() else {
            appModel?.notice = "安全输入区域不会读取剪贴板"
            return
        }
        attachFromPasteboard(NSPasteboard.general)
    }

    func attachDroppedURLs(_ urls: [URL]) {
        let fileURLs = urls.filter(\.isFileURL)
        guard !fileURLs.isEmpty else { return }
        attachFileURLs(fileURLs)
    }

    func clearAttachment() {
        backgroundTask?.cancel()
        resetInlineTranslation()
        content = .empty
        previewImage = nil
        attachedImageData = nil
        attachedImageURL = nil
        inlineOutputTitle = nil
        inlineOutputText = nil
        inlineQRValue = nil
        isBusy = false
        selectedIndex = 0
    }

    private func attachFromPasteboard(_ pasteboard: NSPasteboard) {
        // 1. Copied file URLs (e.g. from Finder)
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true,
        ]) as? [URL], !urls.isEmpty {
            attachFileURLs(urls)
            return
        }

        // 2. Copied raster image data (PNG or TIFF)
        if let pngData = pasteboard.data(forType: .png) {
            attachRawImageData(pngData, formatLabel: "PNG")
            return
        }
        if let tiffData = pasteboard.data(forType: .tiff) {
            attachRawImageData(tiffData, formatLabel: "TIFF")
            return
        }

        // 3. Copied text (auto-classified into Color / Timestamp / URL / JSON / Base64 / Text)
        if let string = pasteboard.string(forType: .string) {
            let classified = QuickFlashEngine.classifyText(string)
            if classified != .empty {
                clearAttachment()
                content = classified
                if case .url(let raw, _, _) = classified {
                    inlineQRValue = raw
                } else if case .text(let value) = classified,
                          value.count <= 280,
                          QuickTranslationDirectionResolver.direction(for: value) != nil {
                    triggerInlineTranslation(for: value)
                }
            }
        }
    }

    private func attachFileURLs(_ urls: [URL]) {
        clearAttachment()
        if urls.count == 1, let single = urls.first, QuickFlashEngine.isImageFile(single) {
            let values = try? single.resourceValues(forKeys: [.fileSizeKey])
            let byteCount = Int64(values?.fileSize ?? 0)
            let dims = Self.probeImageDimensions(url: single)
            let ext = single.pathExtension.isEmpty ? "IMG" : single.pathExtension.uppercased()
            attachedImageURL = single
            content = .image(
                pixelWidth: dims.width,
                pixelHeight: dims.height,
                byteCount: byteCount,
                formatLabel: ext,
                fileURL: single
            )
            loadPreviewThumbnail(for: single)
            return
        }

        var totalBytes: Int64 = 0
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey])
            totalBytes += Int64(values?.fileSize ?? 0)
        }
        let allImages = !urls.isEmpty && urls.allSatisfy(QuickFlashEngine.isImageFile)
        content = .files(urls: urls, totalBytes: totalBytes, allAreImages: allImages)
    }

    private func attachRawImageData(_ data: Data, formatLabel: String) {
        clearAttachment()
        let dims = Self.probeImageDimensions(data: data)
        attachedImageData = data
        content = .image(
            pixelWidth: dims.width,
            pixelHeight: dims.height,
            byteCount: Int64(data.count),
            formatLabel: formatLabel,
            fileURL: nil
        )
        loadPreviewThumbnail(for: data)
    }

    private func loadPreviewThumbnail(for url: URL) {
        backgroundTask = Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 180,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return }
            let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            await MainActor.run { [weak self] in
                guard !Task.isCancelled else { return }
                self?.previewImage = img
            }
        }
    }

    private func loadPreviewThumbnail(for data: Data) {
        backgroundTask = Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 180,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return }
            let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            await MainActor.run { [weak self] in
                guard !Task.isCancelled else { return }
                self?.previewImage = img
            }
        }
    }

    // MARK: - Inline Live Evaluation & Matched Actions

    var inlineEvaluation: QuickFlashInlineEvaluation? {
        guard content == .empty else { return nil }
        return QuickFlashEngine.evaluateInline(query)
    }

    var chipTitle: String? {
        switch content {
        case .empty:
            return nil
        case .image(let w, let h, _, let fmt, _):
            return w > 0 ? "\(w)×\(h) · \(fmt)" : fmt
        case .files(let urls, _, _):
            if urls.count == 1 { return urls[0].lastPathComponent }
            return "\(urls[0].lastPathComponent) (+\(urls.count - 1))"
        case .json(_, _, _, let bytes):
            return "JSON · \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))"
        case .url(_, let host, _):
            return host
        case .color(let hex, _, _, _, _, _):
            return hex
        case .timestamp(let raw, _, _, _):
            return raw
        case .base64:
            return "Base64"
        case .text(let value):
            let singleLine = value
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\n", with: " ")
            return singleLine.count > 22 ? String(singleLine.prefix(22)) + "…" : singleLine
        }
    }

    /// Content actively displayed in the preview card (attached chip or manually typed structured text).
    var displayedContent: QuickFlashContent {
        if content != .empty {
            return content
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, inlineEvaluation == nil else {
            return .empty
        }
        let classified = QuickFlashEngine.classifyText(trimmed)
        switch classified {
        case .json, .url, .color, .timestamp, .base64:
            return classified
        default:
            return .empty
        }
    }

    var matchedActions: [QuickFlashActionItem] {
        guard let model = appModel else { return [] }

        if let eval = inlineEvaluation {
            return actionsForInlineEvaluation(eval, model: model)
        }

        if content != .empty {
            let rawActions = actionsForContent(content, model: model)
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !trimmed.isEmpty else { return rawActions }
            return rawActions.filter {
                $0.title.lowercased().contains(trimmed) || $0.subtitle.lowercased().contains(trimmed)
            }
        }

        // Content chip is empty: interpret manually typed query intelligently!
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return actionsForCommands(QuickFlashEngine.searchCommands(""), model: model)
        }

        let classifiedTyped = QuickFlashEngine.classifyText(trimmed)
        switch classifiedTyped {
        case .json, .url, .color, .timestamp, .base64:
            return actionsForContent(classifiedTyped, model: model)
        case .text(let value):
            let matchedCommands = QuickFlashEngine.searchCommands(trimmed)
            let textActions = actionsForText(value, model: model)
            if matchedCommands.isEmpty {
                return textActions
            }
            // Show matching built-in commands first, followed by smart text actions
            let cmdItems = actionsForCommands(matchedCommands, model: model)
            return reindexedShortcuts(cmdItems + textActions.prefix(2))
        default:
            return actionsForCommands(QuickFlashEngine.searchCommands(trimmed), model: model)
        }
    }

    private func reindexedShortcuts(_ items: [QuickFlashActionItem]) -> [QuickFlashActionItem] {
        items.enumerated().map { idx, item in
            QuickFlashActionItem(
                id: item.id,
                title: item.title,
                subtitle: item.subtitle,
                systemImage: item.systemImage,
                tint: item.tint,
                shortcutHint: idx == 0 ? "↵" : (idx < 5 ? "⌘\(idx + 1)" : ""),
                perform: item.perform
            )
        }
    }

    private func actionsForContent(
        _ targetContent: QuickFlashContent,
        model: AppModel
    ) -> [QuickFlashActionItem] {
        switch targetContent {
        case .empty:
            return actionsForCommands(QuickFlashEngine.searchCommands(query), model: model)
        case .image(_, _, _, _, let fileURL):
            return actionsForImage(fileURL: fileURL, model: model)
        case .files(let urls, _, let allImages):
            return actionsForFiles(urls: urls, allImages: allImages, model: model)
        case .json(let raw, let formatted, let compacted, _):
            return [
                QuickFlashActionItem(
                    id: "json-copy",
                    title: "复制格式化结果",
                    subtitle: "2 空格缩进",
                    systemImage: "doc.on.doc",
                    tint: OnePaneTheme.emerald,
                    shortcutHint: "↵"
                ) { [weak self] in
                    self?.copyStringAndDismiss(formatted, notice: "已复制格式化 JSON")
                },
                QuickFlashActionItem(
                    id: "json-compact",
                    title: "压缩为单行",
                    subtitle: "去除空白",
                    systemImage: "arrow.left.and.right.square",
                    tint: OnePaneTheme.amber,
                    shortcutHint: "⌘2"
                ) { [weak self] in
                    self?.copyStringAndDismiss(compacted, notice: "已复制单行 JSON")
                },
                QuickFlashActionItem(
                    id: "json-editor",
                    title: "在开发页展开",
                    subtitle: "双栏查看",
                    systemImage: "chevron.left.forwardslash.chevron.right",
                    tint: OnePaneTheme.bronze,
                    shortcutHint: "⌘3"
                ) { [weak self] in
                    model.developerTools.selectedTool = .jsonFormatter
                    model.developerTools.updateJSONInput(raw)
                    model.developerTools.formatJSON()
                    model.presentDeveloperTools()
                    self?.dismissPanel()
                },
                QuickFlashActionItem(
                    id: "json-share",
                    title: "局域网分享",
                    subtitle: ":\(String(model.port))",
                    systemImage: "dot.radiowaves.left.and.right",
                    tint: OnePaneTheme.cyan,
                    shortcutHint: "⌘4"
                ) { [weak self] in
                    _ = model.addText(formatted)
                    self?.dismissPanel()
                },
            ]
        case .url(let raw, _, let decoded):
            var items: [QuickFlashActionItem] = [
                QuickFlashActionItem(
                    id: "url-qr",
                    title: "生成二维码",
                    subtitle: "扫码访问",
                    systemImage: "qrcode",
                    tint: OnePaneTheme.gold,
                    shortcutHint: "↵"
                ) { [weak self] in
                    self?.inlineQRValue = raw
                },
                QuickFlashActionItem(
                    id: "url-share",
                    title: "局域网分享",
                    subtitle: ":\(String(model.port))",
                    systemImage: "dot.radiowaves.left.and.right",
                    tint: OnePaneTheme.cyan,
                    shortcutHint: "⌘2"
                ) { [weak self] in
                    _ = model.addText(raw)
                    self?.dismissPanel()
                },
                QuickFlashActionItem(
                    id: "url-copy",
                    title: "复制链接",
                    subtitle: "剪贴板",
                    systemImage: "doc.on.doc",
                    tint: OnePaneTheme.emerald,
                    shortcutHint: "⌘3"
                ) { [weak self] in
                    self?.copyStringAndDismiss(raw, notice: "链接已复制")
                },
            ]
            if let decoded {
                items.append(
                    QuickFlashActionItem(
                        id: "url-decode",
                        title: "复制解码链接",
                        subtitle: "还原中文参数",
                        systemImage: "text.magnifyingglass",
                        tint: OnePaneTheme.amber,
                        shortcutHint: "⌘4"
                    ) { [weak self] in
                        self?.copyStringAndDismiss(decoded, notice: "已复制解码链接")
                    }
                )
            }
            return items
        case .color(let hex, let rgb, let hsl, _, _, _):
            return [
                QuickFlashActionItem(
                    id: "color-hex",
                    title: "复制 HEX",
                    subtitle: hex,
                    systemImage: "doc.on.doc",
                    tint: OnePaneTheme.emerald,
                    shortcutHint: "↵"
                ) { [weak self] in
                    self?.copyStringAndDismiss(hex, notice: "已复制 \(hex)")
                },
                QuickFlashActionItem(
                    id: "color-rgb",
                    title: "复制 RGB",
                    subtitle: rgb,
                    systemImage: "eyedropper",
                    tint: OnePaneTheme.sky,
                    shortcutHint: "⌘2"
                ) { [weak self] in
                    self?.copyStringAndDismiss(rgb, notice: "已复制 \(rgb)")
                },
                QuickFlashActionItem(
                    id: "color-hsl",
                    title: "复制 HSL",
                    subtitle: hsl,
                    systemImage: "slider.horizontal.3",
                    tint: OnePaneTheme.amber,
                    shortcutHint: "⌘3"
                ) { [weak self] in
                    self?.copyStringAndDismiss(hsl, notice: "已复制 \(hsl)")
                },
            ]
        case .timestamp(_, let localDate, let iso8601, _):
            return [
                QuickFlashActionItem(
                    id: "ts-local",
                    title: "复制本地时间",
                    subtitle: localDate,
                    systemImage: "clock",
                    tint: OnePaneTheme.emerald,
                    shortcutHint: "↵"
                ) { [weak self] in
                    self?.copyStringAndDismiss(localDate, notice: "已复制 \(localDate)")
                },
                QuickFlashActionItem(
                    id: "ts-iso",
                    title: "复制 ISO-8601",
                    subtitle: iso8601,
                    systemImage: "calendar",
                    tint: OnePaneTheme.cyan,
                    shortcutHint: "⌘2"
                ) { [weak self] in
                    self?.copyStringAndDismiss(iso8601, notice: "已复制 \(iso8601)")
                },
            ]
        case .base64(let raw, let decodedText):
            return [
                QuickFlashActionItem(
                    id: "b64-copy",
                    title: "复制解码文本",
                    subtitle: "\(decodedText.count) 字符",
                    systemImage: "doc.on.doc",
                    tint: OnePaneTheme.emerald,
                    shortcutHint: "↵"
                ) { [weak self] in
                    self?.copyStringAndDismiss(decodedText, notice: "已复制解码文本")
                },
                QuickFlashActionItem(
                    id: "b64-share",
                    title: "局域网分享",
                    subtitle: ":\(String(model.port))",
                    systemImage: "dot.radiowaves.left.and.right",
                    tint: OnePaneTheme.cyan,
                    shortcutHint: "⌘2"
                ) { [weak self] in
                    _ = model.addText(decodedText)
                    self?.dismissPanel()
                },
                QuickFlashActionItem(
                    id: "b64-dev",
                    title: "在开发页展开",
                    subtitle: "Base64",
                    systemImage: "chevron.left.forwardslash.chevron.right",
                    tint: OnePaneTheme.bronze,
                    shortcutHint: "⌘3"
                ) { [weak self] in
                    model.developerTools.selectedTool = .base64Encoder
                    model.developerTools.updateBase64Input(raw)
                    model.presentDeveloperTools()
                    self?.dismissPanel()
                },
            ]
        case .text(let value):
            return actionsForText(value, model: model)
        }
    }

    private func actionsForText(_ value: String, model: AppModel) -> [QuickFlashActionItem] {
        let direction = QuickTranslationDirectionResolver.direction(for: value)
        let dirLabel: String
        switch direction {
        case .chineseToEnglish: dirLabel = "中 → 英"
        case .englishToChinese: dirLabel = "英 → 中"
        case nil: dirLabel = "中 ⇄ 英"
        }

        let hasReadyTranslation = inlineTranslationSourceText == value.trimmingCharacters(in: .whitespacesAndNewlines)
            && !(inlineTranslationResult ?? "").isEmpty

        let translateAction = QuickFlashActionItem(
            id: "text-translate",
            title: hasReadyTranslation ? "复制译文" : "即时翻译",
            subtitle: hasReadyTranslation ? (inlineTranslationResult ?? dirLabel) : dirLabel,
            systemImage: hasReadyTranslation ? "doc.on.doc" : "character.book.closed",
            tint: OnePaneTheme.cyan,
            shortcutHint: "↵"
        ) { [weak self] in
            guard let self else { return }
            if hasReadyTranslation {
                self.copyInlineTranslationAndDismiss()
            } else {
                self.triggerInlineTranslation(for: value)
            }
        }

        return [
            translateAction,
            QuickFlashActionItem(
                id: "text-share",
                title: "局域网分享",
                subtitle: ":\(String(model.port))",
                systemImage: "dot.radiowaves.left.and.right",
                tint: OnePaneTheme.emerald,
                shortcutHint: "⌘2"
            ) { [weak self] in
                _ = model.addText(value)
                self?.dismissPanel()
            },
            QuickFlashActionItem(
                id: "text-qr",
                title: "生成二维码",
                subtitle: "扫码查看",
                systemImage: "qrcode",
                tint: OnePaneTheme.gold,
                shortcutHint: "⌘3"
            ) { [weak self] in
                self?.inlineQRValue = value
            },
            QuickFlashActionItem(
                id: "text-b64",
                title: "Base64 编码并复制",
                subtitle: "UTF-8",
                systemImage: "chevron.left.forwardslash.chevron.right",
                tint: OnePaneTheme.bronze,
                shortcutHint: "⌘4"
            ) { [weak self] in
                let encoded = Base64TextEncoder.encode(value)
                self?.copyStringAndDismiss(encoded, notice: "已复制 Base64 编码")
            },
        ]
    }

    func moveSelection(delta: Int) {
        let count = matchedActions.count
        guard count > 0 else { return }
        selectedIndex = (selectedIndex + delta + count) % count
    }

    func executeSelected() {
        let actions = matchedActions
        guard !actions.isEmpty else { return }
        let index = min(max(0, selectedIndex), actions.count - 1)
        actions[index].perform()
    }

    func executeIndex(_ index: Int) {
        let actions = matchedActions
        guard index >= 0, index < actions.count else { return }
        selectedIndex = index
        actions[index].perform()
    }

    // MARK: - Action Builders

    private func actionsForInlineEvaluation(
        _ eval: QuickFlashInlineEvaluation,
        model: AppModel
    ) -> [QuickFlashActionItem] {
        switch eval {
        case .math(let expression, let result):
            return [
                QuickFlashActionItem(
                    id: "math-copy",
                    title: result,
                    subtitle: "= \(expression)",
                    systemImage: "equal.circle.fill",
                    tint: OnePaneTheme.gold,
                    shortcutHint: "↵"
                ) { [weak self] in
                    self?.copyStringAndDismiss(result, notice: "已复制 \(result)")
                },
            ]
        case .color(let hex, let rgb, let hsl, _, _, _):
            return [
                QuickFlashActionItem(
                    id: "eval-hex",
                    title: "复制 \(hex)",
                    subtitle: rgb,
                    systemImage: "eyedropper",
                    tint: OnePaneTheme.sky,
                    shortcutHint: "↵"
                ) { [weak self] in
                    self?.copyStringAndDismiss(hex, notice: "已复制 \(hex)")
                },
                QuickFlashActionItem(
                    id: "eval-hsl",
                    title: "复制 HSL",
                    subtitle: hsl,
                    systemImage: "slider.horizontal.3",
                    tint: OnePaneTheme.amber,
                    shortcutHint: "⌘2"
                ) { [weak self] in
                    self?.copyStringAndDismiss(hsl, notice: "已复制 \(hsl)")
                },
            ]
        case .timestamp(_, let localDate, let iso8601):
            return [
                QuickFlashActionItem(
                    id: "eval-ts-local",
                    title: localDate,
                    subtitle: "本地时间",
                    systemImage: "clock",
                    tint: OnePaneTheme.emerald,
                    shortcutHint: "↵"
                ) { [weak self] in
                    self?.copyStringAndDismiss(localDate, notice: "已复制 \(localDate)")
                },
                QuickFlashActionItem(
                    id: "eval-ts-iso",
                    title: iso8601,
                    subtitle: "ISO-8601",
                    systemImage: "calendar",
                    tint: OnePaneTheme.cyan,
                    shortcutHint: "⌘2"
                ) { [weak self] in
                    self?.copyStringAndDismiss(iso8601, notice: "已复制 \(iso8601)")
                },
            ]
        }
    }

    private func actionsForImage(fileURL: URL?, model: AppModel) -> [QuickFlashActionItem] {
        [
            QuickFlashActionItem(
                id: "img-compress",
                title: "压缩图片",
                subtitle: "批量减重",
                systemImage: "photo.badge.arrow.down",
                tint: OnePaneTheme.sandGold,
                shortcutHint: "↵"
            ) { [weak self] in
                guard let self else { return }
                if let url = self.materializeAttachedImageURL() {
                    model.presentImageCompression(importing: [url])
                    self.dismissPanel()
                }
            },
            QuickFlashActionItem(
                id: "img-ocr",
                title: "提取文字",
                subtitle: "识别图中文本",
                systemImage: "text.viewfinder",
                tint: OnePaneTheme.emerald,
                shortcutHint: "⌘2"
            ) { [weak self] in
                self?.runInlineOCR()
            },
            QuickFlashActionItem(
                id: "img-pin",
                title: "置顶贴图",
                subtitle: "悬浮桌面",
                systemImage: "pin",
                tint: OnePaneTheme.amber,
                shortcutHint: "⌘3"
            ) { [weak self] in
                guard let self, let nsImage = self.loadFullAttachedNSImage() else { return }
                model.pinImageFromQuickFlash(nsImage)
                self.dismissPanel()
            },
            QuickFlashActionItem(
                id: "img-edit",
                title: "标注编辑",
                subtitle: "画笔 · 马赛克",
                systemImage: "pencil.tip.crop.circle",
                tint: OnePaneTheme.sky,
                shortcutHint: "⌘4"
            ) { [weak self] in
                guard let self, let url = self.materializeAttachedImageURL(copyToDraft: true) else { return }
                self.dismissPanel()
                model.openExternalImageInEditor(draftURL: url)
            },
            QuickFlashActionItem(
                id: "img-share",
                title: "局域网分享",
                subtitle: ":\(String(model.port))",
                systemImage: "dot.radiowaves.left.and.right",
                tint: OnePaneTheme.cyan,
                shortcutHint: "⌘5"
            ) { [weak self] in
                guard let self, let url = self.materializeAttachedImageURL() else { return }
                model.addFiles([url])
                model.copyShareLink()
                self.dismissPanel()
            },
        ]
    }

    private func actionsForFiles(urls: [URL], allImages: Bool, model: AppModel) -> [QuickFlashActionItem] {
        var items: [QuickFlashActionItem] = [
            QuickFlashActionItem(
                id: "files-share",
                title: "局域网分享",
                subtitle: "\(urls.count) 个文件",
                systemImage: "dot.radiowaves.left.and.right",
                tint: OnePaneTheme.cyan,
                shortcutHint: "↵"
            ) { [weak self] in
                model.addFiles(urls)
                model.copyShareLink()
                self?.dismissPanel()
            },
        ]

        if allImages {
            items.append(
                QuickFlashActionItem(
                    id: "files-compress",
                    title: "批量压缩图片",
                    subtitle: "\(urls.count) 张图片",
                    systemImage: "photo.badge.arrow.down",
                    tint: OnePaneTheme.sandGold,
                    shortcutHint: "⌘\(items.count + 1)"
                ) { [weak self] in
                    model.presentImageCompression(importing: urls)
                    self?.dismissPanel()
                }
            )
        }

        items.append(
            QuickFlashActionItem(
                id: "files-path",
                title: "复制文件路径",
                subtitle: urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) 行路径",
                systemImage: "doc.on.doc",
                tint: OnePaneTheme.emerald,
                shortcutHint: "⌘\(items.count + 1)"
            ) { [weak self] in
                let joined = urls.map(\.path).joined(separator: "\n")
                self?.copyStringAndDismiss(joined, notice: "已复制路径")
            }
        )

        if urls.count == 1, let single = urls.first {
            items.append(
                QuickFlashActionItem(
                    id: "files-sha256",
                    title: "计算 SHA-256",
                    subtitle: single.lastPathComponent,
                    systemImage: "number",
                    tint: OnePaneTheme.amber,
                    shortcutHint: "⌘\(items.count + 1)"
                ) { [weak self] in
                    self?.computeInlineSHA256(for: single)
                }
            )
        }
        return items
    }

    private func actionsForCommands(
        _ commands: [QuickFlashToolAction],
        model: AppModel
    ) -> [QuickFlashActionItem] {
        commands.enumerated().map { idx, cmd in
            QuickFlashActionItem(
                id: "cmd-\(cmd.rawValue)",
                title: cmd.title,
                subtitle: subtitleForCommand(cmd, model: model),
                systemImage: cmd.systemImage,
                tint: tintForCommand(cmd),
                shortcutHint: idx == 0 ? "↵" : (idx < 5 ? "⌘\(idx + 1)" : "")
            ) { [weak self] in
                self?.runToolCommand(cmd, model: model)
            }
        }
    }

    func runToolCommand(_ cmd: QuickFlashToolAction, model: AppModel) {
        dismissPanel()
        switch cmd {
        case .screenshotRegion:
            model.capture(.region)
        case .screenshotScrolling:
            model.capture(.scrolling)
        case .screenshotWindow:
            model.capture(.window)
        case .screenRecord:
            model.startRecording(.currentDisplay)
        case .colorPicker:
            model.sampleAndCopyColor()
        case .imageCompress:
            model.presentImageCompression()
        case .translateText:
            model.presentTextTranslation()
        case .lanShare:
            model.selectedDestination = .sharing
            model.presentMainWindow()
        case .formatJSON:
            model.presentClipboardJSONFormatter()
        case .clipboardHistory:
            model.selectedDestination = .history
            model.presentMainWindow()
        case .toggleScrollDirection:
            model.macScrollSettings.setEnabled(!model.macScrollSettings.isEnabled)
            model.notice = model.macScrollSettings.isEnabled ? "已开启滚动方向分离" : "已关闭滚动方向分离"
        case .openMainWindow:
            model.selectedDestination = .home
            model.presentMainWindow()
        case .openSettings:
            model.selectedDestination = .settings
            model.presentMainWindow()
        }
    }

    private func subtitleForCommand(_ cmd: QuickFlashToolAction, model: AppModel) -> String {
        switch cmd {
        case .screenshotRegion:
            return model.compactShortcutLabel(for: .screenshotRegion) ?? ""
        case .screenRecord:
            return model.screenRecording.isRecording ? model.screenRecording.elapsedText : "MP4"
        case .colorPicker:
            return model.colorSampler.selectedColor?.hexText ?? "sRGB"
        case .lanShare:
            return model.isServerRunning ? ":\(String(model.port))" : "已停止"
        case .clipboardHistory:
            return "\(model.clipboardHistory.items.count) 条"
        case .toggleScrollDirection:
            return model.macScrollSettings.isEnabled ? "已开启" : "已关闭"
        default:
            return ""
        }
    }

    private func tintForCommand(_ cmd: QuickFlashToolAction) -> Color {
        switch cmd {
        case .screenshotRegion, .screenshotScrolling, .screenshotWindow:
            return OnePaneTheme.emerald
        case .screenRecord:
            return OnePaneTheme.amber
        case .colorPicker:
            return OnePaneTheme.sky
        case .imageCompress:
            return OnePaneTheme.sandGold
        case .translateText, .lanShare:
            return OnePaneTheme.cyan
        case .formatJSON, .toggleScrollDirection:
            return OnePaneTheme.bronze
        case .clipboardHistory, .openMainWindow, .openSettings:
            return OnePaneTheme.gold
        }
    }

    // MARK: - Inline Async Tasks (OCR / SHA-256)

    private func runInlineOCR() {
        guard !isBusy else { return }
        guard let cgImage = loadFullAttachedCGImage() else {
            inlineOutputTitle = "无法读取图片"
            inlineOutputText = ""
            return
        }
        isBusy = true
        inlineOutputTitle = "识别中…"
        inlineOutputText = nil
        backgroundTask?.cancel()
        backgroundTask = Task { [weak self] in
            do {
                let text = try await VisionScreenshotTextRecognizer.shared.recognizeText(in: cgImage)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self else { return }
                    self.isBusy = false
                    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.inlineOutputTitle = "未识别到文字"
                        self.inlineOutputText = nil
                    } else {
                        self.inlineOutputTitle = "识别结果（\(text.count) 字）"
                        self.inlineOutputText = text
                        self.copyString(text)
                        self.appModel?.notice = "已提取并复制文字"
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self else { return }
                    self.isBusy = false
                    self.inlineOutputTitle = "识别失败"
                    self.inlineOutputText = error.localizedDescription
                }
            }
        }
    }

    private func computeInlineSHA256(for url: URL) {
        isBusy = true
        inlineOutputTitle = "SHA-256 计算中…"
        inlineOutputText = nil
        backgroundTask?.cancel()
        backgroundTask = Task.detached(priority: .userInitiated) {
            do {
                let hex = try QuickFlashEngine.sha256Hex(forFileAt: url)
                await MainActor.run { [weak self] in
                    guard let self, !Task.isCancelled else { return }
                    self.isBusy = false
                    self.inlineOutputTitle = "SHA-256"
                    self.inlineOutputText = hex
                    self.copyString(hex)
                    self.appModel?.notice = "已复制 SHA-256"
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isBusy = false
                    self.inlineOutputTitle = "计算失败"
                    self.inlineOutputText = error.localizedDescription
                }
            }
        }
    }

    // MARK: - Helpers

    func copyString(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func copyStringAndDismiss(_ text: String, notice: String) {
        copyString(text)
        appModel?.notice = notice
        dismissPanel()
    }

    private func loadFullAttachedNSImage() -> NSImage? {
        if let url = attachedImageURL {
            return NSImage(contentsOf: url)
        }
        if let data = attachedImageData {
            return NSImage(data: data)
        }
        return nil
    }

    private func loadFullAttachedCGImage() -> CGImage? {
        if let url = attachedImageURL,
           let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        if let data = attachedImageData,
           let source = CGImageSourceCreateWithData(data as CFData, nil) {
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        return nil
    }

    private func materializeAttachedImageURL(copyToDraft: Bool = false) -> URL? {
        if let existing = attachedImageURL, !copyToDraft {
            return existing
        }
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("onepane-flash", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let target = tempDir.appendingPathComponent("clip-\(UUID().uuidString.prefix(8)).png")

        if let existing = attachedImageURL {
            do {
                try FileManager.default.copyItem(at: existing, to: target)
                return target
            } catch {
                return existing
            }
        }
        guard let data = attachedImageData else { return nil }
        if let image = NSImage(data: data),
           let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: target, options: .atomic)
            return target
        }
        try? data.write(to: target, options: .atomic)
        return target
    }

    private static func probeImageDimensions(url: URL) -> (width: Int, height: Int) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else {
            return (0, 0)
        }
        return (w, h)
    }

    private static func probeImageDimensions(data: Data) -> (width: Int, height: Int) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else {
            return (0, 0)
        }
        return (w, h)
    }
}

// MARK: - Flash Bar SwiftUI View

struct QuickFlashBarView: View {
    @EnvironmentObject private var appModel: AppModel
    @ObservedObject var viewModel: QuickFlashViewModel
    let onRegisterInputField: (NSTextField) -> Void
    let onDismiss: () -> Void

    var body: some View {
        WarmGlassSurface(cornerRadius: 20) {
            VStack(spacing: 0) {
                inputRow
                Rectangle()
                    .fill(OnePaneTheme.hairline)
                    .frame(height: 1)
                contentBody
                footerBar
            }
        }
        .frame(width: 660)
        .modifier(QuickFlashInlineTranslationModifier(viewModel: viewModel))
        .dropDestination(for: URL.self) { urls, _ in
            viewModel.attachDroppedURLs(urls)
            return !urls.isEmpty
        }
    }

    private var inputRow: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(OnePaneTheme.goldSoft)
                    .overlay {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(OnePaneTheme.goldBorder, lineWidth: 1)
                    }
                WarmSunMark(size: 18)
            }
            .frame(width: 30, height: 30)

            if let chipTitle = viewModel.chipTitle {
                HStack(spacing: 7) {
                    if let preview = viewModel.previewImage {
                        Image(nsImage: preview)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 24, height: 20)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                    Text(chipTitle)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                    Button {
                        viewModel.clearAttachment()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(OnePaneTheme.ink2)
                            .frame(width: 17, height: 17)
                            .background(Circle().fill(Color.white.opacity(0.12)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.leading, 7)
                .padding(.trailing, 6)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color(red: 1.0, green: 0.97, blue: 0.91).opacity(0.10))
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(OnePaneTheme.goldBorder, lineWidth: 1)
                }
                .frame(maxWidth: 260, alignment: .leading)
            }

            QuickFlashNativeTextField(
                text: $viewModel.query,
                placeholder: viewModel.content == .empty ? "输入文字翻译、算式、搜工具，或粘贴内容…" : "筛选动作…",
                hasAttachment: viewModel.content != .empty,
                onMoveUp: { viewModel.moveSelection(delta: -1) },
                onMoveDown: { viewModel.moveSelection(delta: 1) },
                onSubmit: { viewModel.executeSelected() },
                onEscape: onDismiss,
                onDeleteEmptyAttachment: { viewModel.clearAttachment() },
                onRegisterField: onRegisterInputField
            )
            .frame(height: 24)

            if let shortcut = appModel.compactShortcutLabel(for: .toggleFlashBar) {
                WarmKeycap(text: shortcut)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private var contentBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            if viewModel.isTranslatingInline || viewModel.inlineTranslationResult != nil || viewModel.inlineTranslationError != nil {
                inlineTranslationCard
            } else if let inlineTitle = viewModel.inlineOutputTitle {
                inlineOutputCard(title: inlineTitle, text: viewModel.inlineOutputText)
            } else if let qr = viewModel.inlineQRValue {
                inlineQRCard(value: qr)
            } else if let eval = viewModel.inlineEvaluation {
                inlineEvaluationCard(eval)
            } else {
                contentPreviewCard
            }

            if viewModel.content == .empty && viewModel.query.trimmingCharacters(in: .whitespaces).isEmpty {
                recentDock
            }

            let actions = viewModel.matchedActions
            if !actions.isEmpty {
                VStack(spacing: 4) {
                    ForEach(Array(actions.enumerated()), id: \.element.id) { idx, action in
                        flashActionRow(action, isSelected: idx == viewModel.selectedIndex) {
                            viewModel.executeIndex(idx)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var inlineTranslationCard: some View {
        let dirLabel: String
        switch viewModel.inlineTranslationDirection {
        case .chineseToEnglish: dirLabel = "中 → 英"
        case .englishToChinese: dirLabel = "英 → 中"
        case nil: dirLabel = "翻译"
        }

        return WarmBentoTile(padding: EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14), cornerRadius: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    WarmPillBadge(
                        text: dirLabel,
                        foreground: OnePaneTheme.cyan,
                        background: OnePaneTheme.cyan.opacity(0.16)
                    )
                    if viewModel.isTranslatingInline {
                        ProgressView()
                            .controlSize(.small)
                        Text("翻译中…")
                            .font(.system(size: 12))
                            .foregroundStyle(OnePaneTheme.ink3)
                    }
                    Spacer()
                    if viewModel.inlineTranslationResult != nil {
                        WarmActionButton(title: "复制译文", systemImage: "doc.on.doc", role: .primary, compact: true) {
                            viewModel.copyInlineTranslationAndDismiss()
                        }
                    }
                    WarmActionButton(title: "翻译页", systemImage: "arrow.up.right.square", role: .ghost, compact: true) {
                        viewModel.openInlineTranslationInMainWindow()
                    }
                }

                if let translated = viewModel.inlineTranslationResult {
                    Text(translated)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(OnePaneTheme.ink1)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let error = viewModel.inlineTranslationError {
                    Text(error)
                        .font(.system(size: 12.5))
                        .foregroundStyle(OnePaneTheme.amber)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    @ViewBuilder
    private var contentPreviewCard: some View {
        switch viewModel.displayedContent {
        case .image(let w, let h, let bytes, let fmt, _):
            WarmBentoTile(padding: EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12), cornerRadius: 12) {
                HStack(spacing: 12) {
                    Group {
                        if let preview = viewModel.previewImage {
                            Image(nsImage: preview)
                                .resizable()
                                .scaledToFill()
                        } else {
                            Image(systemName: "photo")
                                .foregroundStyle(OnePaneTheme.ink3)
                        }
                    }
                    .frame(width: 72, height: 48)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                            .font(.system(size: 14, weight: .semibold, design: .monospaced))
                            .foregroundStyle(OnePaneTheme.ink1)
                        Text(w > 0 ? "\(w) × \(h) · \(fmt)" : fmt)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(OnePaneTheme.ink3)
                    }
                    Spacer()
                }
            }
        case .json(_, let formatted, _, _):
            WarmBentoTile(padding: EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12), cornerRadius: 12) {
                Text(String(formatted.prefix(240)))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Color(red: 0.96, green: 0.91, blue: 0.78))
                    .lineLimit(5)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .color(let hex, let rgb, let hsl, let r, let g, let b):
            WarmBentoTile(padding: EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12), cornerRadius: 12) {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(red: r, green: g, blue: b))
                        .frame(width: 44, height: 44)
                        .overlay {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
                        }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(hex)
                            .font(.system(size: 15, weight: .semibold, design: .monospaced))
                            .foregroundStyle(OnePaneTheme.ink1)
                        Text("\(rgb)  ·  \(hsl)")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(OnePaneTheme.ink3)
                            .lineLimit(1)
                    }
                    Spacer()
                }
            }
        case .timestamp(_, let localDate, let iso8601, _):
            WarmBentoTile(padding: EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12), cornerRadius: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(localDate)
                            .font(.system(size: 17, weight: .semibold, design: .monospaced))
                            .foregroundStyle(OnePaneTheme.ink1)
                        Text(iso8601)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(OnePaneTheme.ink3)
                    }
                    Spacer()
                }
            }
        case .base64(_, let decodedText):
            WarmBentoTile(padding: EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12), cornerRadius: 12) {
                Text(String(decodedText.prefix(200)))
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(OnePaneTheme.ink1)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .files(let urls, let totalBytes, _):
            WarmBentoTile(padding: EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12), cornerRadius: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(urls.count) 个文件 · \(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(OnePaneTheme.ink1)
                        Text(urls.prefix(3).map(\.lastPathComponent).joined(separator: "、"))
                            .font(.system(size: 12))
                            .foregroundStyle(OnePaneTheme.ink3)
                            .lineLimit(1)
                    }
                    Spacer()
                }
            }
        case .empty, .url, .text:
            EmptyView()
        }
    }

    @ViewBuilder
    private func inlineEvaluationCard(_ eval: QuickFlashInlineEvaluation) -> some View {
        switch eval {
        case .math(let expression, let result):
            WarmBentoTile(padding: EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14), cornerRadius: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(result)
                            .font(.system(size: 24, weight: .bold, design: .monospaced))
                            .foregroundStyle(OnePaneTheme.ink1)
                        Text("= \(expression)")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(OnePaneTheme.ink3)
                    }
                    Spacer()
                    WarmKeycap(text: "↵ 复制")
                }
            }
        case .color(let hex, let rgb, _, let r, let g, let b):
            WarmBentoTile(padding: EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12), cornerRadius: 12) {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(red: r, green: g, blue: b))
                        .frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(hex)
                            .font(.system(size: 16, weight: .semibold, design: .monospaced))
                            .foregroundStyle(OnePaneTheme.ink1)
                        Text(rgb)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(OnePaneTheme.ink3)
                    }
                    Spacer()
                }
            }
        case .timestamp(_, let localDate, let iso8601):
            WarmBentoTile(padding: EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12), cornerRadius: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(localDate)
                            .font(.system(size: 18, weight: .semibold, design: .monospaced))
                            .foregroundStyle(OnePaneTheme.ink1)
                        Text(iso8601)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(OnePaneTheme.ink3)
                    }
                    Spacer()
                }
            }
        }
    }

    private func inlineQRCard(value: String) -> some View {
        WarmBentoTile(padding: EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12), cornerRadius: 12) {
            HStack(spacing: 14) {
                if let qr = makeQRCodeImage(for: value) {
                    Image(nsImage: qr)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 68, height: 68)
                        .padding(6)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(value)
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(OnePaneTheme.ink1)
                        .lineLimit(2)
                        .textSelection(.enabled)
                    Text("手机扫码打开")
                        .font(.system(size: 11.5))
                        .foregroundStyle(OnePaneTheme.ink3)
                }
                Spacer()
            }
        }
    }

    private func inlineOutputCard(title: String, text: String?) -> some View {
        WarmBentoTile(padding: EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12), cornerRadius: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    if viewModel.isBusy {
                        ProgressView().controlSize(.small)
                    }
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(OnePaneTheme.gold)
                    Spacer()
                    if let text, !text.isEmpty {
                        Button("复制") {
                            viewModel.copyStringAndDismiss(text, notice: "已复制")
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(OnePaneTheme.ink1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 6).fill(OnePaneTheme.goldSoft))
                    }
                }
                if let text, !text.isEmpty {
                    ScrollView {
                        Text(text)
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundStyle(OnePaneTheme.ink1)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 110)
                }
            }
        }
    }

    private var recentDock: some View {
        let quickTools: [QuickFlashToolAction] = [
            .screenshotRegion,
            .screenRecord,
            .colorPicker,
            .imageCompress,
            .translateText,
            .lanShare,
        ]
        return HStack(spacing: 8) {
            ForEach(quickTools) { tool in
                Button {
                    viewModel.runToolCommand(tool, model: appModel)
                } label: {
                    WarmBentoTile(
                        padding: EdgeInsets(top: 10, leading: 6, bottom: 9, trailing: 6),
                        cornerRadius: 12,
                        interactive: true
                    ) {
                        VStack(spacing: 6) {
                            Image(systemName: tool.systemImage)
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(OnePaneTheme.gold)
                                .frame(width: 28, height: 28)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Color.white.opacity(0.06))
                                )
                            Text(shortDockLabel(for: tool))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(OnePaneTheme.ink1)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func shortDockLabel(for tool: QuickFlashToolAction) -> String {
        switch tool {
        case .screenshotRegion: return "截图"
        case .screenRecord: return "录屏"
        case .colorPicker: return "取色"
        case .imageCompress: return "压缩"
        case .translateText: return "翻译"
        case .lanShare: return "快传"
        default: return tool.title
        }
    }

    private func flashActionRow(
        _ item: QuickFlashActionItem,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: item.systemImage)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(item.tint)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isSelected ? OnePaneTheme.goldSoft : Color.white.opacity(0.06))
                    )

                Text(item.title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(isSelected ? Color.white : OnePaneTheme.ink1)
                    .lineLimit(1)

                Spacer(minLength: 8)

                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(isSelected ? Color(red: 0.98, green: 0.93, blue: 0.80) : OnePaneTheme.ink3)
                        .lineLimit(1)
                }

                if !item.shortcutHint.isEmpty {
                    WarmKeycap(text: item.shortcutHint)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isSelected ? OnePaneTheme.goldSoft : Color.clear)
            )
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(OnePaneTheme.goldBorder, lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var footerBar: some View {
        HStack {
            HStack(spacing: 12) {
                HStack(spacing: 4) { WarmKeycap(text: "↵"); Text("执行") }
                HStack(spacing: 4) { WarmKeycap(text: "⌘V"); Text("粘贴") }
                HStack(spacing: 4) { WarmKeycap(text: "Esc"); Text("关闭") }
            }
            .font(.system(size: 11))
            .foregroundStyle(OnePaneTheme.ink3)
            Spacer()
            Text("\(OnePaneProcessMetrics.physicalMemoryMB()) MB")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(OnePaneTheme.ink3)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.22))
        .overlay(alignment: .top) {
            Rectangle().fill(OnePaneTheme.hairline).frame(height: 1)
        }
    }

    private func makeQRCodeImage(for text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let rep = NSCIImageRep(ciImage: scaled)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}

// MARK: - Inline macOS Translation Bridge & Guaranteed-Focus Native Input Field

private struct QuickFlashInlineTranslationModifier: ViewModifier {
    @ObservedObject var viewModel: QuickFlashViewModel

    func body(content: Content) -> some View {
        #if canImport(Translation)
        if #available(macOS 15.0, *) {
            content.modifier(QuickFlashInlineTranslationAvailableModifier(viewModel: viewModel))
        } else {
            content
        }
        #else
        content
        #endif
    }
}

#if canImport(Translation)
@available(macOS 15.0, *)
private struct QuickFlashInlineTranslationAvailableModifier: ViewModifier {
    @ObservedObject var viewModel: QuickFlashViewModel
    @State private var configuration: TranslationSession.Configuration?

    func body(content: Content) -> some View {
        content
            .onChange(of: viewModel.inlineTranslationTriggerID, initial: true) { _, triggerID in
                guard triggerID != nil,
                      let direction = viewModel.inlineTranslationDirection else {
                    return
                }
                let src = Locale.Language(identifier: direction.sourceLanguageIdentifier)
                let dst = Locale.Language(identifier: direction.targetLanguageIdentifier)
                if configuration?.source == src, configuration?.target == dst {
                    configuration?.invalidate()
                } else {
                    configuration = TranslationSession.Configuration(source: src, target: dst)
                }
            }
            .translationTask(configuration) { session in
                guard let requestID = viewModel.inlineTranslationTriggerID,
                      let sourceText = viewModel.inlineTranslationSourceText,
                      !sourceText.isEmpty else {
                    return
                }
                do {
                    let response = try await session.translate(sourceText)
                    await MainActor.run {
                        viewModel.completeInlineTranslation(
                            requestID: requestID,
                            translatedText: response.targetText
                        )
                    }
                } catch is CancellationError {
                    return
                } catch {
                    await MainActor.run {
                        viewModel.failInlineTranslation(
                            requestID: requestID,
                            message: "未能直接翻译，可点击右上角「翻译页」查看或下载语言包"
                        )
                    }
                }
            }
    }
}
#endif

private final class WarmFocusTextField: NSTextField {
    var onDidMoveToWindow: ((NSTextField) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            onDidMoveToWindow?(self)
        }
    }
}

private struct QuickFlashNativeTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let hasAttachment: Bool
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onSubmit: () -> Void
    let onEscape: () -> Void
    let onDeleteEmptyAttachment: () -> Void
    let onRegisterField: (NSTextField) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> WarmFocusTextField {
        let field = WarmFocusTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: 16, weight: .regular)
        field.textColor = NSColor(red: 0.988, green: 0.976, blue: 0.949, alpha: 0.96)
        field.maximumNumberOfLines = 1
        field.lineBreakMode = .byTruncatingHead
        field.usesSingleLineMode = true
        field.delegate = context.coordinator
        field.stringValue = text
        applyPlaceholder(to: field, text: placeholder)
        field.onDidMoveToWindow = { [weak field] _ in
            guard let field else { return }
            onRegisterField(field)
            DispatchQueue.main.async { [weak field] in
                guard let field, let window = field.window else { return }
                window.makeFirstResponder(field)
                if let editor = field.currentEditor() as? NSTextView {
                    editor.insertionPointColor = NSColor(red: 0.941, green: 0.722, blue: 0.341, alpha: 1.0)
                }
            }
        }
        onRegisterField(field)
        return field
    }

    func updateNSView(_ nsView: WarmFocusTextField, context: Context) {
        context.coordinator.parent = self
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
        if nsView.placeholderAttributedString?.string != placeholder {
            applyPlaceholder(to: nsView, text: placeholder)
        }
    }

    private func applyPlaceholder(to field: NSTextField, text: String) {
        field.placeholderAttributedString = NSAttributedString(
            string: text,
            attributes: [
                .font: NSFont.systemFont(ofSize: 15.5, weight: .regular),
                .foregroundColor: NSColor(red: 0.863, green: 0.824, blue: 0.753, alpha: 0.45),
            ]
        )
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: QuickFlashNativeTextField

        init(parent: QuickFlashNativeTextField) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            if parent.text != field.stringValue {
                parent.text = field.stringValue
            }
        }

        func control(
            _ control: NSControl,
            textView: NSTextView,
            doCommandBy commandSelector: Selector
        ) -> Bool {
            // Never hijack IME candidate navigation/confirmation while composing Chinese/Japanese text.
            if textView.hasMarkedText() {
                return false
            }
            switch commandSelector {
            case #selector(NSResponder.moveDown(_:)):
                parent.onMoveDown()
                return true
            case #selector(NSResponder.moveUp(_:)):
                parent.onMoveUp()
                return true
            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onEscape()
                return true
            case #selector(NSResponder.deleteBackward(_:)):
                if parent.text.isEmpty, parent.hasAttachment {
                    parent.onDeleteEmptyAttachment()
                    return true
                }
                return false
            default:
                return false
            }
        }
    }
}

// MARK: - Floating Borderless Panel Controller

final class QuickFlashPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class QuickFlashPanelController: NSObject, NSWindowDelegate {
    private(set) var panel: QuickFlashPanel?
    private var viewModel: QuickFlashViewModel?
    private weak var inputField: NSTextField?
    private var localKeyMonitor: Any?
    private var globalClickMonitor: Any?
    private var previousFrontmostApplication: NSRunningApplication?
    private var suppressedBackgroundMainWindows: [NSWindow] = []
    private var lastObservedPasteboardChangeCount: Int = NSPasteboard.general.changeCount
    private var lastClipboardChangeDate: Date = .distantPast
    private var pasteboardPollTimer: Timer?

    private weak var appModel: AppModel?

    init(appModel: AppModel) {
        self.appModel = appModel
        super.init()
        startTrackingPasteboardRecency()
    }

    deinit {
        pasteboardPollTimer?.invalidate()
    }

    var isVisible: Bool {
        panel?.isVisible == true
    }

    func toggle() {
        if isVisible {
            dismiss(restorePreviousApp: true)
        } else {
            present()
        }
    }

    func present() {
        guard let appModel else { return }
        refreshPasteboardRecency()
        let copiedRecently = Date().timeIntervalSince(lastClipboardChangeDate) <= 8.0

        let currentPID = ProcessInfo.processInfo.processIdentifier
        let wasAppActive = NSApp.isActive
        if !wasAppActive,
           let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.processIdentifier != currentPID {
            previousFrontmostApplication = frontmost
        } else {
            previousFrontmostApplication = nil
        }

        // If OnePane is currently in the background while the main window is
        // still open, activating the app to receive keyboard input would make
        // macOS raise that `.regular` main window above the user's active app.
        // Order background main windows out temporarily (without closing them)
        // and silently order them back behind the user's app when the flash
        // panel closes.
        suppressedBackgroundMainWindows = Self.backgroundMainWindowsToSuppress(
            isAppActive: wasAppActive,
            windows: NSApp.windows
        )
        for window in suppressedBackgroundMainWindows {
            window.orderOut(nil)
        }

        let vm = QuickFlashViewModel(appModel: appModel) { [weak self] in
            self?.dismiss(restorePreviousApp: false)
        }
        vm.prepareOnOpen(shouldAutoAttachClipboard: copiedRecently)
        viewModel = vm

        let rootView = QuickFlashBarView(
            viewModel: vm,
            onRegisterInputField: { [weak self] field in
                self?.inputField = field
            },
            onDismiss: { [weak self] in
                self?.dismiss(restorePreviousApp: true)
            }
        )
        .environmentObject(appModel)

        let hosting = NSHostingController(rootView: rootView)
        hosting.sizingOptions = [.preferredContentSize]
        let fitting = hosting.sizeThatFits(in: CGSize(width: 660, height: 640))

        let flashPanel = Self.makePanel(
            size: NSSize(width: 660, height: max(180, fitting.height))
        )
        flashPanel.contentViewController = hosting
        flashPanel.delegate = self

        positionPanelOnActiveScreen(flashPanel)
        panel = flashPanel

        flashPanel.orderFrontRegardless()
        if !wasAppActive {
            _ = NSRunningApplication.current.activate()
        }
        flashPanel.makeKey()
        focusInputField()
        DispatchQueue.main.async { [weak self] in
            self?.focusInputField()
        }
        installEventMonitors()
    }

    static func backgroundMainWindowsToSuppress(
        isAppActive: Bool,
        windows: [NSWindow]
    ) -> [NSWindow] {
        guard !isAppActive else { return [] }
        return windows.filter { window in
            window is OnePawMainWindow && window.isVisible && !window.isMiniaturized
        }
    }

    static func makePanel(size: NSSize) -> QuickFlashPanel {
        let flashPanel = QuickFlashPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        flashPanel.isFloatingPanel = true
        flashPanel.becomesKeyOnlyIfNeeded = false
        flashPanel.isOpaque = false
        flashPanel.backgroundColor = .clear
        flashPanel.hasShadow = true
        flashPanel.level = .floating
        flashPanel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .transient,
            .ignoresCycle,
        ]
        flashPanel.isMovableByWindowBackground = true
        flashPanel.hidesOnDeactivate = false
        return flashPanel
    }

    private func focusInputField() {
        guard let panel, let inputField else { return }
        panel.makeFirstResponder(inputField)
        if let editor = inputField.currentEditor() as? NSTextView {
            editor.insertionPointColor = NSColor(red: 0.941, green: 0.722, blue: 0.341, alpha: 1.0)
        }
    }

    func dismiss(restorePreviousApp: Bool = false) {
        let appToRestore = restorePreviousApp ? previousFrontmostApplication : nil
        let windowsToRestoreBehind = suppressedBackgroundMainWindows
        previousFrontmostApplication = nil
        suppressedBackgroundMainWindows = []
        removeEventMonitors()
        inputField = nil
        panel?.orderOut(nil)
        panel?.contentViewController = nil
        panel = nil
        viewModel = nil
        if let appToRestore, !appToRestore.isTerminated {
            _ = appToRestore.activate()
        }
        if !windowsToRestoreBehind.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                for window in windowsToRestoreBehind where !window.isVisible && !NSApp.isActive {
                    window.orderBack(nil)
                }
            }
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        dismiss(restorePreviousApp: false)
    }

    private func positionPanelOnActiveScreen(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else {
            panel.center()
            return
        }
        let x = visible.midX - panel.frame.width / 2
        let y = visible.maxY - panel.frame.height - visible.height * 0.16
        panel.setFrameOrigin(NSPoint(x: round(x), y: round(max(visible.minY + 40, y))))
    }

    private func installEventMonitors() {
        removeEventMonitors()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible, let vm = self.viewModel else { return event }
            let isComposing = (self.inputField?.currentEditor() as? NSTextView)?.hasMarkedText() == true
            if isComposing {
                return event
            }
            switch event.keyCode {
            case 53: // Escape
                self.dismiss(restorePreviousApp: true)
                return nil
            case 9 where event.modifierFlags.contains(.command):
                // Cmd+V attaches images/files immediately, or classifies clipboard text when query is empty
                let pb = NSPasteboard.general
                let hasFilesOrImage = pb.data(forType: .png) != nil
                    || pb.data(forType: .tiff) != nil
                    || ((pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.isEmpty == false)
                if hasFilesOrImage || vm.query.isEmpty {
                    vm.pasteFromClipboard()
                    return nil
                }
                return event
            default:
                if event.modifierFlags.contains(.command),
                   let chars = event.charactersIgnoringModifiers,
                   let digit = Int(chars),
                   (1...5).contains(digit) {
                    vm.executeIndex(digit - 1)
                    return nil
                }
                return event
            }
        }

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.dismiss()
            }
        }
    }

    private func removeEventMonitors() {
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
    }

    private func startTrackingPasteboardRecency() {
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshPasteboardRecency()
            }
        }
        timer.tolerance = 0.35
        pasteboardPollTimer = timer
    }

    private func refreshPasteboardRecency() {
        let current = NSPasteboard.general.changeCount
        if current != lastObservedPasteboardChangeCount {
            lastObservedPasteboardChangeCount = current
            lastClipboardChangeDate = Date()
        }
    }
}
