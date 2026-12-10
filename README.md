<h1 align="center">一镜 · OnePane</h1>

<p align="center">
  <strong>一镜之内，桌面高频小事顺手搞定。</strong><br>
  macOS 原生轻量桌面工具箱：全局闪窗、截图与深色标注、滚动长截图、录屏、本地 OCR、图片压缩、取色、离线翻译、复制历史与局域网快传。
</p>

<p align="center">
  <a href="#下载安装">下载安装</a> ·
  <a href="#界面预览">界面预览</a> ·
  <a href="#核心功能">核心功能</a> ·
  <a href="#推荐单手快捷键">快捷键</a> ·
  <a href="#本地优先与隐私边界">隐私与边界</a> ·
  <a href="https://github.com/CrossLee/OnePane/releases">更新记录</a> ·
  <a href="https://github.com/CrossLee/OnePane/issues">问题反馈</a>
</p>

<p align="center">
  <img src="docs/assets/onepane-overview.png" alt="一镜 OnePane 2.0 主界面总览：暖咖深色 Bento 工作台、局域网快传状态与最近共享" width="940">
</p>

---

## 下载安装

| 平台 | 最新版本 | 安装包 | 状态 |
| :--- | :--- | :--- | :--- |
| **macOS 14+** · Apple Silicon / Intel | [v2.0.12](https://github.com/CrossLee/OnePane/releases/tag/v2.0.12) | **[下载 DMG](https://github.com/CrossLee/OnePane/releases/download/v2.0.12/OnePane-2.0.12-macos-universal2.dmg)** · [PKG](https://github.com/CrossLee/OnePane/releases/download/v2.0.12/OnePane-2.0.12-macos-universal2.pkg) · [ZIP](https://github.com/CrossLee/OnePane/releases/download/v2.0.12/OnePane-2.0.12-macos-universal2.zip) | Developer ID 签名 · Apple 公证 |
| **Windows 11** | — | — | **开发中** |

> 提示：GitHub Release 页面中的 `Source code` 是源码压缩包，不是安装包。macOS 正式安装包为 Universal 2 通用二进制，原生支持 Apple Silicon 与 Intel，无需 Rosetta。

---

## 界面预览

### 全局闪窗（`⌥ Space`）— 随呼随用，不拉起主界面
随时在任意应用或桌面空间上方浮出，智能识别剪贴板文字、链接、JSON、图片与文件，按 `Esc` 秒关并自动归还原应用焦点。

<p align="center">
  <img src="docs/assets/onepane-flash.png" alt="一镜 OnePane 全局闪窗：快速启动工具与智能剪贴板识别面板" width="700" loading="lazy">
</p>

### 深色截图编辑器 — 截完即复制，标注、识字、贴图一步到位
支持矩形/椭圆（描边与填充）、箭头、直线、画笔、荧光笔、马赛克/高斯模糊（框选与涂抹）、文字胶囊、自动递增序号、无损裁剪、Vision 本地 OCR 与置顶贴图（`S`），空闲时按 `Esc` 直接关闭。

<p align="center">
  <img src="docs/assets/onepane-editor.png" alt="一镜 OnePane 深色截图编辑器：完整顶栏标注工具与底部居中悬浮样式缩放栏" width="940" loading="lazy">
</p>

### 截录工作台 — 7 种截图模式 + 3 种录屏模式
按「屏幕截图」与「屏幕录屏」分区排布，支持双屏框选区域截图、滚动长截图与区域录屏。

<p align="center">
  <img src="docs/assets/onepane-capture.png" alt="一镜 OnePane 影像截录页：分类 Bento 卡片布局展示 7 种截图与 3 种录屏模式" width="940" loading="lazy">
</p>

### 局域网快传与共享日历 — 扫码即传，按天回溯
同一局域网下的手机或电脑打开浏览器即可收发文件、图片、文字与可点击链接，内置 26 周共享活跃日历热力图。

<p align="center">
  <img src="docs/assets/onepane-transfer.png" alt="一镜 OnePane 局域网快传页：访问码与二维码控制、26 周共享日历热力图与共享列表" width="940" loading="lazy">
</p>

---

## 核心功能

- **全局闪窗（`⌥ Space`）**：Spotlight 式悬浮命令面板，不拉起主界面、不切屏打断当前工作，支持剪贴板智能分类与快捷动作。
- **截图、滚动长截图与深色编辑器**：区域（`⌥ A`）、窗口（`⌥ W`）、滚动长截图（`⌥ S`）、全屏、延时、带壳与多窗口截图；长截图采用 1px 全范围内容行匹配，兼容深色页面、卡片分隔线、固定顶底栏与双屏框选。
- **屏幕录屏（`⌥ R` / `⌥ E`）**：录制当前屏幕、选定区域（支持双屏）或窗口，60 fps MP4 输出，按需保留系统声音与鼠标指针。
- **局域网快传与共享日历**：浏览器扫码收发文件、图片、文字与网页链接，支持自定义 6–24 位访问码与 26 周活跃日历筛选。
- **复制历史**：高性能按视口懒加载与缩略图缓存，支持关键词搜索、查看完整内容、再次复制、一键发往翻译或局域网共享。
- **图片压缩与屏幕取色（`⌥ C`）**：本地批量压缩 PNG / JPEG / HEIC / TIFF（支持 Finder「打开方式 → 一镜」自动压缩），实时 sRGB 吸色与 HEX / RGB / HSL 色板。
- **本机离线翻译与开发工具**：macOS 15+ Apple 系统本地双栏翻译、划词快译（`⌥ T`）与分页历史；内置 JSON 格式化、UTF-8 Base64 与批量 UUID 工具。
- **Mac 滚动方向分离与复制路径**：独立配置鼠标滚轮与触控板滚动方向；通过 Finder「服务」后台复制文件/文件夹路径。

---

## 推荐单手快捷键

支持 `⌥ + 单键` 快捷组合，可在「设置 → 快捷键」自由调整：

| 快捷键 | 功能 |
| :--- | :--- |
| `⌥ Space` | 呼出 / 关闭全局闪窗 |
| `⌥ \`` | 显示主界面 |
| `⌥ A` | 区域截图 |
| `⌥ W` | 窗口截图 |
| `⌥ S` | 滚动长截图 |
| `⌥ T` | 翻译当前选中文字 |
| `⌥ C` | 屏幕取色 |
| `⌥ R` | 录制选定区域 |
| `⌥ E` | 停止录屏 |

---

## 安装与初次使用（macOS）

1. 打开下载的 `.dmg` 文件，将 **一镜.app** 拖入「应用程序」文件夹。
2. 应用轻驻顶部菜单栏；主界面打开时自动在 Dock 显示图标方便 `⌘Tab` 切屏，关闭后自动退回菜单栏轻驻。
3. 权限均按需申请：
   - **屏幕录制权限**：用于截图、长截图、录屏与屏幕取色。
   - **辅助功能权限**：用于划词翻译读取选中文本、以及开启「鼠标/触控板滚动方向分离」。
   - **本地网络权限**：用于局域网快传服务。

> 系统要求：macOS 14 及以上（本机离线翻译需 macOS 15+）。从旧版升级时，原有用户配置、共享记录与复制历史目录（`~/Library/Application Support/CrossTool`）自动兼容保留。

---

## 本地优先与隐私边界

- **无账号、无云端上传**：截图、OCR、图片压缩、复制历史、开发工具与本地翻译均在本机完成（首次使用 Apple 翻译下载系统语言包除外）。
- **分享由你主动触发**：自动复制截图、OCR、录屏与翻译结果不会自动公开到局域网共享区。
- **仅限可信局域网**：快传服务不内置公网穿透，请勿将服务端口暴露到公网；访问码用于防止局域网内误访问，可随时重置或停止服务。

---

## 从源码构建（macOS）

需要 macOS 15+ 与 Xcode 26 及以上工具链（运行最低目标仍为 macOS 14）：

```bash
git clone https://github.com/CrossLee/OnePane.git
cd OnePane
swift test
./scripts/build-app.sh
```

正式签名与 Apple 公证打包（需配置 Developer ID 证书与 `notarytool` 钥匙串 profile）：

```bash
CROSSTOOL_NOTARY_PROFILE=<profile> ./scripts/build-release.sh
```

---

## 校验与反馈

- 每个 Release 均附带 `SHA256SUMS.txt`，可在下载目录运行 `shasum -a 256 -c SHA256SUMS.txt` 校验完整性。
- 欢迎在 [Issues](https://github.com/CrossLee/OnePane/issues) 反馈问题或建议（请附上 macOS 版本、芯片架构、应用版本及复现步骤）。

<p align="center"><sub>一镜 · OnePane — 本地优先的 macOS 桌面效率工具箱</sub></p>
