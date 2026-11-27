# DroidBridge

原生 macOS 的 Android 文件传输工具，使用 SwiftUI + AppKit 实现类似 Google Android File Transfer 的体验，同时支持：

- **文件传输 / MTP**：浏览、上传、下载、拖放与文件管理。
- **照片传输 / PTP**：自动识别相机模式；只读浏览、下载照片和视频。
- **图片缩略图**：图标视图直接显示照片缩略图。
- **多语言**：简体中文、繁体中文、英文、日文。

无需开启 USB 调试，也无需 root。

![文件浏览器](docs/screenshots/file-browser.png)

> 截图来自 Debug 演示模式或真机测试，界面可能随系统版本略有差异。

## 功能

- **自动检测设备**：识别 MTP 文件模式与 PTP 照片模式，插拔后自动重连。
- **紧凑等待页**：未连接设备时使用单列等待界面和窄窗口；连接成功后自动展开为完整文件管理界面，断开后再缩回。
- **存储浏览**：内部存储与 SD 卡，显示总容量、已用空间和可用空间。
- **列表 / 图标视图**：Finder 风格列表（表头排序）与图标网格一键切换，切换按钮使用 macOS 原生的视图图标；视图选择会自动记住。
- **图片缩略图**：图标视图优先读取设备端缩略图；设备未提供时，对 16 MB 以内的图片静默下载原图生成缩略图（每会话有限次），失败则保留类型图标。
- **双击查看**：双击图片、视频、PDF 或文档，下载到临时预览缓存后交给系统默认应用打开；再次双击复用缓存。
- **上传 / 下载**：MTP 支持文件与整个文件夹（递归）、进度、取消；PTP 支持浏览、下载和拖出。
- **拖放**：从 Finder 拖入文件列表即可上传（仅 MTP）；从列表或图标视图拖到 Finder 下载单个文件。
- **文件管理**：MTP 下支持新建文件夹、重命名、递归删除。
- **传输队列**：串行执行，显示进度、取消、失败状态与历史记录。
- **连接管理**：设备断开后回到等待页并继续扫描；8 秒心跳检测掉线。
- **系统冲突处理**：检测 Android File Transfer 后台 Agent 与 macOS 相机服务（`ptpcamerad`），支持自动或一键退出后重连。
- **多语言界面**：简体中文、繁体中文、英文、日文，跟随 macOS 系统语言。
- **原生体验**：深色模式、系统菜单、键盘快捷键、自绘 AppIcon、SwiftUI + AppKit 双视图。

## 界面预览

照片传输模式（真机 MEIZU 18）：

![照片传输模式](docs/screenshots/photo-mode.png)

图标视图：

![图标视图](docs/screenshots/file-grid.png)

等待连接页：

![无设备引导页](docs/screenshots/no-device.png)

传输队列：

![传输队列](docs/screenshots/transfers.png)

## 系统要求

| 项目 | 要求 |
| --- | --- |
| Mac | Apple Silicon（arm64） |
| macOS | 26.0 及以上 |
| 构建工具 | Xcode 27+（工程使用新的 `.xcproj` 工程格式） |
| 手机 | Android，支持 MTP 或 PTP，使用可传输数据的 USB 线 |

不包含：Intel Mac、无线传输、iCloud、内置媒体播放器、图库管理或图片编辑。受 Android 系统限制，未 root 的手机上部分目录（如 `Android/data`）可能不可见。

## 构建

### Xcode

1. 用 Xcode 27 打开 `DroidBridge.xcodeproj`。
2. 选择 `DroidBridge` scheme 与 `My Mac`，按 `⌘R` 运行。
3. 工程已配置 ad-hoc 签名（`CODE_SIGN_IDENTITY = "-"`，不使用开发者证书），本地运行无需账号。正式分发需要自行设置 Team、Developer ID 签名并公证。

### 命令行

```bash
./scripts/build.sh            # Release 构建，产物：dist/DroidBridge.app
./scripts/build.sh Debug      # Debug 构建
open dist/DroidBridge.app
```

`Vendor/` 中已经包含 arm64 的 libmtp / libusb 静态库，构建不需要 Homebrew、autotools 或网络。

## 连接手机

