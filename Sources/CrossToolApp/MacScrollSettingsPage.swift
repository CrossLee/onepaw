import AppKit
import CrossToolCore
import SwiftUI

struct MacScrollSettingsSection: View {
    @ObservedObject var model: MacScrollSettingsModel

    var body: some View {
        Section("鼠标与触控板滚动") {
            Toggle("分别设置鼠标和触控板方向", isOn: Binding(
                get: { model.isEnabled },
                set: { model.setEnabled($0) }
            ))
            Picker("鼠标滚轮", selection: Binding(
                get: { model.mouseDirection },
                set: { model.setMouseDirection($0) }
            )) {
                directionOptions
            }
            Picker("触控板", selection: Binding(
                get: { model.trackpadDirection },
                set: { model.setTrackpadDirection($0) }
            )) {
                directionOptions
            }
            LabeledContent("状态") {
                HStack(spacing: 8) {
                    if model.status == .permissionRequired {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(statusTitle)
                        .foregroundStyle(statusColor)
                }
            }
            permissionControls
        }
        .onAppear { model.refresh() }
        .task(id: model.status == .permissionRequired) {
            guard model.status == .permissionRequired else { return }
            // Accessibility permission takes effect dynamically without restarting the app.
            while !Task.isCancelled && model.status == .permissionRequired {
                do {
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                model.refresh()
            }
        }
    }

    private var directionOptions: some View {
        ForEach(MacScrollDirection.allCases, id: \.self) { direction in
            Text(direction.title).tag(direction)
        }
    }

    private var statusTitle: String {
        switch model.status {
        case .disabled: return "已关闭"
        case .followsSystem: return "跟随系统"
        case .permissionRequired: return "等待辅助功能授权（自动检测中）"
        case .active: return "已启用"
        case .unavailable: return "暂不可用"
        }
    }

    private var statusColor: Color {
        switch model.status {
        case .active: return OnePaneTheme.emerald
        case .permissionRequired: return OnePaneTheme.amber
        case .unavailable: return OnePaneTheme.danger
        case .disabled, .followsSystem: return .secondary
        }
    }

    @ViewBuilder
    private var permissionControls: some View {
        switch model.status {
        case .permissionRequired:
            VStack(alignment: .leading, spacing: 10) {
                WarmDraggableAppBundleBar(hint: "拖入「辅助功能」列表，勾选后免重启自动生效")
                HStack(spacing: 8) {
                    WarmActionButton(title: "请求授权", role: .primary, compact: true) {
                        model.requestPermission()
                    }
                    WarmActionButton(title: "打开辅助功能设置", systemImage: "gearshape", role: .secondary, compact: true) {
                        openAccessibilitySettings()
                    }
                    WarmActionButton(title: "立即检查", role: .ghost, compact: true) {
                        model.refresh()
                    }
                }
            }
            .padding(.vertical, 4)
        case .unavailable:
            HStack(spacing: 8) {
                Text("目前无法启用滚动调整，请重试。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                WarmActionButton(title: "重试", role: .secondary, compact: true) {
                    model.refresh()
                }
            }
        case .disabled, .followsSystem, .active:
            EmptyView()
        }
    }

    private func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}

struct MacScrollSettingsPage: View {
    @ObservedObject var model: MacScrollSettingsModel

    var body: some View {
        Form {
            MacScrollSettingsSection(model: model)
        }
        .formStyle(.grouped)
        .pickerStyle(.menu)
        .padding(24)
    }
}
