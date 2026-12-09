import AppKit
import Carbon.HIToolbox
import CrossToolCore
import Foundation
import ImageIO
import SwiftUI

enum ClipboardHistoryPasteboardAccessState: Equatable, Sendable {
    case legacyAllowed
    case notRequested
    case askEveryTime
    case alwaysAllowed
    case denied

    var allowsAutomaticReadAttempt: Bool {
        switch self {
        case .legacyAllowed, .notRequested, .alwaysAllowed:
            return true
        case .askEveryTime, .denied:
            return false
        }
    }

    /// A successful candidate read has already been authorized for its current
    /// pasteboard generation. macOS changes `.default` to `.ask` after the
    /// first one-time approval, so that transition must not discard content
    /// the user just explicitly allowed.
    var allowsAuthorizedGenerationCommit: Bool {
        self != .denied
    }

    var guidance: String? {
        switch self {
        case .legacyAllowed, .alwaysAllowed:
            return nil
        case .notRequested:
            return "首次记录复制内容时，macOS 会询问是否允许一镜读取剪贴板。"
        case .askEveryTime:
            return "macOS 当前设为“每次询问”。一镜已暂停后台读取以避免反复弹窗；请在“隐私与安全性”中改为“始终允许”。"
        case .denied:
            return "macOS 已禁止一镜读取剪贴板。请在“隐私与安全性”中改为“始终允许”。"
        }
    }

    var needsSettingsButton: Bool {
        self == .askEveryTime || self == .denied
    }
}

struct ClipboardHistoryRowPresentation: Identifiable, Equatable {
    let id: UUID
    let item: ClipboardHistoryItem
    let isImage: Bool
    let previewText: String
    let detailSummary: String
    let timestampLabel: String
    let accessibilitySummary: String
    let searchText: String

    @MainActor
    static func make(
        for item: ClipboardHistoryItem,
        relativeTo now: Date = Date()
    ) -> ClipboardHistoryRowPresentation {
        let timestampLabel = OnePaneFormatters.conciseTimestamp(item.createdAt, relativeTo: now)
        let formattedDate = OnePaneFormatters.shortDateTime(item.createdAt)
        switch item.content {
        case .text(let text):
            let previewLimit = 220
            let prefixSlice = text.prefix(previewLimit + 1)
            let isTruncated = prefixSlice.count > previewLimit
            let preview: String
            if isTruncated {
                preview = String(prefixSlice.prefix(previewLimit)) + "…"
            } else {
                preview = text
            }
            let count = text.count
            let detailSummary = "\(count) 个字符"
            let singleLine = preview.replacingOccurrences(of: "\n", with: " ")
            return ClipboardHistoryRowPresentation(
                id: item.id,
                item: item,
                isImage: false,
                previewText: preview,
                detailSummary: detailSummary,
                timestampLabel: timestampLabel,
                accessibilitySummary: "查看完整文字内容，\(singleLine)，\(detailSummary)，\(formattedDate)",
                searchText: text.lowercased()
            )
        case .image(let metadata):
            let size = OnePaneFormatters.fileSize(metadata.byteCount)
            let detailSummary = "\(metadata.pixelWidth) × \(metadata.pixelHeight) · \(size)"
            return ClipboardHistoryRowPresentation(
                id: item.id,
                item: item,
                isImage: true,
                previewText: "图片",
                detailSummary: detailSummary,
                timestampLabel: timestampLabel,
                accessibilitySummary: "查看完整图片，\(metadata.pixelWidth) × \(metadata.pixelHeight)，\(size)，\(formattedDate)",
                searchText: "图片 image png"
            )
        }
    }
}

@MainActor
final class ClipboardHistoryFeatureModel: ObservableObject {
    static let enabledDefaultsKey = "clipboardHistory.enabled.v1"
    static let maximumItemCountDefaultsKey = "clipboardHistory.maximumItemCount.v1"
    static let defaultMaximumItemCount = 50
    static let allowedMaximumItemCount = 1 ... 200

    @Published private(set) var items: [ClipboardHistoryItem] = []
    @Published private(set) var rowPresentations: [ClipboardHistoryRowPresentation] = []
    @Published private(set) var isEnabled: Bool
    @Published private(set) var maximumItemCount: Int
    @Published private(set) var lastError: String?
    @Published private(set) var pasteboardAccessState: ClipboardHistoryPasteboardAccessState

    private let pasteboard: NSPasteboard
    private let defaults: UserDefaults
    private let observationGate: ClipboardHistoryObservationGate
    private let secureInputChecker: @MainActor @Sendable () -> Bool
    private let store: ClipboardHistoryStore?
    private let captureProcessor: any ClipboardHistoryCaptureProcessing
    private let imageDecoder = ClipboardHistoryImageDecoder()
    private var monitorTask: Task<Void, Never>?
    private var lastSeenChangeCount: Int?
    private var captureRevision: UInt64 = 0
    private var maximumItemCountRevision: UInt64 = 0
    private var inFlightThumbnailTasks: [UUID: Task<NSImage?, Never>] = [:]
    private let thumbnailCache: NSCache<NSUUID, NSImage> = {
        let cache = NSCache<NSUUID, NSImage>()
        cache.countLimit = 200
        return cache
    }()