1. 使用支持数据传输的 USB 线连接手机与 Mac（仅充电线不行）。
2. 解锁手机，从顶部下拉通知栏，点击 USB 选项：
   - 选择 **文件传输 / MTP**（不同厂商可能显示为“传输文件”“媒体设备”“连接为媒体设备”等）。
   - 或选择 **照片传输 / PTP**，进入只读照片模式。
3. 如果出现 macOS 的配件访问提示，请允许。
4. DroidBridge 会在约 2.5 秒内自动检测到设备。

无需开启 USB 调试。

### 照片传输（PTP）模式

- macOS 会为 PTP 设备启动系统相机守护进程 `ptpcamerad` 并占用 USB 接口。DroidBridge 检测到 PTP 设备后会自动退出该进程（SIGKILL）并取得独占访问；launchd 可能重新启动它，但接口此时已由 DroidBridge 持有。
- 如果同时打开了 **“图像捕捉”或“照片”应用**，它们可能重新占用设备。请关闭这些应用后重试；必要时可重新插拔手机。
- 照片模式为**只读**：支持浏览、搜索、下载和拖出；不支持上传、新建文件夹、重命名或删除。
- 为减少干扰，照片模式会隐藏名称以 `.` 开头的缓存/缩略图项；下载整个文件夹时也会跳过这些项。
- 退出 DroidBridge 后，系统相机服务会按需恢复，不影响“图像捕捉”或“照片”的正常使用。

### 与 Android File Transfer 冲突

Google 的 Android File Transfer 会随登录启动一个后台 Agent，手机连接时可能抢占 MTP 接口。DroidBridge 会检测到它，并在界面上提供“退出 Android File Transfer 并连接”按钮；也可以手动在活动监视器中退出 `Android File Transfer` 或 `Android File Transfer Agent`。

如需永久避免抢占，可在“系统设置 → 通用 → 登录项”中移除 Android File Transfer 的相关项，或卸载该应用。

## 使用

- 工具栏：上传、下载、新建文件夹、删除、列表 / 图标视图切换、更多（排序方式 / 重命名 / 全选 / 刷新）。照片模式下只显示下载、视图切换、更多与搜索。
- 双击文件夹进入；双击文件用默认应用打开（首次会先下载到临时预览缓存）。列表和图标视图都支持 `Return`、`⌘↓` 打开所选项目；`⌘↑` 返回上一级；`⌘R` 刷新。
- 预览缓存位于系统临时目录的 `DroidBridgePreviews/`，启动时清理超过 24 小时的旧缓存；PTP 只读模式下同样可用。
- 快捷键：`⇧⌘U` 上传、`⇧⌘D` 下载所选、`⇧⌘N` 新建文件夹、`⌘⌫` 删除；照片模式下上传/新建/删除快捷键不可用。
- **拖入上传**：把 Finder 中的文件或文件夹拖到**文件列表**即可，支持表格、图标网格及其下方空白区域；侧栏不接收文件拖放，避免误投。MTP 与 PTP 的差异见上，PTP 只读模式会拒绝上传。
- **拖出下载**：把文件从列表或图标视图拖到 Finder；目前支持单个文件，文件夹请使用“下载”按钮。
- 下载多个项目或文件夹时会选择保存目录，并自动避开重名；单个文件使用系统保存面板，可确认覆盖。
- 删除文件夹会**递归删除**其中的所有内容，且不可撤销。

## 多语言

已支持四套界面：

- 简体中文
- 繁体中文
- English
- 日本語

应用默认跟随 macOS 系统语言。也可以按 App 单独指定语言：

**系统设置 → 通用 → 语言与区域 → 应用程序 → 添加 DroidBridge → 选择语言**

修改后重新启动应用生效。当前没有 App 内语言切换器。

本地化覆盖菜单、工具栏、侧栏、列表/图标视图、右键菜单、弹窗、错误提示、传输状态、照片模式提示、等待页和格式字符串。翻译资源位于 `DroidBridge/Resources/Localizable.xcstrings`。

## 故障排查

