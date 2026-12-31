# 豆键 · For Agents

[仓库入口](../AGENTS.md) · [用户指南](../DOCS.md) · [设备证据](Devices.md) · [上游与许可](../NOTICE.md)

用户要安装或恢复听写时，从下面的排查步骤开始。要修改行为时，先看[代码与数据流](#代码与数据流)，再按问题[选择测试](#按任务选择测试)。

## 安装与排障

### 先确认用户用的是哪一份

从项目根目录执行。以下命令只读，不会启动豆键、申请权限或改变音频路由。

```sh
git status --short --branch
git log -1 --oneline
sw_vers -productVersion
uname -m
xcrun swiftc --version
xcrun --sdk macosx --show-sdk-version
for app in Resources build/Products.noindex/DouKey.app/Contents /Applications/DouKey.app/Contents /Applications/PressMic.app/Contents; do
    if [ -f "$app/Info.plist" ]; then
        printf '%s  ' "$app"
        plutil -extract CFBundleShortVersionString raw "$app/Info.plist"
    fi
done
pgrep -x 'DouKey|PressMic' | while read -r pid; do ps -p "$pid" -o comm=; done
```

依次核对源码、构建产物、已安装应用和运行路径。进程没有输出时，当前未找到名为 `DouKey` 或 `PressMic` 的进程。同一版本号可对应不同构建。旧进程仍在运行时，先确认实际启动的副本，再判断修复是否生效。解压的源码 ZIP 可能没有 `.git`，仍可构建。

从 PressMic 升级时保留 `local.pressmic`、驱动标识和 `PressMicInput.driver` 路径，避免生成第二套偏好设置或虚拟设备。应用显示名为「豆键」，可执行文件名为 `DouKey`。

### 选择连接方式

| 用户手里的设备 | 豆键模式 | 豆包读取的音源 | 豆键需要的权限 |
| --- | --- | --- | --- |
| 一套 USB 接收器 | USB 直连豆包 `.usbDirect` | 接收器的实际名称 | 输入监控、辅助功能 |
| 蓝牙直连 Mic Mini 或 Mini 2 | 仅蓝牙 `.bluetooth` | 豆键听写麦克风 | 蓝牙、辅助功能 |
| 蓝牙和 USB 交替使用 | 蓝牙优先 `.automatic` | 豆键听写麦克风 | 按实际使用的链路授权 |
| USB 声音经虚拟输入转发 | USB 转接至虚拟麦克风 `.usb` | 豆键听写麦克风 | 输入监控、麦克风、辅助功能 |

- 有接收器时优先试 USB 直连。豆包自行申请麦克风权限。其他三种模式需要配套虚拟输入，安装步骤见[用户指南](../DOCS.md#安装虚拟麦克风)。
- 用户要求安装时，从 `Resources/Info.plist` 读取应用版本传给 `Deploy`。驱动版本另见 `Driver/Info.plist` 和 `VM_DRIVER_VERSION`，两者应一致。安装器会写入 `/Applications` 和系统 HAL 目录并请求管理员授权。
- 怀疑已装驱动未加载时，可运行下方只读检查。它核对 Core Audio 当前加载的版本和接口，不启动音频流。退出码 `2` 表示没有找到唯一的虚拟输入，`3` 表示已加载版本与预期不符。磁盘上有驱动时仍可能需要重启 Mac 才能加载。

```sh
swift Scripts/inspect-input.swift "$(plutil -extract CFBundleShortVersionString raw Driver/Info.plist)"
```

### 找到第一处失败

按[用户的实际操作](../DOCS.md#权限与首次听写)依次检查。涉及真实输入时，用空白文稿，保持双击发送关闭。

| 观察 | 下一步 |
| --- | --- |
| 键盘右 Option 无法唤起听写 | 检查光标和豆包的「免按模式」。两边默认都是右 Option。 |
| 能唤起听写但没有文字 | 核对豆包里实际选的麦克风、静音和权限。主窗口的「在豆包中选择」是选项提示，无法证明豆包已选中它。 |
| 键盘能出字，试按收不到实体键 | 确认按的是发射器配对键。USB 查输入监控、接收器模式和接口匹配。蓝牙查型号、配对状态和通话音频占用。 |
| 试按显示「实体键 · 单击 · 听写」，正常使用不触发 | 点「完成」退出试按，关闭菜单栏弹窗，结束快捷键录入。检查辅助功能、音频就绪状态和输入焦点。 |
| 重连后重复触发或误发回车 | 记录当时的连接方式、切换顺序和连击设置。优先用离线测试复现，检查旧手势是否跨越断线或焦点变化。 |

「更多设置 → 复制诊断信息」由 `Hub.diagnosticSummary` 生成。USB 行里，「已找到音源」表示识别到候选输入，「HID 已匹配」表示找到了按键接口，「已收到实体按键」表示本次连接收到过按下事件。确认出字仍需在文稿中完整听写。屏幕模拟按键、测试夹具和前身版本的结果都不能代替本版实测。

## 代码与数据流

### 从症状找到入口

| 修改范围 | 先读这些文件 | 关键行为 |
| --- | --- | --- |
| 启动、菜单、窗口、豆包设置 | [App.swift](../Sources/MenuApp/App.swift) · [Panel.swift](../Sources/MenuApp/Panel.swift) · [SettingsView.swift](../Sources/MenuApp/SettingsView.swift) | 打开豆包设置成功后收起自己的窗口。避免延迟激活抢回焦点。外部切换窗口时保留试按隔离。 |
| 连接选择与生命周期 | [Hub.swift](../Sources/MenuApp/Hub.swift) · [WakePlan.swift](../Sources/MenuApp/WakePlan.swift) | `refresh()` 更新设备和权限，`sync()` 选择按键来源，`updateStream()` 决定音频转发。 |
| 型号与蓝牙协议 | [Microphone.swift](../Sources/RemoteCore/Microphone.swift) · [MiniName.swift](../Sources/RemoteCore/MiniName.swift) · [Bluetooth.swift](../Sources/MenuApp/Bluetooth.swift) · [Radio.swift](../Sources/RemoteCore/Radio.swift) | 区分型号名称、串口服务和有效报告。Mic Mini 2 与 Mic 2 是不同设备。 |
| USB 接收器 | [USB.swift](../Sources/MenuApp/USB.swift) · [ReceiverAudio.swift](../Sources/MenuApp/ReceiverAudio.swift) | 区分 HID 按键和物理音源。候选不唯一时停止匹配，不能按产品 ID 猜发射器型号。 |
| 手势与快捷键 | [Gestures.swift](../Sources/RemoteCore/Gestures.swift) · [Interaction.swift](../Sources/MenuApp/Interaction.swift) · [Shortcut.swift](../Sources/RemoteCore/Shortcut.swift) · [Keyboard.swift](../Sources/MenuApp/Keyboard.swift) | 按下时记住焦点，发送前复核。试按、菜单展开或录入快捷键时禁止发送。 |
| 音源与默认设备 | [AudioRoutes.swift](../Sources/MenuApp/AudioRoutes.swift) · [InputComponent.swift](../Sources/MenuApp/InputComponent.swift) · [InputPriority.swift](../Sources/MenuApp/InputPriority.swift) | 区分已安装、已加载、可写和有客户端读取。只有用户开启优先策略时才调整系统默认设备。 |
| 音频处理与虚拟输入 | [StreamWorker.swift](../Sources/MenuApp/StreamWorker.swift) · [AudioWriter.swift](../Sources/MenuApp/AudioWriter.swift) · [MicAudio.c](../Sources/MicAudio/MicAudio.c) · [PressMicInput.c](../Driver/PressMicInput.c) · [Buffer.h](../Driver/Buffer.h) | 按需解码和写入单声道 48 kHz 浮点音频。切换音源后丢弃旧会话的样本。 |

### 两条路径分别验证

**按键。** `Hub.start()` 注册蓝牙报告和 USB 边沿回调，只把当前 `link` 的事件交给 `Interaction`。`Hub.prepareControls()` 连接识别结果和发送逻辑。`Focus.send()` 再次检查进程、窗口、输入元素及用户活动。默认单击应立即响应且只触发一次。不要在蓝牙报告中断后靠计时器推断双击发送，第三次按键可能已经丢失。

**声音。** `AudioRoutes.Snapshot.canTrigger()` 判断当前音频条件是否允许触发快捷键，`route()` 决定是否需要转发。USB 直连有按键和音源时可以听写，`stream == nil` 符合预期。虚拟输入待机也可以没有流。保持蓝牙按键解析可用，等有读取端时再解码声音。

**新增设备。** 先对照[设备记录](Devices.md)和[协议约束](MicMiniConstraints.json)。为匹配成功、相似名称误匹配、多个候选或缺少按键接口等情况补测试。记录发射器、接收器、固件和连接方式，分别说明实体键、声音、出字及重连结果。没有实测证据的组合保留「待实测」。

## 按任务选择测试

[Package.swift](../Package.swift) 定义 Swift 6.2 工程和两个 Swift 测试目标。`MenuApp` 默认隔离到 `MainActor`。时序测试按顺序执行，避免争用主线程。先用 `swift test --disable-keychain list` 查实际测试名，再按函数名筛选。下面是两组可独立运行的例子。

**试按、USB 单击去重和直连音频**

```sh
swift test --disable-keychain --no-parallel --filter 'offlinePracticeRemainsIsolated|immediateUSBPressRequiresFreshEdgeAndIgnoresBounce|directUSBNeedsAReceiverAndButtonButNoDriverAndNeverForwardsAudio'
```

**打开豆包设置与窗口焦点**

```sh
swift test --disable-keychain --no-parallel --filter 'doubaoOpensOnceAndHandsOffOnlyOnSuccess|onlyDoubaoSettingsDismissesThePanelAndPracticeStaysIsolated'
```

看输出结尾的 Swift Testing 实际执行数。上面的两组应分别运行 3 项和 2 项。若只看到 XCTest 的 `Executed 0 tests`，继续核对后面的 Swift Testing 结果和筛选条件。

| 变更 | 补充检查 |
| --- | --- |
| 型号、协议、手势 | [RemoteCoreTests](../Tests/RemoteCoreTests) 中的 `HardwareTests`、`RadioTests`、`ClicksTests`、`ShortcutTests`。可用 [RadioFixtures](../Tests/RadioFixtures) 构造设备报告。 |
| 重连、焦点、音频切换 | [MenuAppTests](../Tests/MenuAppTests) 中的 `ReconnectTests`、`InteractionTests`、`KeyboardTests`、`RouteTests`、`StreamTests`。重点查断线时的未完成手势和迟到的音频。 |
| HAL 驱动、缓冲区 | `./Scripts/test-driver.sh` 用模拟主机加载构建产物。`./Scripts/test-buffer.sh` 做缓冲区压力测试。 |
| 只改文档 | 核对相对链接、标题锚点、图片、版本和命令。运行 `git diff --check`，另用 `git status --short` 核对新增文件。 |

## 交付前核对

- **构建**　Apple 芯片 Mac、macOS 26+、Swift 6.2+、macOS SDK 26+。普通账号运行 `./Scripts/build.sh`，生成 `build/Products.noindex/DouKey.app`、`build/Delivery.noindex/` 和 `dist/DouKey.zip`。发布构建由 [compile-release.sh](../Scripts/compile-release.sh) 单独编译。新增源文件目录或依赖时同时检查它和 `Package.swift`。
- **离线发布检查**　`./Scripts/verify.sh` 检查 Swift 测试、模拟驱动主机、交付包、签名、依赖和安装器临时目录操作。`--full` 还会运行缓冲区压力测试、优化构建测试，以及 AddressSanitizer 和 ThreadSanitizer 检查。默认本地签名通过不能证明已完成 Developer ID 签名或 Apple 公证。
- **实机操作**　按用户要求区分安装、卸载、实机测试和发布。`./Scripts/test-live.sh` 会使用真实虚拟输入，只在明确安排实机测试、驱动已加载、应用已暂停且听写停止时运行。离线验证无需执行它。
- **交付说明**　写清改了什么、运行了哪些检查、实际通过多少项，哪些设备或环节仍未验证。诊断信息先脱敏。不要提交设备地址、序列号、原始录音、文稿、凭据、日志或构建目录。第三方代码和署名遵循 [NOTICE](../NOTICE.md)。
