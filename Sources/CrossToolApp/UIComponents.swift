import AppKit
import CoreImage.CIFilterBuiltins
import CrossToolCore
import SwiftUI

extension Color {
    static let crossToolAccent = OnePaneTheme.gold
    static let crossToolCanvas = Color.clear
    static let crossToolBorder = OnePaneTheme.tileBorder
}

struct PageHeader: View {
    let title: String
    let subtitle: String

    init(title: String, subtitle: String = "") {
        self.title = title
        self.subtitle = subtitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(OnePaneTheme.ink1)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(OnePaneTheme.ink2)
            }
        }
    }
}

struct SharingStatusCard: View {
    @EnvironmentObject private var model: AppModel
    @Binding var showingQRCode: Bool
    @State private var showingAccessCodeEditor = false

    var body: some View {
        HStack(spacing: 14) {
            Circle()
                .fill(statusColor)
                .frame(width: 9, height: 9)
                .shadow(color: model.isServerRunning ? statusColor.opacity(0.6) : .clear, radius: 5)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(statusTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(OnePaneTheme.ink1)
                    WarmPillBadge(
                        text: "访问码 \(model.sessionToken)",
                        foreground: OnePaneTheme.gold,
                        background: OnePaneTheme.goldSoft
                    )
                    Button("修改") {
                        showingAccessCodeEditor = true
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(OnePaneTheme.gold)
                    .accessibilityLabel("修改共享访问码")
                }

                Text(model.shareAddress)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(OnePaneTheme.ink2)
                    .textSelection(.enabled)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            HStack(spacing: 8) {
                WarmRingButton(
                    systemImage: "link",
                    accent: OnePaneTheme.gold,
                    isPrimary: model.isServerRunning,
                    size: 36,
                    help: "复制共享链接"
                ) {
                    model.copyShareLink()
                }
                .disabled(!model.isServerRunning)
                .opacity(model.isServerRunning ? 1 : 0.4)
                .accessibilityLabel("复制链接")

                WarmRingButton(
                    systemImage: "qrcode",
                    accent: OnePaneTheme.cyan,
                    isPrimary: false,
                    size: 36,
                    help: "显示二维码"
                ) {
                    showingQRCode = true
                }
                .disabled(!model.isServerRunning)
                .opacity(model.isServerRunning ? 1 : 0.4)
                .accessibilityLabel("显示二维码")

                WarmRingButton(
                    systemImage: model.isServerRunning ? "stop.fill" : "play.fill",
                    accent: model.isServerRunning ? OnePaneTheme.emerald : OnePaneTheme.ink3,
                    isPrimary: model.isServerRunning,
                    size: 36,
                    help: model.isServerRunning ? "停止共享" : "开始共享"
                ) {
                    model.toggleServer()
                }
                .accessibilityLabel(model.isServerRunning ? "停止共享" : "开始共享")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(OnePaneTheme.tileFill)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(OnePaneTheme.tileBorder, lineWidth: 1)
        }
        .sheet(isPresented: $showingAccessCodeEditor) {
            ShareAccessCodeEditor(accessCode: model.sessionToken)
                .environmentObject(model)
        }
    }

    private var statusColor: Color {
        switch model.serverState {
        case .running: return OnePaneTheme.emerald
        case .starting: return OnePaneTheme.amber
        case .failed: return OnePaneTheme.danger
        case .stopped: return OnePaneTheme.ink3
        }
    }

    private var statusTitle: String {
        switch model.serverState {
        case .running: return "局域网快传"
        case .starting: return "启动中…"
        case .failed(let message): return "启动失败：\(message)"
        case .stopped: return "共享已关闭"
        }
    }
}

struct QuickActionCard: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 13) {
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(OnePaneTheme.gold)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(OnePaneTheme.ink1)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(OnePaneTheme.ink2)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(OnePaneTheme.ink3)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(isHovering ? OnePaneTheme.tileHover : OnePaneTheme.tileFill)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(isHovering ? OnePaneTheme.tileBorderHover : OnePaneTheme.tileBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

struct FileDropZone: View {
    @EnvironmentObject private var model: AppModel
    @State private var isTargeted = false
    let chooseFiles: () -> Void

    var body: some View {
        Button(action: chooseFiles) {
            HStack(spacing: 10) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(isTargeted ? OnePaneTheme.gold : OnePaneTheme.ink2)
                Text("拖入文件加入共享，或点击选取")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isTargeted ? OnePaneTheme.ink1 : OnePaneTheme.ink2)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 66)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(isTargeted ? OnePaneTheme.goldSoft : OnePaneTheme.tileFill.opacity(0.65))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(
                    isTargeted ? OnePaneTheme.gold : OnePaneTheme.tileBorderHover,
                    style: StrokeStyle(lineWidth: 1.1, dash: [5, 4])
                )
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.addFiles(urls)
            return !urls.isEmpty
        } isTargeted: { targeted in
            isTargeted = targeted
        }
    }
}

struct ContentSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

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
            VStack(spacing: 0) {
                content
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(OnePaneTheme.tileFill)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(OnePaneTheme.tileBorder, lineWidth: 1)
        }
    }
}