- **一直显示未检测到设备**：检查线缆和 USB 端口；解锁手机并在通知栏切换到“文件传输 / MTP”或“照片传输 / PTP”；尝试重新插拔；确认 Android File Transfer 已退出。部分手机需要在开发者选项里把“默认 USB 配置”设为“文件传输”。
- **无法打开设备 / 被占用**：MTP 下通常是 Android File Transfer 的后台 Agent 已打开会话；退出它后点击“重新扫描”。照片传输下 DroidBridge 会自动退出 `ptpcamerad`；如果仍被占用，请关闭“图像捕捉/照片”应用，必要时注销/重启系统相机服务。MTP/PTP 设备同一时间只能被一个进程打开，请确认没有同时运行多个 DroidBridge 实例（例如 Xcode 的 Debug 实例与 dist 里的 Release 实例）。
- **拖入文件没有上传**：确认手机处于“文件传输 / MTP”模式；PTP 照片模式是只读的。把文件拖到**文件列表区域**（表格、网格或下方空白处），不要拖到侧栏、工具栏或传输弹层。若已有传输任务，可打开右下角“传输”弹层查看失败原因。
- **能连接但看不到文件**：部分厂商在锁屏时隐藏存储；保持解锁后重试。部分目录（如 `Android/data`）受 Android 系统保护，MTP 无法访问。照片模式只会显示 PTP 接口暴露的照片/媒体目录。
- **传输失败**：保持手机解锁；避免使用 USB Hub；部分设备/文件系统不支持大于 4GB 的单个文件；失败后重新插拔设备再试。
- **查看详细日志**：

  ```bash
  DROIDBRIDGE_MTP_DEBUG=1 ./dist/DroidBridge.app/Contents/MacOS/DroidBridge
  ```

  从终端直接运行可执行文件即可看到 libmtp 调试输出。

- **App 被 Gatekeeper 拦截**：本工程默认 ad-hoc 签名，仅适合本机使用；分发到其他 Mac 需要 Developer ID 签名和公证。

## 开发与架构

```
DroidBridge/
├── DroidBridgeApp.swift          # App / Window / 环境对象
├── AppCommands.swift             # 菜单与快捷键
├── AppDelegate.swift
├── DroidBridge-Bridging-Header.h # 引入 libmtp.h + PTPFallback.h
├── MTP/
│   ├── MTPModels.swift           # 值类型：设备、存储、文件、错误
│   ├── MTPBackend.swift          # 后端协议（含 isPhotoMode / thumbnail）
│   ├── MTPConnection.swift       # libmtp 封装（单串行队列）
│   ├── PTPFallback.h / .c        # 用 libusb 发现 libmtp 忽略的 PTP 设备
│   ├── ProgressTracker.swift     # C 进度回调 → Swift / 取消
│   └── DemoBackend.swift         # DEBUG 演示后端
├── Services/
│   ├── DeviceManager.swift       # 检测、连接、心跳、设备状态
│   ├── FileBrowserModel.swift    # 导航、排序、选择、增删改、照片模式过滤
│   ├── TransferCenter.swift      # 串行传输队列、文件夹递归、双击预览缓存
│   ├── ThumbnailStore.swift      # 图片缩略图：去重、限流、缓存与回退下载
│   ├── AndroidFileTransferHelper.swift
│   └── SystemCameraHelper.swift  # ptpcamerad / PTPCamera 冲突处理
├── Views/
│   ├── ContentView.swift
│   ├── DeviceWorkspaceView.swift
│   ├── SidebarView.swift         # 设备卡片、存储选择
│   ├── FileBrowserView.swift     # 工具栏、列表 / 图标切换、弹窗
│   ├── FileTableView.swift       # AppKit NSTableView + 拖放 + Promise
│   ├── FileGridView.swift        # AppKit NSCollectionView 图标视图
│   ├── FileDropScrollView.swift  # 文件列表整块拖入上传
│   ├── BreadcrumbBar.swift
│   ├── TransfersView.swift       # 状态栏与传输弹窗
│   ├── NoDeviceView.swift
│   ├── ErrorBannerView.swift
│   └── SpinningIndicator.swift   # 纯 SwiftUI 加载指示器
├── Utilities/
│   ├── Localization.swift        # L(...) 本地化辅助
│   ├── FileIconProvider.swift
│   ├── Formatters.swift
│   └── WindowSizingController.swift # 等待页窄窗口 / 连接后展开
├── Resources/
│   ├── Localizable.xcstrings     # 四语言字符串目录
│   ├── Licenses/
│   └── THIRD_PARTY_NOTICES.txt
└── Vendor/                       # arm64 libmtp / libusb 静态库与许可证
```