    init(
        directory: URL,
        defaults: UserDefaults = .standard,
        pasteboard: NSPasteboard = .general,
        observationGate: ClipboardHistoryObservationGate,
        secureInputChecker: @escaping @MainActor @Sendable () -> Bool = {
            IsSecureEventInputEnabled()
        },
        captureProcessor: (any ClipboardHistoryCaptureProcessing)? = nil
    ) {
        self.defaults = defaults
        self.pasteboard = pasteboard
        self.observationGate = observationGate
        self.secureInputChecker = secureInputChecker
        self.captureProcessor = captureProcessor ?? ClipboardHistoryCaptureProcessor()
        self.pasteboardAccessState = Self.accessState(for: pasteboard)

        let savedEnabled = defaults.object(forKey: Self.enabledDefaultsKey) as? Bool
        isEnabled = savedEnabled ?? true

        let savedMaximum = defaults.object(
            forKey: Self.maximumItemCountDefaultsKey
        ) as? NSNumber
        let normalizedMaximum = Self.normalizedMaximumItemCount(
            savedMaximum?.intValue ?? Self.defaultMaximumItemCount
        )
        maximumItemCount = normalizedMaximum

        do {
            store = try ClipboardHistoryStore(
                directory: directory,
                maximumItemCount: normalizedMaximum
            )
            lastError = nil
        } catch {
            store = nil
            lastError = "复制记录目录暂时不可用，当前不会保存新的复制内容。"
        }
    }