struct EmptyContentRow: View {
    let systemImage: String
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 13))
                .foregroundStyle(OnePaneTheme.ink3)
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(OnePaneTheme.ink3)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 15)
    }
}

struct SharedItemRow: View {
    @EnvironmentObject private var model: AppModel
    let item: SharedItem
    let showsRemove: Bool
    var showsPublish = false
    @State private var isHovering = false
    @State private var isHoveringLink = false

    private var webURL: URL? {
        item.detectedWebURL
    }

    var body: some View {
        HStack(spacing: 12) {
            thumbnail
            VStack(alignment: .leading, spacing: 3) {
                if let webURL {
                    Button {
                        model.openSharedLink(webURL)
                    } label: {
                        Text(item.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(OnePaneTheme.sky)
                            .underline(isHoveringLink)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("在默认浏览器中打开 \(webURL.absoluteString)")
                    .accessibilityLabel("在默认浏览器中打开链接")
                    .onHover { hovering in
                        isHoveringLink = hovering
                        if hovering {
                            NSCursor.pointingHand.set()
                        } else {
                            NSCursor.arrow.set()
                        }
                    }
                } else {
                    Text(item.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(OnePaneTheme.ink1)
                        .lineLimit(1)
                }
                HStack(spacing: 5) {
                    if let bytes = item.byteCount {
                        Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                            .monospacedDigit()
                    }
                    if item.direction == .incoming {
                        Text("· 外部传入")
                        if let remote = item.remoteAddress {
                            Text("· \(remote)")
                        }
                    } else {
                        Text("· 本机发出")
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(OnePaneTheme.ink3)
            }
            Spacer()
            HStack(spacing: 6) {
                if item.kind == .text {
                    if let webURL {
                        Button {
                            model.openSharedLink(webURL)
                        } label: {
                            Image(systemName: "arrow.up.right.square")
                                .font(.system(size: 12))
                                .foregroundStyle(OnePaneTheme.sky)
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(Color.white.opacity(isHovering ? 0.09 : 0.04)))
                        }
                        .buttonStyle(.plain)
                        .help("在默认浏览器中打开")
                    }
                    Button {
                        model.copyText(item)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 12))
                            .foregroundStyle(OnePaneTheme.ink2)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Color.white.opacity(isHovering ? 0.09 : 0.04)))
                    }
                    .buttonStyle(.plain)
                    .help(webURL == nil ? "复制文字" : "复制链接")
                } else {
                    Button {
                        model.reveal(item)
                    } label: {
                        Image(systemName: "folder")
                            .font(.system(size: 12))
                            .foregroundStyle(OnePaneTheme.ink2)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Color.white.opacity(isHovering ? 0.09 : 0.04)))
                    }
                    .buttonStyle(.plain)
                    .help("在 Finder 中显示")
                }
                if showsRemove {
                    Button(role: .destructive) {
                        model.removePublicItem(item)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 12))
                            .foregroundStyle(OnePaneTheme.danger.opacity(0.9))
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Color.white.opacity(isHovering ? 0.09 : 0.04)))
                    }
                    .buttonStyle(.plain)
                    .help("从共享区移除")
                } else if showsPublish, item.direction == .incoming {
                    Button {
                        model.publishIncoming(item)
                    } label: {
                        Image(systemName: "arrow.up.doc")
                            .font(.system(size: 12))
                            .foregroundStyle(OnePaneTheme.gold)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Color.white.opacity(isHovering ? 0.09 : 0.04)))
                    }
                    .buttonStyle(.plain)
                    .help("重新加入共享区")
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(isHovering ? Color.white.opacity(0.03) : Color.clear)
        .onHover { isHovering = $0 }
    }

    @ViewBuilder
    private var thumbnail: some View {
        if item.kind == .image, let url = item.fileURL {
            AsyncDownsampledThumbnail(url: url, maxPixelSize: 128)
                .frame(width: 44, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else if webURL != nil {
            Image(systemName: "link")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(OnePaneTheme.sky)
                .frame(width: 44, height: 36)
                .background(Color.white.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else {
            Image(systemName: item.kind == .text ? "text.alignleft" : "doc.fill")
                .font(.system(size: 16))
                .foregroundStyle(item.kind == .text ? OnePaneTheme.gold : OnePaneTheme.ink2)
                .frame(width: 44, height: 36)
                .background(Color.white.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }
}

struct ShareTextSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("分享文字")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(OnePaneTheme.ink1)
            TextEditor(text: $text)
                .font(.system(size: 13.5))
                .padding(8)
                .frame(minHeight: 150)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.25)))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(OnePaneTheme.tileBorder, lineWidth: 1)
                }
            HStack(spacing: 8) {
                Spacer()
                WarmActionButton(title: "取消", role: .secondary) { dismiss() }
                WarmActionButton(
                    title: "加入共享",
                    role: .primary,
                    isDisabled: text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ) {
                    if model.addText(text) { dismiss() }
                }
            }
        }
        .padding(22)
        .frame(width: 460)
        .preferredColorScheme(.dark)
    }
}

