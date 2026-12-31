# 设备兼容性与复测

[项目首页](../README.md) · [安装与配置](../DOCS.md) · [第一次听写图文教程](QuickStart.md)

## 六款麦克风的验证进度

v0.1.1 已验证应用安装、驱动加载和豆包音源配置。独立版的实体键、音频和出字仍需按设备组合分别验证。表中的蓝牙按键指发射器直连 Mac，USB 指接收器接入 Mac。

| 发射器 | 蓝牙按键 | USB 接收器 |
| --- | --- | --- |
| DJI Mic Mini | 沿用上游一代方案，本版待实测 | DMMR01 有上游记录，本版待实测 |
| DJI Mic Mini 2 | 前身版本已实测按键、收音和豆包出字，独立版待复测 | DMMR01 或兼容接收器待实测 |
| DJI Mic Mini 2S | 仅提示可用的系统音频 | 已加入 4015 / 4115 系列识别，按键待实测 |
| DJI Mic 一代 | 不提供蓝牙直连 | 尝试匹配具名接收器，原配产品 ID 和按键待确认 |
| DJI Mic 2 | 仅提示可用的系统音频 | 可试兼容的手机版接收器，原配接收器待确认 |
| DJI Mic 3 | 仅提示可用的系统音频 | 已加入 4015 / 4115 系列识别，按键待实测 |

**Mic Mini 2 与 Mic 2 是不同型号。** 反馈时请同时提供发射器和接收器型号。仅能在系统里看到音源，无法证明实体键可用。

## 连接路径

按键和声音是两条独立路径。蓝牙通过系统已配对设备的标准串口收取数据，USB 通过接收器的 HID 消费控制接口收取按键。两种路径共用手势去重、焦点检查和豆包快捷键。虚拟输入输出单声道 48 kHz 浮点音频。USB 直连时不创建音频转发会话。

### 蓝牙

- Mic Mini 一代沿用[上游记录](https://github.com/Misakago/dji-vibe-mic/blob/489cf9e89ef4b862ee30d209efa4cc8e6e625ce2/Docs/WireEvidence.md)和[协议约束](MicMiniConstraints.json)。[资料索引](DJIReferences.csv)中的文件名用于定位原始文档，仓库不含 PDF。
- Mic Mini 2 的前身版本已在一台 Mac 上跑通配对键、声音和豆包输入。独立版使用新标识和独立驱动，需要重新验收。可参考 [Mini 2 用户手册](https://dl.djicdn.com/downloads/MIC_MINI_2/20260421/UM/DJIMICMINI2_um_zh-cn.pdf)。
- 只对符合 Mini 或 Mini 2 名称规则、仅公布一个标准串口且通道为 12 的设备开启解析。收到有效且新鲜的状态报告后才启用按键。蓝牙通话音频占用时，先释放串口。切勿把 Mini 的数据格式直接套在其他型号上。
- 对于 Mini 2S、Mic 2、Mic 3，只有 macOS 暴露了已识别的蓝牙音频输入，才提示用户在豆包里选用。不能据此推断实体键可用。

### USB

[DJI 连接说明](https://support.dji.com/help/content?customId=01700009945&lang=en&paperDocType=ARTICLE&re=US&spaceId=17)介绍了接收器作为电脑音源的用法。[手机版接收器混连表](https://terra-1-g.djicdn.com/6189933d30024fc1b331bffe4fe41837/mic-mini-2s/20260702/COMPATIBILITY/DJI_Mic_Series_MobileRX_Cross_Model_Compatibility_List_CHS4_final.pdf)给出了发射器组合。以下 USB 标识参考[社区实测记录](https://miccontrol.app/blog/dji-receivers-same-usb-id/)和[另一款听写工具的接收器记录](https://github.com/drpedapati/handy-dji-mic-trigger)。这些标识只用于选择候选设备。

| 厂商与产品 ID | 用途 | 限制 |
| --- | --- | --- |
| 2CA3:4008 | 社区记录的 DJI 接收器 | 没有足够证据指定为 Mic 一代或 Mic 2 |
| 2CA3:4011 | Mini 系列 DMMR01、手机版接收器等 | 同一接收器可能混连不同发射器 |
| 2CA3:4015 | Mic 3 和 Mini 2S 接收器 | 无法仅靠产品 ID 区分两者 |
| 2CA3:4115 | 四声道模式候选 | 切换模式后重新枚举，未验证多声道转接效果 |
| 2CA3 其他产品 | 仅接受匹配接收器名称的音源 | 不接管未知产品的按键 |

匹配前要求只有一个候选接收器和一个具名 USB 音频输入。多个候选时停止转接。按键另外要求确定的 USB 端口、产品 ID 和消费控制集合。只接受音量增减对应的用法 0xE9、0xEA，合并同一按压产生的多路事件。连接上接口不代表实体键产生了预期事件。

## 不安装驱动也能复测 USB

1. 先用豆包和键盘右 Option 测试接收器音频。若无声音，先检查数据线、发射器静音状态和豆包所选音源。
2. 打开应用，选「USB 直连豆包」。如有提示，允许输入监控。只接一套接收器，启动一支发射器。
3. 点「试按配对键」。按实体键三次，每次间隔两秒。记录每次是否显示单击、系统音量是否意外改变。屏幕图标的模拟按键不能作为实测证据。
4. 点「完成」返回，点右上角齿轮，选「复制诊断信息」。USB 行的 audio 表示存在唯一候选音源，HID live 表示匹配按键接口，button true 表示本次连接确实收到过按下事件。它们分别不代表音质、听写准确性或延迟。
5. 需要验证实际出字时，允许辅助功能，关闭设置窗口，在空白文稿完成三次开始、说话、结束。断开重连再试一次，检查是否重复触发、是否切错扬声器。测试时保持双击发送关闭。

**可分享的信息**包括发射器和接收器型号、固件版本、声道模式、macOS 与豆包版本、诊断摘要、实测结果。请勿发送设备地址、序列号、原始录音、文稿或系统全量日志。确认同一组合的按键与出字后，再更新兼容表。

## 开发者检查

- `./Scripts/verify.sh` 在隔离环境中跑 Swift 测试、模拟驱动主机、签名、依赖和安装器文件操作检查。安装器测试使用临时目标和模拟驱动操作，不代表真实管理员安装成功。
- `./Scripts/test-buffer.sh` 运行缓冲区压力测试。需要排查音频时钟漂移时可用 Tests/HAL/Compare.c 对比缓冲策略。
- 已安装驱动时，`swift Scripts/inspect-input.swift 1.0.0` 只读检查虚拟输入。Scripts/check-defaults.sh、Tests/Audio/WatchIdentity.swift 和 WatchInput.swift 可观察路由与输入运行状态。Tests/Audio/Power.c 可测应用开销。
- `./Scripts/test-live.sh` 会实际使用虚拟输入。仅在明确安排的本机测试中使用，先暂停应用并停止听写。