    func start() {
        guard monitorTask == nil else { return }
        // Establish a baseline instead of importing whatever happened to be on
        // the clipboard before OnePaw started.
        lastSeenChangeCount = pasteboard.changeCount
        monitorTask = Task { [weak self] in
            guard let self else { return }
            await reload()
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .milliseconds(600))
                } catch {
                    return
                }
                await pollNow()
            }
        }
    }

    func stop() {
        monitorTask?.cancel()
        monitorTask = nil
    }

    func setEnabled(_ enabled: Bool) {
        guard isEnabled != enabled else { return }
        captureRevision &+= 1
        isEnabled = enabled
        defaults.set(enabled, forKey: Self.enabledDefaultsKey)
        // Enabling history should not import content copied while it was off.
        lastSeenChangeCount = pasteboard.changeCount
        lastError = nil
    }

    func setMaximumItemCount(_ requestedValue: Int) {
        let normalizedValue = Self.normalizedMaximumItemCount(requestedValue)
        guard maximumItemCount != normalizedValue else { return }
        maximumItemCountRevision &+= 1
        let revision = maximumItemCountRevision
        maximumItemCount = normalizedValue
        defaults.set(normalizedValue, forKey: Self.maximumItemCountDefaultsKey)
        guard let store else { return }
        Task { @MainActor [weak self] in
            guard let self,
                  self.maximumItemCountRevision == revision else {
                return
            }
            do {
                _ = try await store.trim(maximumItemCount: normalizedValue)
                guard self.maximumItemCountRevision == revision else { return }
                await self.reload()
            } catch {
                guard self.maximumItemCountRevision == revision else { return }
                self.lastError = "无法调整复制记录数量，请检查磁盘空间和文件权限。"
            }
        }
    }

    func pollNow() async {
        refreshPasteboardAccessState()
        let observedChangeCount = pasteboard.changeCount
        guard observedChangeCount != lastSeenChangeCount else { return }
        lastSeenChangeCount = observedChangeCount

        guard isEnabled, let store else { return }
        let gateObservation = observationGate.observation
        let observedCaptureRevision = captureRevision
        guard !gateObservation.isSuppressed,
              !observationGate.shouldSuppress(changeCount: observedChangeCount),
              pasteboardAccessState.allowsAutomaticReadAttempt,
              !secureInputChecker() else {
            return
        }

        // AppKit requires promised pasteboard data to be materialized on the
        // main thread. Read a single candidate here, then move validation and
        // ImageIO header probing to a serial background actor.
        guard let candidate = ClipboardHistoryPasteboardReader.candidate(
            from: pasteboard,
            expectedChangeCount: observedChangeCount
        ),
        pasteboard.changeCount == observedChangeCount,
        observationGate.canCommit(observation: gateObservation) else {
            refreshPasteboardAccessState()
            return
        }
        refreshPasteboardAccessState()
        guard pasteboardAccessState.allowsAuthorizedGenerationCommit else { return }

        let capture = await captureProcessor.capture(from: candidate)
        guard let capture,
              isEnabled,
              captureRevision == observedCaptureRevision,
              pasteboardAccessState.allowsAuthorizedGenerationCommit,
              pasteboard.changeCount == observedChangeCount,
              observationGate.canCommit(observation: gateObservation) else {
            return
        }

        do {
            _ = try await store.record(capture)
            await reload()
            lastError = nil
        } catch {
            lastError = "无法保存这条复制记录，请检查磁盘空间和文件权限。"
        }
    }

    /// Records an image OnePaw has already materialized for automatic
    /// screenshot copy. The matching pasteboard item carries an auto-generated
    /// marker, so history must reuse these bytes instead of asking AppKit to
    /// return the complete PNG on the main thread.
    func recordAutomaticallyCopiedScreenshotPNG(_ pngData: Data) async {
        // Keep the same privacy boundary as pasteboard polling. macOS enables
        // Secure Input around password and other protected fields; clipboard
        // history must not persist a screenshot through this direct fast path
        // while that protection is active.
        guard isEnabled, !secureInputChecker(), let store else { return }
        let observedCaptureRevision = captureRevision
        let candidate = ClipboardHistoryPasteboardCandidate.image(
            data: pngData,
            pasteboardType: NSPasteboard.PasteboardType.png.rawValue,
            fileExtension: "png"
        )
        guard let capture = await captureProcessor.capture(from: candidate),
              isEnabled,
              !secureInputChecker(),
              captureRevision == observedCaptureRevision else {
            return
        }

        do {
            _ = try await store.record(capture)
            guard isEnabled, captureRevision == observedCaptureRevision else { return }
            await reload()
            lastError = nil
        } catch {
            guard isEnabled, captureRevision == observedCaptureRevision else { return }
            lastError = "无法保存这条复制记录，请检查磁盘空间和文件权限。"
        }
    }

    func copy(_ item: ClipboardHistoryItem) async {
        guard let store else { return }
        do {
            switch item.content {
            case .text(let text):
                try observationGate.performSuppressedWrite(to: pasteboard) {
                    pasteboard.clearContents()
                    guard pasteboard.setString(text, forType: .string) else {
                        throw ClipboardHistoryFeatureError.pasteboardWriteFailed
                    }
                }
            case .image(let metadata):
                let data = try await store.imageData(for: item.id)
                try observationGate.performSuppressedWrite(to: pasteboard) {
                    let pasteboardItem = NSPasteboardItem()
                    let type = NSPasteboard.PasteboardType(metadata.pasteboardType)
                    guard pasteboardItem.setData(data, forType: type) else {
                        throw ClipboardHistoryFeatureError.pasteboardWriteFailed
                    }
                    pasteboard.clearContents()
                    guard pasteboard.writeObjects([pasteboardItem]) else {
                        throw ClipboardHistoryFeatureError.pasteboardWriteFailed
                    }
                }
            }
            lastError = nil
        } catch {
            lastError = "无法复制这条记录，它的内容可能已损坏或丢失。"
        }
    }

    func delete(_ item: ClipboardHistoryItem) async {
        guard let store else { return }
        do {
            _ = try await store.delete(id: item.id)
            inFlightThumbnailTasks[item.id]?.cancel()
            inFlightThumbnailTasks[item.id] = nil
            thumbnailCache.removeObject(forKey: item.id as NSUUID)
            await reload()
            lastError = nil
        } catch {
            lastError = "无法删除这条复制记录。"
        }
    }

    func clear() async {
        // Invalidate any candidate currently being validated off the main
        // actor so it cannot reappear after the user clears the history.
        captureRevision &+= 1
        lastSeenChangeCount = pasteboard.changeCount
        guard let store else { return }
        do {
            try await store.clear()
            for task in inFlightThumbnailTasks.values {
                task.cancel()
            }
            inFlightThumbnailTasks.removeAll()
            thumbnailCache.removeAllObjects()
            await reload()
            lastError = nil
        } catch {
            lastError = "无法清空复制记录。"
        }
    }

    func cachedThumbnail(for id: UUID) -> NSImage? {
        thumbnailCache.object(forKey: id as NSUUID)
    }

    func thumbnail(for item: ClipboardHistoryItem) async -> NSImage? {
        guard case .image = item.content, let store else { return nil }
        if let cached = thumbnailCache.object(forKey: item.id as NSUUID) { return cached }
        if let existingTask = inFlightThumbnailTasks[item.id] {
            return await existingTask.value
        }

        let itemID = item.id
        let task = Task<NSImage?, Never> { [weak self] in
            guard let self else { return nil }
            let decoded: ClipboardHistoryDecodedImage?
            if let fileURL = try? await store.imageURL(for: itemID) {
                decoded = await Task.detached(priority: .utility) {
                    ClipboardHistoryImageDecoder.decodeURL(fileURL, maximumPixelSize: 160)
                }.value
            } else if let data = try? await store.imageData(for: itemID) {
                decoded = await self.imageDecoder.decode(data, maximumPixelSize: 160)
            } else {
                decoded = nil
            }
            guard !Task.isCancelled, let decoded else { return nil }
            let image = decoded.image
            let thumbnail = NSImage(
                cgImage: image,
                size: NSSize(width: image.width, height: image.height)
            )
            self.thumbnailCache.setObject(thumbnail, forKey: itemID as NSUUID)
            return thumbnail
        }
        inFlightThumbnailTasks[itemID] = task
        let result = await task.value
        inFlightThumbnailTasks[itemID] = nil
        return result
    }

    func detailImage(for item: ClipboardHistoryItem) async -> NSImage? {
        guard case .image = item.content, let store else { return nil }
        guard let data = try? await store.imageData(for: item.id),
              let decoded = await imageDecoder.decode(
                  data,
                  maximumPixelSize: 3_072
              ) else {
            return nil
        }
        let image = decoded.image
        return NSImage(
            cgImage: image,
            size: NSSize(width: image.width, height: image.height)
        )
    }

    func reload() async {
        guard let store else { return }
        let latestItems = await store.snapshot()
        items = latestItems
        let now = Date()
        rowPresentations = latestItems.map {
            ClipboardHistoryRowPresentation.make(for: $0, relativeTo: now)
        }
    }

    func refreshRelativeTimestamps(relativeTo now: Date = Date()) {
        guard !items.isEmpty else { return }
        let updated = items.map {
            ClipboardHistoryRowPresentation.make(for: $0, relativeTo: now)
        }
        if updated != rowPresentations {
            rowPresentations = updated
        }
    }

    func suppressSensitivePasteboardWrite(_ body: () -> Void) {
        observationGate.performSuppressedWrite(to: pasteboard, body)
    }

    func openPasteboardPrivacySettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity"
        ) else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    private func refreshPasteboardAccessState() {
        let newState = Self.accessState(for: pasteboard)
        if newState != pasteboardAccessState {
            pasteboardAccessState = newState
        }
    }

    private static func accessState(
        for pasteboard: NSPasteboard
    ) -> ClipboardHistoryPasteboardAccessState {
        if #available(macOS 15.4, *) {
            switch pasteboard.accessBehavior {
            case .default:
                return .notRequested
            case .ask:
                return .askEveryTime
            case .alwaysAllow:
                return .alwaysAllowed
            case .alwaysDeny:
                return .denied
            @unknown default:
                return .denied
            }
        }
        return .legacyAllowed
    }

    private static func normalizedMaximumItemCount(_ value: Int) -> Int {
        min(max(value, allowedMaximumItemCount.lowerBound), allowedMaximumItemCount.upperBound)
    }
}

