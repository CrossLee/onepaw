import AppKit
import CrossToolCore
import SwiftUI

struct MacScrollSettingsPage: View {
    @ObservedObject var model: MacScrollSettingsModel

    var body: some View {
        Form {
            Section("滚动方向") {
                Toggle("分别设置鼠标和触控板", isOn: Binding(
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
                Text("自然滚动像用手拖动内容；传统滚动方向相反。普通 USB 和蓝牙滚轮鼠标共用「鼠标滚轮」设置。带触控滚动的鼠标可能与触控板同组；无法辨认来源时保持系统方向。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section("生效状态") {
                LabeledContent("当前状态", value: statusTitle)
                Text("只在一爪运行时调整滚动事件，不改动 macOS 的滚动设置。关闭此开关或退出一爪后恢复系统方向。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                permissionControls
            }
        }
        .formStyle(.grouped)
        .pickerStyle(.menu)
        .padding(24)
        .onAppear { model.refresh() }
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
        case .permissionRequired: return "等待辅助功能授权"
        case .active: return "已启用"
        case .unavailable: return "暂不可用"
        }
    }

    @ViewBuilder
    private var permissionControls: some View {
        switch model.status {
        case .permissionRequired:
            Text("一爪需要辅助功能权限才能在其他 App 中调整滚动方向。请在「系统设置 → 隐私与安全性 → 辅助功能」（部分版本称「设备控制与数据访问」）中允许一爪，然后回到本页。")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Button("请求授权") { model.requestPermission() }
                Button("打开辅助功能设置", action: openAccessibilitySettings)
                Button("重新检查") { model.refresh() }
            }
        case .unavailable:
            Text("目前无法启用滚动调整，滚动方向仍由系统控制。请重试。")
                .font(.callout)
                .foregroundStyle(.secondary)
            Button("重试") { model.refresh() }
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
