# PressMic

**用 DJI 麦克风的配对键，在 Mac 上控制豆包语音输入。**

把光标放进输入框，按一下配对键开始说话，再按一次结束。PressMic 负责把按键转换成快捷键，豆包输入法负责识别语音和输入文字。

[安装指南](DOCS.md) · **[第一次听写图文教程](Docs/QuickStart.md)** · [设备兼容性](Docs/Devices.md) · [For Agents](Docs/ForAgents.md) · [版本记录](https://github.com/DevEverything01/PressMic/releases) · [反馈问题](https://github.com/DevEverything01/PressMic/issues)

下载并解压项目后，用浏览器打开 `Docs/index.html`，即可离线阅读图文教程、安装指南、设备记录和 For Agents。

<p align="center">
  <img src="Docs/PressMic.png" width="410" alt="PressMic 主窗口示意。选择蓝牙优先，豆包麦克风为 PressMic 听写麦克风，免按快捷键为右 Option。">
  <br>
  <sub>主窗口预览 · 图中使用模拟连接状态</sub>
</p>

## 先选一种连接方式

| 手边的设备 | PressMic 里选 | 豆包里选 | 额外驱动 |
| --- | --- | --- | --- |
| USB 接收器 | USB 直连豆包 | 接收器的实际名称 | 无需安装 |
| Mic Mini 或 Mini 2 蓝牙发射器 | 仅蓝牙 | PressMic 听写麦克风 | 需要 |
| 蓝牙和 USB 交替使用 | 蓝牙优先 | PressMic 听写麦克风 | 需要 |

**兼容性取决于发射器、接收器和固件。** Mic Mini 沿用上游方案，Mic Mini 2 在前身版本上完成过蓝牙按键和豆包出字测试。独立版仍需复测。Mic Mini 2S、Mic 一代、Mic 2 和 Mic 3 的支持范围见[六款设备记录](Docs/Devices.md)。能收音的接收器也可能没有按键事件。

## 第一次听写

当前版本为 **v0.1.2 本地预览版**，适用于 Apple 芯片 Mac 和 macOS 26 或更高版本。请先按[安装指南](DOCS.md#从源码构建)在本机构建。项目尚未提供经过 Apple 公证的安装包。

![短按配对键开始听写，说完后再按一次，文字就会出现在光标处。](Docs/First-Dictation.png)

**[跟着图操作 →](Docs/QuickStart.md)**　[USB 直连](Docs/QuickStart.md#用-usb-接收器) · [蓝牙连接](Docs/QuickStart.md#用蓝牙连接) · [常见问题](DOCS.md#常见问题)

1. 打开 PressMic，选择连接方式。点「豆包设置」，在「语音输入」里选好麦克风，把免按模式设为 **右 Option（⌥）**。
2. 从菜单栏麦克风图标进入「试按」，按麦克风上的实体键。看到「单击 · 听写」后，点「完成」退出试按。
3. 打开空白文稿，按一次，说一句话，再按一次。等文字出现后，再试常用的应用。

默认只启用单击听写。右上角齿轮里可开启双击发送、三击撤销。开启连击会增加等待时间，建议先在空白文稿中试用。

## 致谢

特别感谢 [Misakago](https://github.com/Misakago) 开源 [dji-vibe-mic](https://github.com/Misakago/dji-vibe-mic)。PressMic 基于它的配对键识别、蓝牙音频处理和 macOS 虚拟麦克风实现，增加了豆包免按模式、Mini 2 适配、USB 直连和简化界面。

感谢 [Google liblc3](https://github.com/google/liblc3) 提供 LC3 音频编解码实现。也感谢分享 USB 接收器识别记录的开发者，相关资料见[设备记录](Docs/Devices.md)。

代码采用 [MIT 许可](LICENSE)。liblc3 保留 [Apache 2.0 许可](Vendor/liblc3/LICENSE)。上游版本和修改范围见 [NOTICE](NOTICE.md)。

PressMic 由社区独立维护，与 DJI、豆包及上游作者没有官方合作关系。请在本仓库反馈 PressMic 的问题。