private struct ClipboardHistoryDecodedImage: @unchecked Sendable {
    let image: CGImage
}

enum ClipboardHistoryPasteboardCandidate: Equatable, Sendable {
    case text(String)
    case image(data: Data, pasteboardType: String, fileExtension: String)
}

protocol ClipboardHistoryCaptureProcessing: Sendable {
    func capture(
        from candidate: ClipboardHistoryPasteboardCandidate
    ) async -> ClipboardHistoryCapture?
}

/// CPU-bound validation stays serialized away from the main actor. AppKit
/// pasteboard reads themselves remain on the main actor because promised-data
/// providers are not safe to fulfill from a background thread.
private actor ClipboardHistoryCaptureProcessor: ClipboardHistoryCaptureProcessing {
    private static let maximumTextBytes = 1 * 1_024 * 1_024
    private static let maximumImageBytes = 25 * 1_024 * 1_024
    private static let maximumImageDimension = 20_000
    private static let maximumImagePixels = 50_000_000

    func capture(
        from candidate: ClipboardHistoryPasteboardCandidate
    ) async -> ClipboardHistoryCapture? {
        switch candidate {
        case .text(let text):
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  text.lengthOfBytes(using: .utf8) <= Self.maximumTextBytes else {
                return nil
            }
            return .text(text)

        case .image(let data, let pasteboardType, let fileExtension):
            guard let dimensions = Self.validImageDimensions(
                for: data,
                expectedType: pasteboardType
            ) else {
                return nil
            }
            return .image(
                data: data,
                pasteboardType: pasteboardType,
                pixelWidth: dimensions.width,
                pixelHeight: dimensions.height,
                fileExtension: fileExtension
            )
        }
    }

    private static func validImageDimensions(
        for data: Data,
        expectedType: String
    ) -> (width: Int, height: Int)? {
        guard !data.isEmpty,
              data.count <= maximumImageBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) == 1,
              (CGImageSourceGetType(source) as String?) == expectedType,
              let properties = CGImageSourceCopyPropertiesAtIndex(
                  source,
                  0,
                  [kCGImageSourceShouldCache: false] as CFDictionary
              ) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0,
              height > 0,
              width <= maximumImageDimension,
              height <= maximumImageDimension,
              width <= maximumImagePixels / height else {
            return nil
        }
        return (width, height)
    }
}