struct QRCodeSheet: View {
    @Environment(\.dismiss) private var dismiss
    let value: String
    let accessCode: String?

    init(value: String, accessCode: String? = nil) {
        self.value = value
        self.accessCode = accessCode
    }

    var body: some View {
        VStack(spacing: 16) {
            Text("扫码访问")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(OnePaneTheme.ink1)
            if let image = makeQRCode() {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 220, height: 220)
                    .padding(16)
                    .background(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            Text(value)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(OnePaneTheme.ink2)
                .textSelection(.enabled)
            if let accessCode {
                WarmPillBadge(
                    text: "访问码 \(accessCode)",
                    foreground: OnePaneTheme.gold,
                    background: OnePaneTheme.goldSoft
                )
            }
            WarmActionButton(title: "完成", role: .primary, minWidth: 96) {
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(24)
        .frame(width: 340)
        .preferredColorScheme(.dark)
    }

    private func makeQRCode() -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(value.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        let representation = NSCIImageRep(ciImage: scaled)
        let image = NSImage(size: representation.size)
        image.addRepresentation(representation)
        return image
    }
}

struct NoticeToast: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            Circle()
                .fill(OnePaneTheme.emerald)
                .frame(width: 7, height: 7)
            Text(text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(OnePaneTheme.ink1)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(OnePaneTheme.ink3)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            Capsule()
                .fill(Color(red: 0.14, green: 0.12, blue: 0.10).opacity(0.95))
        )
        .overlay {
            Capsule()
                .strokeBorder(OnePaneTheme.goldBorder, lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
    }
}