技术要点：

- **libmtp 调用串行化**：`MTPConnection` 使用专用串行队列，所有 C API 调用按顺序执行；UI 状态回到主线程更新。
- **设备检测**：无设备时每 2.5 秒调用 `LIBMTP_Detect_Raw_Devices`；连接后每 8 秒拉取存储信息作为心跳。
- **PTP 模式发现**：libmtp 默认不枚举通用 PTP 相机；`PTPFallback.c` 用 libusb 查找 Still Image 接口（class 6 / subclass 1 / protocol 1），构造 raw device 后由 libmtp 的 PTP 层完成会话、列举和下载。
- **系统相机服务**：PTP 下 `ptpcamerad` 会抢占接口，DroidBridge 在检出 PTP 设备后自动终止它，并以 30ms 间隔重试打开，避免 launchd 重新拉起后失去窗口期。
- **根目录约定**：MTP/PTP 列目录使用 `LIBMTP_FILES_AND_FOLDERS_ROOT (0xFFFFFFFF)`；MTP 上传到根目录使用 parent id `0`（libmtp 文档约定）。
- **列表 / 图标视图**：`NSTableView` 与 `NSCollectionView` 共享 `FileBrowserModel` 的排序、选择与文件操作；视图选择通过 `@AppStorage` 持久化。
- **双击预览**：`TransferCenter.preview` 将远程文件下载到 `DroidBridgePreviews/<会话>/<文件标识>/`，修正权限后用 `NSWorkspace` 打开；再次双击命中缓存，启动时清理超过 24 小时的缓存。
- **图片缩略图**：`MTPConnection.thumbnail` 调用 `LIBMTP_Get_Thumbnail`；`ThumbnailStore` 负责去重、60ms 防抖、最多 2 个并发请求、最多 240 张内存缓存（最长边 160px）；设备没有缩略图时，对 16MB 以内图片下载原图生成缩略图，每会话最多 12 次。
- **拖入上传**：表格/网格及其 `NSScrollView` 接收 `.fileURL` 拖放；侧栏不接收。重叠的 AppKit/SwiftUI 回调通过 `FileBrowserModel` 的签名去重，保证一次拖放只上传一次。
- **文件拖出**：`NSTableView` / `NSCollectionView` 的 pasteboard writer 返回 `NSFilePromiseProvider`（通过 `userInfo` 关联下载项，避免 Swift 子类初始化陷阱）。
- **自适应窗口**：等待页约 420pt；连接后默认展开到约 980pt，并记住用户曾经使用的更宽尺寸。所有 `NSWindow` 尺寸修改都延迟到主线程下一轮执行，避免在 SwiftUI 布局中重入 `NSHostingView`。
- **本地化**：`Localizable.xcstrings` 以简体中文为源语言，提供 `en`、`ja`、`zh-Hans`、`zh-Hant` 四套 `.lproj`；SwiftUI 自动本地化与 `L(...)` 辅助共用同一套 key。
- **App Sandbox 关闭**：MTP/PTP 需要直接通过 IOKit / libusb 访问 USB 设备，因此关闭沙盒；开启 Hardened Runtime，使用 ad-hoc 签名。
- **照片模式只读**：PTP 会话不提供可靠的文件创建/重命名/删除语义，UI 与模型层都禁用这些操作。

### 演示模式（无需手机）

```bash
./scripts/run-demo.sh
```

该脚本会构建 Debug 版本、替换 `dist/DroidBridge.app` 并启动演示模式。演示结束后，重新执行 `./scripts/build.sh` 可以恢复 Release 产物。

Demo 数据完全在内存中，Release 构建不包含演示后端。额外调试开关：

- `DROIDBRIDGE_DEMO_AUTOTRANSFER=1`（仅 Debug）：启动后自动通过真实传输队列下载一个演示文件，再上传一个临时文件，用于冒烟测试。
- `DROIDBRIDGE_MTP_DEBUG=1`：打开 libmtp 详细日志（Debug / Release 均可用）。

## 已知限制

