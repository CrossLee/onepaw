import AppKit
import CrossToolCore
import Foundation
import SwiftUI

enum DeveloperToolKind: String, CaseIterable, Identifiable, Sendable {
    case jsonFormatter
    case base64Encoder
    case uuidGenerator

    var id: String { rawValue }

    var title: String {
        switch self {
        case .jsonFormatter: return "JSON 格式化"
        case .base64Encoder: return "Base64 编码"
        case .uuidGenerator: return "UUID 生成"
        }
    }
}

struct DeveloperToolsFeedback: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case information
        case success
        case error

        var systemImage: String {
            switch self {
            case .information: return "info.circle.fill"
            case .success: return "checkmark.circle.fill"
            case .error: return "exclamationmark.triangle.fill"
            }
        }

        var color: Color {
            switch self {
            case .information: return .crossToolAccent
            case .success: return .green
            case .error: return .red
            }
        }
    }

    let kind: Kind
    let message: String
}

@MainActor
final class DeveloperToolsFeatureModel: ObservableObject {
    static let maximumInteractiveInputBytes = JSONTextFormatter.maximumInputBytes

    @Published var selectedTool: DeveloperToolKind = .jsonFormatter {
        didSet {
            guard selectedTool != oldValue else { return }
            if oldValue == .jsonFormatter {
                cancelJSONFormatting()
            }
            feedback = nil
        }
    }
    @Published private(set) var jsonInput = ""
    @Published private(set) var jsonOutput = ""
    @Published private(set) var isFormattingJSON = false
    @Published private(set) var base64Input = ""
    @Published private(set) var base64Output = ""
    @Published var uuidCount = 1 {
        didSet {
            guard uuidCount != oldValue else { return }
            uuidOutput = ""
            feedback = nil
        }
    }
    @Published var uuidFormat: UUIDTextFormat = .lowercase {
        didSet {
            guard uuidFormat != oldValue else { return }
            uuidOutput = ""
            feedback = nil
        }
    }
    @Published private(set) var uuidOutput = ""
    @Published private(set) var feedback: DeveloperToolsFeedback?

    private let pasteboard: NSPasteboard
    private var jsonFormattingTask: Task<Void, Never>?
    private var jsonFormattingGeneration: UInt64 = 0

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    deinit {
        jsonFormattingTask?.cancel()
    }

    func updateJSONInput(_ input: String) {
        guard input != jsonInput else { return }
        jsonInput = input
        jsonOutput = ""
        cancelJSONFormatting()
        feedback = nil
    }

    func pasteJSON() {
        guard let text = readablePasteboardText() else { return }
        updateJSONInput(text)
    }

    /// Reads the clipboard exactly once, switches to the JSON tool, and starts
    /// formatting without requiring a second button click. An empty or
    /// non-text clipboard clears stale input/output and cancels in-flight work
    /// so a shortcut can never reformat an earlier clipboard value.
    func formatJSONFromPasteboard() {
        selectedTool = .jsonFormatter
        guard let text = pasteboard.string(forType: .string), !text.isEmpty else {
            clearJSON()
            feedback = DeveloperToolsFeedback(
                kind: .information,
                message: "剪贴板里没有可用的文字。"
            )
            return
        }

        updateJSONInput(text)
        formatJSON()
    }

    func clearJSON() {
        jsonInput = ""
        jsonOutput = ""
        cancelJSONFormatting()
        feedback = nil
    }

