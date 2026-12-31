# PressMic 开发入口

PressMic 是独立维护的 macOS 菜单栏应用，基于 Misakago/dji-vibe-mic。它把 DJI 配对键转换为快捷键，按需向虚拟麦克风转发声音。豆包输入法负责语音识别和出字。

先读 [README](README.md) 和[构建与使用指南](DOCS.md)，再读[设备与实测记录](Docs/Devices.md)及[许可说明](NOTICE.md)。

## 给 Agent 的任务入口

- [安装与排障](Docs/ForAgents.md#安装与排障) · [代码与数据流](Docs/ForAgents.md#代码与数据流) · [按任务选择测试](Docs/ForAgents.md#按任务选择测试) · [交付前核对](Docs/ForAgents.md#交付前核对)
- Apple 芯片、macOS 26+、Swift 6.2+、macOS SDK 26+。从仓库根目录以普通用户执行 `./Scripts/build.sh`。离线发布检查用 `./Scripts/verify.sh`。
- `Sources/MenuApp/Hub.swift` 协调设备、焦点与音频。协议和手势在 `Sources/RemoteCore`，C 音频接口在 `Sources/MicAudio`，虚拟输入在 `Driver`，第三方代码在 `Vendor`。

## 修改时保留的行为

- 试按只显示结果。单击去重，焦点变化或按键序列有歧义时取消待发送动作。USB 直连不转发音频。
- 新增型号时在 `Tests` 补正反例。兼容表只记录实际验证过的设备组合与连接方式，区分收音、按键和出字。
- 分开处理构建、安装、实机测试、签名公证和公开发布。不要提交日志、设备地址、录音、签名凭据或构建缓存。