- 仅支持单台设备；传输任务串行执行，大文件传输期间浏览操作会排队。
- 照片传输模式为只读，且会主动退出 macOS 的 `ptpcamerad` 以取得接口；如果正在用“图像捕捉/照片”导入同一设备，请先关闭它们。
- 图片缩略图依赖设备支持；设备未提供且回退受限（单张不超过 16 MB、每会话最多 12 次）时显示类型图标。视频、PDF 等目前仍使用类型图标。
- 拖出仅支持文件；文件夹请使用“下载”按钮。
- 拖入上传仅限文件列表区域，侧栏、工具栏不接受文件拖放。
- 双击查看会先把整个文件下载到临时缓存，再交给默认应用；大视频/大文件在打开前需要等待下载完成，不支持边下边播。内置界面不提供 Quick Look 面板或播放器。
- 不同手机厂商的 MTP/PTP 固件差异较大，个别设备可能不支持重命名、递归删除或大文件传输。
- 目标平台为 arm64 + macOS 26+；暂未提供 Universal Binary。
- 界面支持简体中文、繁体中文、英文、日文，默认跟随 macOS 语言；系统标准菜单同样跟随系统语言。

## 第三方库与许可

本工程静态链接了以下 LGPL-2.1 库（见 `Vendor/`）：

- [libmtp](https://github.com/libmtp/libmtp) 1.1.23
- [libusb](https://libusb.info/) 1.0.30

许可证原文位于 `Vendor/`，并随 App 一起打包在 `Contents/Resources/`：

- `Vendor/LICENSE-libmtp.txt`
- `Vendor/LICENSE-libusb.txt`

静态链接 LGPL 库时，若分发本应用，需要遵守 LGPL 关于重新链接的要求（例如同时提供目标文件或改用动态链接）。本仓库的构建产物仅用于本机测试/个人使用。应用自身源码未声明开源许可证，如需发布请自行选择并补充许可证。

## 验证状态

已在 macOS 26.7 + Xcode 27 环境下完成 Debug / Release 构建，并在 **MEIZU 18** 真机上验证了：

- MTP 模式：设备识别、存储与文件列表浏览。
- 照片传输（PTP）模式：自动识别、自动退出 `ptpcamerad`、存储/目录列举；用 libmtp 实际下载多张 JPEG 并校验大小。
- 照片模式 UI：自动连接、只读工具栏、隐藏缓存项、状态栏/侧栏提示。
- 等待连接页：单列纵向布局；等待窗口收窄到约 420pt，连接成功后自动展开，断开后缩回。
- 侧栏：设备卡片与存储选中行使用一致的左右边距和内边距。
- 图标视图：列表/图标切换持久化、图标网格布局、两行文件名、文件大小。
- 图片缩略图：真机 PTP 下直接读取设备缩略图；对 3 张没有设备缩略图的 JPEG 自动回退下载原图生成缩略图。MTP 的 `DCIM/Camera` 下同样验证成功。
- 双击预览：真机 PTP 下下载到 `DroidBridgePreviews`，修正权限后由“预览”应用打开；缓存命中不重复下载。
- 本地化：英文、日文、繁体中文、简体中文四套界面在 Demo 中检查；菜单、列标题、弹窗、错误提示和格式字符串已接入本地化表。
- 拖入上传：Demo 中通过模拟 Finder 文件拖放验证，文件成功出现在当前文件夹；新增文件列表整块拖放目标。
- 布局/稳定性：修复了 SwiftUI 刷新指示器引发的 AppKit 尺寸警告，并将窗口尺寸修改移到主线程下一轮执行。

以下路径尚未端到端验证，使用前请留意：

- Finder 拖放的拖出（文件 Promise；PTP 拖出）
- 真机 MTP 的拖入上传（Demo 已验证，真机完整流程仍建议先测试小文件）
- 表头点击排序、搜索过滤
- 文件夹递归上传/下载在真实设备上的完整流程
- MTP 模式的新建/重命名/删除/上传
- 双击预览视频、PDF、Office 文档的实际默认应用兼容性
- 其他 Android 厂商的 MTP/PTP 兼容性

如果遇到问题，可附 `DROIDBRIDGE_MTP_DEBUG=1` 的日志反馈。

## 免责声明

文件删除是永久操作，传输与删除行为最终取决于手机固件。照片模式会主动结束系统相机守护进程以取得设备访问权。使用本工具造成的任何数据丢失、导入中断或设备问题，需自行承担风险；重要数据请先备份。