/// ImageIO work is serialized away from the main actor so opening a long
/// image history cannot launch hundreds of full-cost decodes on the UI thread.
private actor ClipboardHistoryImageDecoder {
    nonisolated static func decodeURL(
        _ fileURL: URL,
        maximumPixelSize: Int
    ) -> ClipboardHistoryDecodedImage? {
        guard !Task.isCancelled else { return nil }
        let boundedPixelSize = min(max(maximumPixelSize, 1), 4_096)
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(
                  source,
                  0,
                  [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceShouldCacheImmediately: true,
                      kCGImageSourceThumbnailMaxPixelSize: boundedPixelSize,
                  ] as CFDictionary
              ) else {
            return nil
        }
        guard !Task.isCancelled else { return nil }
        return ClipboardHistoryDecodedImage(image: image)
    }

    func decode(
        _ data: Data,
        maximumPixelSize: Int
    ) -> ClipboardHistoryDecodedImage? {
        guard !Task.isCancelled else { return nil }
        let boundedPixelSize = min(max(maximumPixelSize, 1), 4_096)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(
                  source,
                  0,
                  [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceShouldCacheImmediately: true,
                      kCGImageSourceThumbnailMaxPixelSize: boundedPixelSize,
                  ] as CFDictionary
              ) else {
            return nil
        }
        guard !Task.isCancelled else { return nil }
        return ClipboardHistoryDecodedImage(image: image)
    }
}

private enum ClipboardHistoryFeatureError: Error {
    case pasteboardWriteFailed
}

enum ClipboardHistoryPasteboardType {
    static let autoGenerated = NSPasteboard.PasteboardType(
        "org.nspasteboard.AutoGeneratedType"
    )
}

enum ClipboardHistoryPasteboardReader {
    private static let jpegType = NSPasteboard.PasteboardType("public.jpeg")
    private static let forbiddenTypeNames: Set<String> = [
        NSPasteboard.PasteboardType.fileURL.rawValue,
        "NSFilenamesPboardType",
        "com.apple.pasteboard.promised-file-url",
        "com.apple.filepromise",
        "com.apple.filepromise.content",
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
        ClipboardHistoryPasteboardType.autoGenerated.rawValue,
    ]

    @MainActor
    static func candidate(
        from pasteboard: NSPasteboard,
        expectedChangeCount: Int
    ) -> ClipboardHistoryPasteboardCandidate? {
        guard pasteboard.changeCount == expectedChangeCount,
              let items = pasteboard.pasteboardItems,
              items.count == 1,
              let item = items.first else {
            return nil
        }

        let typeNames = Set(item.types.map(\.rawValue))
        guard forbiddenTypeNames.isDisjoint(with: typeNames) else { return nil }

        let imageRepresentations: [(
            type: NSPasteboard.PasteboardType,
            fileExtension: String
        )] = [
            (.png, "png"),
            (jpegType, "jpg"),
            (.tiff, "tiff"),
        ]
        for representation in imageRepresentations where item.types.contains(representation.type) {
            guard let data = item.data(forType: representation.type) else {
                return nil
            }
            return .image(
                data: Data(data),
                pasteboardType: representation.type.rawValue,
                fileExtension: representation.fileExtension
            )
        }

        guard item.types.contains(.string),
              let text = item.string(forType: .string) else {
            return nil
        }
        return .text(text)
    }
}

private enum HistorySegment: String, CaseIterable, Identifiable {
    case clipboard = "复制记录"
    case sharing = "分享记录"

    var id: String { rawValue }
}

struct HistoryPage: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ClipboardHistoryListContent(model: model.clipboardHistory)
    }
}

private struct ClipboardHistoryListContent: View {
    @EnvironmentObject private var appModel: AppModel
    @ObservedObject var model: ClipboardHistoryFeatureModel
    @State private var showingClearConfirmation = false
    @State private var selectedItem: ClipboardHistoryItem?
    @State private var searchText = ""

