# PressMic 开发入口

这是一个独立的 macOS 豆包听写控制器，基于 Misakago/dji-vibe-mic。先读 [README](README.md) 和[构建与使用指南](DOCS.md)，再读[设备与实测记录](Docs/Devices.md)及[许可说明](NOTICE.md)。

- Swift 6.2+、macOS SDK 26+、Apple 芯片。SwiftUI 菜单和生命周期在 Sources/MenuApp，协议与手势在 Sources/RemoteCore，C 编解码接口在 Sources/MicAudio，虚拟输入在 Driver，第三方源码在 Vendor。
- Hub 协调蓝牙、USB、焦点与音频。保留试按隔离、单击去重、歧义时停止和 USB 直连不转发的约束。新增型号需在 Tests 中补正反例。只按实际验证的连接方式更新兼容表。
- 离线发布检查运行 `./Scripts/verify.sh`。安装、实机测试、签名公证和公开发布需分开处理。不要把日志、设备地址、签名凭据或构建缓存提交到仓库。
