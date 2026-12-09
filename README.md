<h1 align="center">一镜 · OnePane</h1>

<p align="center">
  <strong>一镜之内，桌面高频小事顺手搞定。</strong><br>
  macOS 原生轻量桌面工具箱：全局闪窗、截图与深色标注、滚动长截图、录屏、本地 OCR、图片压缩、取色、离线翻译、复制历史与局域网快传。
</p>

<p align="center">
  <a href="#下载安装">下载安装</a> ·
  <a href="#核心功能">核心功能</a> ·
  <a href="#推荐单手快捷键">快捷键</a> ·
  <a href="#本地优先与隐私边界">隐私与边界</a> ·
  <a href="https://github.com/CrossLee/onepaw/releases">更新记录</a> ·
  <a href="https://github.com/CrossLee/onepaw/issues">问题反馈</a>
</p>

---

## 下载安装

| 平台 | 最新版本 | 安装包 | 状态 |
| :--- | :--- | :--- | :--- |
| **macOS 14+** · Apple Silicon / Intel | [v2.0.7](https://github.com/CrossLee/onepaw/releases/tag/v2.0.7) | **[下载 DMG](https://github.com/CrossLee/onepaw/releases/download/v2.0.7/OnePane-2.0.7-macos-universal2.dmg)** · [PKG](https://github.com/CrossLee/onepaw/releases/download/v2.0.7/OnePane-2.0.7-macos-universal2.pkg) · [ZIP](https://github.com/CrossLee/onepaw/releases/download/v2.0.7/OnePane-2.0.7-macos-universal2.zip) | Developer ID 签名 · Apple 公证 |
| **Windows 11** | — | — | **开发中** |

> 提示：GitHub Release 页面中的 `Source code` 是源码压缩包，不是安装包。macOS 正式安装包为 Universal 2 通用二进制，原生支持 Apple Silicon 与 Intel，无需 Rosetta。

---

## 核心功能

### 1. 全局闪窗（`⌥ Space`）
- 随时在任意应用与桌面空间上方浮出命令面板，**不拉起主界面、不切屏打断当前工作**。
- 智能识别剪贴板内容（文本、链接、JSON、图片、文件），支持即时内联动作、快速启动工具与 `Esc` 秒关归还焦点。

### 2. 截图、滚动长截图与深色编辑器
- **7 种截图模式**：区域截图（`⌥ A`）、窗口截图（`⌥ W`）、滚动长截图（`⌥ S`）、全屏截图、延时全屏、带壳截图与多窗口截图；双屏环境下主屏与外接副屏均可直接框选。
- **高精度滚动长截图**：1px 全范围内容行匹配，兼容卡片分隔线、深色留白界面、固定顶底栏与滚动条，支持自动连续采集拼接。
- **现代深色截图编辑器**：截图完成自动复制原图到剪贴板，编辑界面按 Retina 像素自适应展示并支持缩放；内置矩形/椭圆（描边与填充）、直线、箭头、画笔、荧光笔、马赛克与高斯模糊（框选/涂抹）、文字胶囊、自动递增序号、无损可撤销裁剪、本机 Vision OCR 识字、一键贴图置顶（`S`）以及 `Esc` 直接关闭。

### 3. 屏幕录屏（`⌥ R` / `⌥ E`）
- 支持录制当前屏幕、跨屏框选区域或单个窗口，60 fps MP4 输出，按需采集系统声音与鼠标指针。
- 录制期间菜单栏显示状态提示并提供悬浮停止入口与全局停止快捷键，完成后自动保存至本机录屏目录并可一键分享。

### 4. 局域网快传与共享日历
- 本机启动轻量局域网 HTTP 服务，同一网络下的手机/电脑用浏览器扫码或打开链接即可查看、下载、上传文件、图片、文字与可点击网页链接，无需安装客户端。
- 内置 **26 周共享日历热力图**，按日期快速回溯历史共享记录；支持自定义 6–24 位访问码，更换访问码后旧链接立即失效。

### 5. 复制历史
- 自动在本地记录最近复制的文字与图片（可配保留条数），采用按视口懒加载与缩略图缓存，支持关键词检索、查看完整内容、再次复制、一键发往翻译或局域网共享。

### 6. 图片压缩与屏幕取色（`⌥ C`）
- **批量图片压缩**：本地处理 PNG / JPEG / HEIC / TIFF，支持目标体积与尺寸限制，不覆盖原文件；支持从 Finder「打开方式 → 一镜」直接自动压缩并定位结果。
- **屏幕取色**：实时吸取 sRGB 颜色并自动复制，支持 HEX / RGB / HSL 切换与最近颜色色板。

### 7. 本机离线翻译与开发工具
- **本机翻译（`⌥ T`）**：基于 macOS 15+ Apple 系统本地翻译能力，提供双栏翻译、全局划词快译与分页翻译历史。
- **开发工具**：本地完成严格 JSON 格式化、UTF-8 Base64 编解码与批量 UUID 生成。
- **Mac 滚动方向分离**：在设置中为鼠标滚轮与触控板分别配置自然/传统滚动方向（退出应用自动恢复系统设置）。
- **Finder 复制路径**：通过 macOS「服务」菜单在后台复制选中文件/文件夹路径，不弹出主窗口。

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
2. 首次启动后应用轻驻顶部菜单栏；需要主界面时可从菜单栏图标或快捷键打开（主界面打开时会在 Dock 显示图标方便 `⌘Tab` 切屏，关闭后自动退回菜单栏）。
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
git clone https://github.com/CrossLee/onepaw.git
cd onepaw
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
- 欢迎在 [Issues](https://github.com/CrossLee/onepaw/issues) 反馈问题或建议（请附上 macOS 版本、芯片架构、应用版本及复现步骤）。

<p align="center"><sub>一镜 · OnePane — 本地优先的 macOS 桌面效率工具箱</sub></p>