    private var filteredPresentations: [ClipboardHistoryRowPresentation] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return model.rowPresentations }
        return model.rowPresentations.filter { $0.searchText.contains(query) }
    }

    var body: some View {
        let rows = filteredPresentations
        let lastID = rows.last?.id

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 13))
                            .foregroundStyle(OnePaneTheme.ink3)
                        TextField("搜索复制历史…", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13.5))
                            .foregroundStyle(OnePaneTheme.ink1)
                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(OnePaneTheme.ink3)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(OnePaneTheme.tileFill)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(OnePaneTheme.tileBorder, lineWidth: 1)
                            .allowsHitTesting(false)
                    }

                    WarmPillBadge(text: "\(rows.count)/\(model.maximumItemCount)")
                }
                .padding(.bottom, 14)

                if let guidance = model.pasteboardAccessState.guidance {
                    HStack(spacing: 12) {
                        Label(guidance, systemImage: "hand.raised")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 12)
                        if model.pasteboardAccessState.needsSettingsButton {
                            Button("打开系统设置") {
                                model.openPasteboardPrivacySettings()
                            }
                        }
                    }
                    .padding(14)
                    .background(Color.orange.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .padding(.bottom, 14)
                }

                if let lastError = model.lastError {
                    Label(lastError, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .padding(.bottom, 14)
                }

                // Card header (directly inside LazyVStack so rows below stay truly virtualized)
                ClipboardHistorySectionHeader(title: "最近复制（\(rows.count)）")

                if rows.isEmpty {
                    EmptyContentRow(
                        systemImage: model.isEnabled ? "doc.on.clipboard" : "pause.circle",
                        text: !searchText.isEmpty
                            ? "没有匹配的记录"
                            : (model.isEnabled
                                ? "复制文字或图片后，会显示在这里"
                                : "复制记录已停用，可在设置中重新开启")
                    )
                    .background(
                        UnevenRoundedRectangle(
                            topLeadingRadius: 0,
                            bottomLeadingRadius: 13,
                            bottomTrailingRadius: 13,
                            topTrailingRadius: 0,
                            style: .continuous
                        )
                        .fill(OnePaneTheme.tileFill)
                    )
                    .overlay {
                        BottomRoundedCardBorder(radius: 13)
                            .stroke(OnePaneTheme.tileBorder, lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                } else {
                    ForEach(rows) { presentation in
                        let isLast = presentation.id == lastID
                        ClipboardHistoryRow(
                            presentation: presentation,
                            cachedThumbnail: presentation.isImage
                                ? model.cachedThumbnail(for: presentation.id)
                                : nil,
                            isLast: isLast,
                            loadThumbnail: {
                                await model.thumbnail(for: presentation.item)
                            },
                            onOpen: { selectedItem = presentation.item },
                            onTranslate: { text in
                                appModel.presentTextTranslation(with: text)
                            },
                            onShare: { text in
                                _ = appModel.addText(text)
                            },
                            onCopy: {
                                Task { await model.copy(presentation.item) }
                            },
                            onDelete: {
                                Task { await model.delete(presentation.item) }
                            }
                        )
                    }
                }

                HStack {
                    Text("最多保留 \(model.maximumItemCount) 条")
                        .font(.system(size: 11.5))
                        .foregroundStyle(OnePaneTheme.ink3)
                    Spacer()
                    WarmActionButton(
                        title: "清空复制记录",
                        systemImage: "trash",
                        role: .destructive,
                        isDisabled: model.items.isEmpty,
                        compact: true
                    ) {
                        showingClearConfirmation = true
                    }
                }
                .padding(.top, 14)
            }
            .padding(22)
        }
        .task {
            model.refreshRelativeTimestamps()
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(60))
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                model.refreshRelativeTimestamps()
            }
        }
        .confirmationDialog(
            "确定清空全部复制记录？",
            isPresented: $showingClearConfirmation
        ) {
            Button("清空", role: .destructive) {
                Task { await model.clear() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("这会删除本机保存的文字和图片复制记录，无法撤销。")
        }
        .sheet(item: $selectedItem) { item in
            ClipboardHistoryDetailSheet(item: item, model: model)
        }
    }
}

private struct ClipboardHistorySectionHeader: View {
    let title: String

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(OnePaneTheme.ink2)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            Rectangle()
                .fill(OnePaneTheme.hairline)
                .frame(height: 1)
        }
        .background(
            UnevenRoundedRectangle(
                topLeadingRadius: 13,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: 13,
                style: .continuous
            )
            .fill(OnePaneTheme.tileFill)
        )
        .overlay {
            TopRoundedCardBorder(radius: 13)
                .stroke(OnePaneTheme.tileBorder, lineWidth: 1)
                .allowsHitTesting(false)
        }
    }
}

private struct TopRoundedCardBorder: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let inset = rect.insetBy(dx: 0.5, dy: 0.5)
        let r = min(radius, inset.width / 2, inset.height)
        var path = Path()
        path.move(to: CGPoint(x: inset.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: inset.minX, y: inset.minY + r))
        path.addQuadCurve(
            to: CGPoint(x: inset.minX + r, y: inset.minY),
            control: CGPoint(x: inset.minX, y: inset.minY)
        )
        path.addLine(to: CGPoint(x: inset.maxX - r, y: inset.minY))
        path.addQuadCurve(
            to: CGPoint(x: inset.maxX, y: inset.minY + r),
            control: CGPoint(x: inset.maxX, y: inset.minY)
        )
        path.addLine(to: CGPoint(x: inset.maxX, y: rect.maxY))
        return path
    }
}

private struct BottomRoundedCardBorder: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let inset = rect.insetBy(dx: 0.5, dy: 0.5)
        let r = min(radius, inset.width / 2, inset.height)
        var path = Path()
        path.move(to: CGPoint(x: inset.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: inset.minX, y: inset.maxY - r))
        path.addQuadCurve(
            to: CGPoint(x: inset.minX + r, y: inset.maxY),
            control: CGPoint(x: inset.minX, y: inset.maxY)
        )
        path.addLine(to: CGPoint(x: inset.maxX - r, y: inset.maxY))
        path.addQuadCurve(
            to: CGPoint(x: inset.maxX, y: inset.maxY - r),
            control: CGPoint(x: inset.maxX, y: inset.maxY)
        )
        path.addLine(to: CGPoint(x: inset.maxX, y: rect.minY))
        return path
    }
}