    func formatJSON() {
        let source = jsonInput
        jsonFormattingGeneration &+= 1
        let generation = jsonFormattingGeneration
        jsonFormattingTask?.cancel()
        isFormattingJSON = true
        jsonOutput = ""
        feedback = nil

        jsonFormattingTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let outcome = await Task.detached(priority: .userInitiated) {
                do {
                    return JSONFormattingOutcome.success(
                        try JSONTextFormatter.format(source)
                    )
                } catch {
                    return JSONFormattingOutcome.failure(error.localizedDescription)
                }
            }.value

            guard !Task.isCancelled,
                  let self,
                  generation == self.jsonFormattingGeneration else {
                return
            }

            self.isFormattingJSON = false
            self.jsonFormattingTask = nil
            switch outcome {
            case .success(let output):
                self.jsonOutput = output
                self.feedback = DeveloperToolsFeedback(
                    kind: .success,
                    message: "JSON 已完成严格校验和格式化。"
                )
            case .failure(let message):
                self.feedback = DeveloperToolsFeedback(kind: .error, message: message)
            }
        }
    }

    func copyJSONResult() {
        copy(jsonOutput, successMessage: "格式化结果已复制。")
    }

    func updateBase64Input(_ input: String) {
        guard input != base64Input else { return }
        base64Input = input
        base64Output = ""
        feedback = nil
    }

    func pasteBase64() {
        guard let text = readablePasteboardText() else { return }
        updateBase64Input(text)
    }

    func clearBase64() {
        base64Input = ""
        base64Output = ""
        feedback = nil
    }

    func encodeBase64() {
        guard !base64Input.isEmpty else {
            feedback = DeveloperToolsFeedback(
                kind: .information,
                message: "请先输入要编码的文字。"
            )
            return
        }
        guard base64Input.utf8.count <= Self.maximumInteractiveInputBytes else {
            feedback = DeveloperToolsFeedback(
                kind: .error,
                message: Self.inputTooLargeMessage
            )
            return
        }

        base64Output = Base64TextEncoder.encode(base64Input)
        feedback = DeveloperToolsFeedback(
            kind: .success,
            message: "已按原始 UTF-8 内容完成 Base64 编码。"
        )
    }

    func copyBase64Result() {
        copy(base64Output, successMessage: "Base64 编码结果已复制。")
    }

    func generateUUIDs() {
        do {
            uuidOutput = try UUIDTextGenerator.generate(
                count: uuidCount,
                format: uuidFormat
            )
            feedback = DeveloperToolsFeedback(
                kind: .success,
                message: uuidCount == 1 ? "UUID 已生成。" : "已生成 \(uuidCount) 个 UUID。"
            )
        } catch {
            uuidOutput = ""
            feedback = DeveloperToolsFeedback(
                kind: .error,
                message: error.localizedDescription
            )
        }
    }

    func copyUUIDResult() {
        copy(uuidOutput, successMessage: "UUID 已复制。")
    }

    func dismissFeedback() {
        feedback = nil
    }

    private func cancelJSONFormatting() {
        jsonFormattingGeneration &+= 1
        jsonFormattingTask?.cancel()
        jsonFormattingTask = nil
        isFormattingJSON = false
    }

    private func readablePasteboardText() -> String? {
        guard let text = pasteboard.string(forType: .string), !text.isEmpty else {
            feedback = DeveloperToolsFeedback(
                kind: .information,
                message: "剪贴板里没有可用的文字。"
            )
            return nil
        }
        return text
    }

    private func copy(_ text: String, successMessage: String) {
        guard !text.isEmpty else { return }
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else {
            feedback = DeveloperToolsFeedback(
                kind: .error,
                message: "没有成功写入剪贴板，请重试。"
            )
            return
        }
        feedback = DeveloperToolsFeedback(kind: .success, message: successMessage)
    }

    private static var inputTooLargeMessage: String {
        let mebibytes = maximumInteractiveInputBytes / 1_048_576
        return "内容超过 \(mebibytes) MB，请缩小后再处理。"
    }
}

private enum JSONFormattingOutcome: Sendable {
    case success(String)
    case failure(String)
}