private struct ClipboardHistoryRow: View {
    let presentation: ClipboardHistoryRowPresentation
    let cachedThumbnail: NSImage?
    let isLast: Bool
    let loadThumbnail: () async -> NSImage?
    let onOpen: () -> Void
    let onTranslate: (String) -> Void
    let onShare: (String) -> Void
    let onCopy: () -> Void
    let onDelete: () -> Void

    @State private var loadedThumbnail: NSImage?

    var body: some View {
        let resolvedThumbnail = loadedThumbnail ?? cachedThumbnail

        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: onOpen) {
                    HStack(spacing: 14) {
                        preview(thumbnail: resolvedThumbnail)
                        VStack(alignment: .leading, spacing: 5) {
                            if presentation.isImage {
                                Text("图片")
                                    .fontWeight(.medium)
                            } else {
                                Text(presentation.previewText)
                                    .lineLimit(2)
                            }
                            HStack(spacing: 5) {
                                Text(presentation.detailSummary)
                                Text("·")
                                Text(presentation.timestampLabel)
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 12)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help("查看完整内容")
                .accessibilityLabel(presentation.accessibilitySummary)
                .accessibilityHint("打开弹窗查看完整内容")

                HStack(spacing: 6) {
                    if case .text(let text) = presentation.item.content {
                        WarmRowIconButton(systemImage: "character.book.closed", help: "翻译这段文字") {
                            onTranslate(text)
                        }
                        WarmRowIconButton(systemImage: "dot.radiowaves.left.and.right", help: "加入局域网共享") {
                            onShare(text)
                        }
                    }

                    WarmRowIconButton(systemImage: "doc.on.doc", help: "复制回剪贴板", action: onCopy)
                    WarmRowIconButton(systemImage: "trash", isDestructive: true, help: "删除这条记录", action: onDelete)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            if !isLast {
                Rectangle()
                    .fill(OnePaneTheme.hairline)
                    .frame(height: 1)
            }
        }
        .background(rowBackground)
        .overlay(rowBorder)
        .task(id: presentation.id) {
            guard presentation.isImage, cachedThumbnail == nil else {
                if let cachedThumbnail, loadedThumbnail !== cachedThumbnail {
                    loadedThumbnail = cachedThumbnail
                }
                return
            }
            loadedThumbnail = await loadThumbnail()
        }
    }

    @ViewBuilder
    private var rowBackground: some View {
        if isLast {
            UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: 13,
                bottomTrailingRadius: 13,
                topTrailingRadius: 0,
                style: .continuous
            )
            .fill(OnePaneTheme.tileFill)
        } else {
            Rectangle().fill(OnePaneTheme.tileFill)
        }
    }

    @ViewBuilder
    private var rowBorder: some View {
        if isLast {
            BottomRoundedCardBorder(radius: 13)
                .stroke(OnePaneTheme.tileBorder, lineWidth: 1)
                .allowsHitTesting(false)
        } else {
            HStack {
                Rectangle().fill(OnePaneTheme.tileBorder).frame(width: 1)
                Spacer()
                Rectangle().fill(OnePaneTheme.tileBorder).frame(width: 1)
            }
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func preview(thumbnail: NSImage?) -> some View {
        if presentation.isImage {
            Group {
                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "photo")
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: 64, height: 48)
            .background(Color.secondary.opacity(0.07))
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.crossToolAccent.opacity(0.09))
                .frame(width: 64, height: 48)
                .overlay {
                    Image(systemName: "text.alignleft")
                        .foregroundStyle(Color.crossToolAccent)
                }
        }
    }
}

private struct ClipboardHistoryDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let item: ClipboardHistoryItem
    @ObservedObject var model: ClipboardHistoryFeatureModel
    @State private var detailImage: NSImage?
    @State private var isLoadingImage = false
    @State private var imageLoadFailed = false
    @State private var copyFeedback: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Label(title, systemImage: iconName)
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text(item.createdAt, format: .dateTime.year().month().day().hour().minute())
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(metadataDescription)
                .font(.callout)
                .foregroundStyle(.secondary)

            Divider()

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            HStack {
                if let copyFeedback {
                    Label(
                        copyFeedback,
                        systemImage: model.lastError == nil
                            ? "checkmark.circle.fill"
                            : "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(model.lastError == nil ? .green : .red)
                } else {
                    Text(usageHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                WarmActionButton(
                    title: "复制完整内容",
                    systemImage: "doc.on.doc",
                    role: .primary,
                    isDisabled: copyButtonIsDisabled
                ) {
                    Task {
                        await model.copy(item)
                        copyFeedback = model.lastError ?? "已复制到剪贴板"
                    }
                }
                WarmActionButton(title: "关闭", role: .secondary) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(minWidth: 640, idealWidth: 760, minHeight: 480, idealHeight: 620)
        .task(id: item.id) {
            await loadImageIfNeeded()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch item.content {
        case .text(let text):
            ClipboardHistoryTextDetailView(text: text)
                .background(Color.secondary.opacity(0.045))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.crossToolBorder, lineWidth: 1)
                }

        case .image(let metadata):
            Group {
                if let detailImage {
                    GeometryReader { geometry in
                        Image(nsImage: detailImage)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(
                                width: max(geometry.size.width - 24, 1),
                                height: max(geometry.size.height - 24, 1)
                            )
                            .padding(12)
                            .accessibilityLabel(
                                "完整复制图片，尺寸 \(metadata.pixelWidth) × \(metadata.pixelHeight)"
                            )
                    }
                } else if isLoadingImage {
                    ProgressView("正在载入图片…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if imageLoadFailed {
                    ContentUnavailableView(
                        "无法显示图片",
                        systemImage: "photo.badge.exclamationmark",
                        description: Text("图片文件可能已损坏或被移除。")
                    )
                }
            }
            .background(Color.secondary.opacity(0.045))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.crossToolBorder, lineWidth: 1)
            }
        }
    }

    private var title: String {
        switch item.content {
        case .text: "完整文字"
        case .image: "完整图片"
        }
    }

    private var iconName: String {
        switch item.content {
        case .text: "text.alignleft"
        case .image: "photo"
        }
    }

    private var metadataDescription: String {
        switch item.content {
        case .text(let text):
            "\(text.count) 个字符"
        case .image(let metadata):
            "\(metadata.pixelWidth) × \(metadata.pixelHeight) · "
                + ByteCountFormatter.string(
                    fromByteCount: metadata.byteCount,
                    countStyle: .file
                )
        }
    }

    private var usageHint: String {
        switch item.content {
        case .text: "文字可选择并复制"
        case .image: "图片按原始比例完整显示"
        }
    }

    private var copyButtonIsDisabled: Bool {
        guard case .image = item.content else { return false }
        return isLoadingImage || imageLoadFailed
    }

    private func loadImageIfNeeded() async {
        guard case .image = item.content else { return }
        isLoadingImage = true
        imageLoadFailed = false
        let image = await model.detailImage(for: item)
        guard !Task.isCancelled else { return }
        detailImage = image
        imageLoadFailed = image == nil
        isLoadingImage = false
    }
}

private struct ClipboardHistoryTextDetailView: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let textView = NSTextView(frame: .zero)
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.font = .preferredFont(forTextStyle: .body)
        textView.textContainerInset = NSSize(width: 14, height: 14)
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(
            width: 0,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.string = text
        textView.setAccessibilityLabel("完整复制文字")
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView,
              textView.string != text else {
            return
        }
        textView.string = text
        textView.scrollToBeginningOfDocument(nil)
    }
}

private struct SharingHistoryContent: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let items = (model.sharedItems + model.receivedItems)
            .sorted { $0.createdAt > $1.createdAt }
        ContentSection(title: "全部分享记录") {
            if items.isEmpty {
                EmptyContentRow(systemImage: "clock", text: "还没有分享或接收记录")
            } else {
                ForEach(items) { item in
                    SharedItemRow(
                        item: item,
                        showsRemove: model.publicItems.contains(where: { $0.id == item.id }),
                        showsPublish: item.direction == .incoming
                            && !model.publicItems.contains(where: { $0.id == item.id })
                    )
                    if item.id != items.last?.id { Divider() }
                }
            }
        }
    }
}

struct ClipboardHistorySettingsSection: View {
    @ObservedObject var model: ClipboardHistoryFeatureModel

    var body: some View {
        Section("复制历史") {
            Toggle(
                "记录复制历史",
                isOn: Binding(
                    get: { model.isEnabled },
                    set: { model.setEnabled($0) }
                )
            )
            if let guidance = model.pasteboardAccessState.guidance {
                HStack(alignment: .firstTextBaseline) {
                    Text(guidance)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if model.pasteboardAccessState.needsSettingsButton {
                        Button("打开隐私与安全性") {
                            model.openPasteboardPrivacySettings()
                        }
                    }
                }
            }
            Stepper(
                value: Binding(
                    get: { model.maximumItemCount },
                    set: { model.setMaximumItemCount($0) }
                ),
                in: ClipboardHistoryFeatureModel.allowedMaximumItemCount
            ) {
                LabeledContent("最多保留", value: "\(model.maximumItemCount) 条")
            }
            .disabled(!model.isEnabled)
            Text("支持文字和图片。关闭后不再新增记录，已有记录继续保留；快捷翻译产生的临时复制会在隔离期内跳过。")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}