struct DeveloperToolsPage: View {
    @ObservedObject var model: DeveloperToolsFeatureModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                toolPicker
                toolContent
            }
            .padding(22)
        }
    }

    private var toolPicker: some View {
        WarmSegmentedControl(
            options: DeveloperToolKind.allCases.map { ($0.title, $0) },
            selection: $model.selectedTool,
            fullWidth: true
        )
        .accessibilityLabel("选择开发工具")
    }

    @ViewBuilder
    private var toolContent: some View {
        switch model.selectedTool {
        case .jsonFormatter:
            jsonFormatter
        case .base64Encoder:
            base64Encoder
        case .uuidGenerator:
            uuidGenerator
        }
    }

    private var jsonFormatter: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                editorCard(
                    title: "原始 JSON",
                    text: Binding(
                        get: { model.jsonInput },
                        set: { model.updateJSONInput($0) }
                    ),
                    placeholder: "输入或粘贴 JSON 内容",
                    isEditable: true,
                    footer: "最多 1 MB"
                ) {
                    WarmActionButton(title: "粘贴", systemImage: "doc.on.clipboard", role: .ghost, compact: true) {
                        model.pasteJSON()
                    }
                    WarmActionButton(
                        title: "清空",
                        systemImage: "xmark",
                        role: .ghost,
                        isDisabled: model.jsonInput.isEmpty,
                        compact: true
                    ) {
                        model.clearJSON()
                    }
                }

                editorCard(
                    title: "格式化结果",
                    text: .constant(model.jsonOutput),
                    placeholder: model.isFormattingJSON ? "正在格式化…" : "结果会显示在这里",
                    isEditable: false,
                    footer: "保留键顺序与转义"
                ) {
                    WarmActionButton(
                        title: "复制结果",
                        systemImage: "doc.on.doc",
                        role: .ghost,
                        isDisabled: model.jsonOutput.isEmpty,
                        compact: true
                    ) {
                        model.copyJSONResult()
                    }
                }
            }

            feedbackIfPresent

            primaryButton(
                title: model.isFormattingJSON ? "正在格式化…" : "格式化",
                systemImage: "curlybraces",
                isWorking: model.isFormattingJSON,
                isDisabled: model.jsonInput.isEmpty || model.isFormattingJSON
            ) {
                model.formatJSON()
            }
            .keyboardShortcut(.return, modifiers: .command)
        }
    }

    private var base64Encoder: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                editorCard(
                    title: "原始文字",
                    text: Binding(
                        get: { model.base64Input },
                        set: { model.updateBase64Input($0) }
                    ),
                    placeholder: "输入或粘贴要编码的文字",
                    isEditable: true,
                    footer: "UTF-8"
                ) {
                    WarmActionButton(title: "粘贴", systemImage: "doc.on.clipboard", role: .ghost, compact: true) {
                        model.pasteBase64()
                    }
                    WarmActionButton(
                        title: "清空",
                        systemImage: "xmark",
                        role: .ghost,
                        isDisabled: model.base64Input.isEmpty,
                        compact: true
                    ) {
                        model.clearBase64()
                    }
                }

                editorCard(
                    title: "编码结果",
                    text: .constant(model.base64Output),
                    placeholder: "Base64 结果会显示在这里",
                    isEditable: false,
                    footer: "标准 Base64"
                ) {
                    WarmActionButton(
                        title: "复制结果",
                        systemImage: "doc.on.doc",
                        role: .ghost,
                        isDisabled: model.base64Output.isEmpty,
                        compact: true
                    ) {
                        model.copyBase64Result()
                    }
                }
            }

            feedbackIfPresent

            primaryButton(
                title: "编码",
                systemImage: "arrow.right.square",
                isWorking: false,
                isDisabled: model.base64Input.isEmpty
            ) {
                model.encodeBase64()
            }
            .keyboardShortcut(.return, modifiers: .command)
        }
    }

    private var uuidGenerator: some View {
        VStack(alignment: .leading, spacing: 14) {
            WarmBentoTile(padding: EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)) {
                HStack(alignment: .center, spacing: 16) {
                    WarmStepperControl(label: "数量", value: $model.uuidCount, range: 1...100)

                    WarmSegmentedControl(
                        options: UUIDTextFormat.allCases.map { (uuidFormatTitle($0), $0) },
                        selection: $model.uuidFormat
                    )

                    Spacer(minLength: 0)

                    WarmActionButton(
                        title: "生成",
                        systemImage: "arrow.clockwise",
                        role: .primary,
                        minWidth: 100
                    ) {
                        model.generateUUIDs()
                    }
                    .keyboardShortcut(.return, modifiers: .command)
                }
            }

            feedbackIfPresent

            editorCard(
                title: "生成结果",
                text: .constant(model.uuidOutput),
                placeholder: "点击“生成”创建 UUID",
                isEditable: false,
                footer: model.uuidOutput.isEmpty ? "每行一个" : "共 \(model.uuidCount) 个"
            ) {
                WarmActionButton(
                    title: "复制结果",
                    systemImage: "doc.on.doc",
                    role: .ghost,
                    isDisabled: model.uuidOutput.isEmpty,
                    compact: true
                ) {
                    model.copyUUIDResult()
                }
            }
        }
    }

    @ViewBuilder
    private var feedbackIfPresent: some View {
        if let feedback = model.feedback {
            feedbackBanner(feedback)
                .task(id: feedback) {
                    guard feedback.kind == .success else { return }
                    do {
                        try await Task.sleep(for: .seconds(2.8))
                    } catch {
                        return
                    }
                    guard !Task.isCancelled, model.feedback == feedback else { return }
                    model.dismissFeedback()
                }
        }
    }

    private func editorCard<TrailingActions: View>(
        title: String,
        text: Binding<String>,
        placeholder: String,
        isEditable: Bool,
        footer: String,
        @ViewBuilder trailingActions: () -> TrailingActions
    ) -> some View {
        WarmBentoTile(padding: EdgeInsets(top: 14, leading: 15, bottom: 13, trailing: 15)) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(OnePaneTheme.ink1)
                    Spacer(minLength: 8)
                    HStack(spacing: 4) {
                        trailingActions()
                    }
                }

                WarmTextWell(minHeight: 240, isEditable: isEditable) {
                    ZStack(alignment: .topLeading) {
                        if text.wrappedValue.isEmpty {
                            Text(placeholder)
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundStyle(OnePaneTheme.ink3)
                                .padding(.leading, 5)
                                .padding(.top, 1)
                                .allowsHitTesting(false)
                        }

                        TextEditor(text: text)
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(OnePaneTheme.ink1)
                            .scrollContentBackground(.hidden)
                            .disabled(!isEditable)
                            .accessibilityLabel(title)
                    }
                }

                HStack {
                    Text(footer)
                        .foregroundStyle(OnePaneTheme.ink3)
                    Spacer()
                    Text("\(text.wrappedValue.count) 字符")
                        .monospacedDigit()
                        .foregroundStyle(OnePaneTheme.ink3)
                }
                .font(.system(size: 11.5))
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func primaryButton(
        title: String,
        systemImage: String,
        isWorking: Bool,
        isDisabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        WarmActionButton(
            title: title,
            systemImage: systemImage,
            role: .primary,
            isWorking: isWorking,
            isDisabled: isDisabled,
            minWidth: 136,
            action: action
        )
    }

    private func feedbackBanner(_ feedback: DeveloperToolsFeedback) -> some View {
        HStack(spacing: 10) {
            Image(systemName: feedback.kind.systemImage)
                .foregroundStyle(feedback.kind.color)
            Text(feedback.message)
                .font(.system(size: 12.5))
                .foregroundStyle(OnePaneTheme.ink1)
            Spacer(minLength: 8)
            WarmIconButton(systemImage: "xmark", size: 24, help: "关闭提示") {
                model.dismissFeedback()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(feedback.kind.color.opacity(0.11))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(feedback.kind.color.opacity(0.28), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("处理提示")
        .accessibilityValue(feedback.message)
    }

    private func uuidFormatTitle(_ format: UUIDTextFormat) -> String {
        switch format {
        case .lowercase: return "小写"
        case .uppercase: return "大写"
        }
    }
}
