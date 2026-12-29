import SwiftUI
import RemoteCore

extension Hub {
    // Use a writable key path. Swift 6.3 can fail in IR generation while
    // converting a main-actor method to Binding's isolated Bool setter.
    var openAtLogin: Bool {
        get { loginEnabled }
        set { setLogin(newValue) }
    }
    var showUSB: Bool { !preference.usesBluetooth || (preference == .automatic && usbInventory != .missing) }
    var showTransmitterPicker: Bool {
        preference.usesBluetooth && (transmitters.count > 1 || !transmitter.isEmpty || radioState == .ambiguous)
    }
    var settingsSize: NSSize {
        let height: CGFloat =
            switch section {
            case .device:
                // A paused connection has no status footer. USB-only replaces
                // the Bluetooth row instead of adding a second connection.
                (paused ? 571 : 607) + (showUSB ? (preference.usesBluetooth ? 84 : 42) : 0)
                    + (showTransmitterPicker ? 42 : 0) - (showsShortcutAccess ? 0 : 42)
            case .shortcuts: 506
            case .practice: 424
            }
        return NSSize(width: 480, height: height)
    }
}

struct SettingsView: View {
    @Bindable var hub: Hub
    var updateWindow: (String, NSSize) -> Void = { _, _ in }

    var body: some View {
        VStack(spacing: 0) {
            GlassTabs(selection: $hub.section)
                .padding(.top, 10)
                .padding(.bottom, 10)
                .zIndex(1)
            Group {
                switch hub.section {
                case .device: Devices(hub: hub)
                case .shortcuts: Shortcuts(hub: hub)
                case .practice:
                    ScrollView {
                        Practice(hub: hub).frame(maxWidth: .infinity).padding(.bottom, 18)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(width: hub.settingsSize.width, height: hub.settingsSize.height)
        .onChange(of: hub.settingsSize, initial: true) { _, size in
            updateWindow(hub.section.title, size)
        }
        .alert(item: $hub.notice) { issue in
            Alert(title: Text(issue.title), message: Text(issue.detail), dismissButton: .default(Text("好")))
        }
    }
}

private struct Devices: View {
    @Bindable var hub: Hub

    @ViewBuilder private var bluetoothRow: some View {
        LabeledContent("蓝牙") {
            HStack(spacing: 9) {
                if hub.nativeOnly {
                    Text(hub.audio.nativeBluetooth.joined(separator: "、")).lineLimit(1).truncationMode(.middle)
                } else if hub.radioState == .live, !hub.paused {
                    Text(hub.deviceName).lineLimit(1).truncationMode(.middle)
                }
                Text(hub.bluetoothStatus)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                if hub.paused {
                    Button("启动监听") { hub.paused = false }
                } else if !hub.bluetoothAccess && !hub.nativeOnly {
                    Button("允许访问…") { hub.grantBluetooth() }
                        .accessibilityLabel("允许蓝牙访问")
                } else if hub.radioState == .live || hub.radioState == .retrying || hub.radioState == .ambiguous {
                    Button {
                        hub.reconnect()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("重新连接")
                    .help("重新连接")
                } else if hub.radioState != .connecting {
                    Button("连接…") { hub.settings("com.apple.BluetoothSettings") }
                        .accessibilityLabel("打开蓝牙设置以连接发射器")
                }
            }
        }
    }

    var body: some View {
        Form {
            Section {
                Picker("连接方式", selection: $hub.preference) {
                    Text("蓝牙优先").tag(Preference.automatic)
                    Text("仅蓝牙").tag(Preference.bluetooth)
                    Text("USB 直连豆包").tag(Preference.usbDirect)
                    Text("USB 转接至虚拟麦克风").tag(Preference.usb)
                }
                if hub.preference.usesBluetooth {
                    if hub.showTransmitterPicker {
                        Picker("发射器", selection: $hub.transmitter) {
                            Text("自动选择").tag("")
                            if !hub.transmitter.isEmpty
                                && !hub.transmitters.contains(where: { $0.id == hub.transmitter })
                            {
                                Text("已选发射器不在附近").tag(hub.transmitter)
                            }
                            ForEach(hub.transmitters) { Text($0.name).tag($0.id) }
                        }
                    }
                    bluetoothRow
                }
                if hub.showUSB {
                    LabeledContent("USB 接收器") {
                        if hub.paused && !hub.preference.usesBluetooth {
                            Text("已暂停").foregroundStyle(.secondary)
                            Button("启动监听") { hub.paused = false }
                        } else if let issue = hub.usbConnectionIssue {
                            Text(issue).foregroundStyle(.secondary)
                        } else if !hub.usbAttached {
                            Text("未连接").foregroundStyle(.secondary)
                        } else if hub.usbInventory.buttonEndpoint == nil {
                            Text("仅音频").foregroundStyle(.secondary)
                        } else if !hub.usbAccess {
                            Button("允许输入监控…") { hub.grantUSB() }
                        } else if hub.usbState == .busy {
                            Button("重试连接") { hub.reconnect() }
                        } else {
                            Text(hub.link == .usb ? "按键接口已连接，请试按" : "已接入")
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let family = hub.usbInventory.family {
                        LabeledContent("接收器系列", value: family.rawValue)
                    }
                }
                if hub.showsShortcutAccess {
                    LabeledContent("辅助功能") {
                        if hub.accessibility {
                            Granted()
                        } else {
                            Button("允许访问…") { hub.grantAccessibility() }
                                .accessibilityLabel("允许辅助功能访问")
                        }
                    }
                }
            } footer: {
                if let hint = hub.hint, !hub.showUSB || hint != hub.usbConnectionIssue {
                    Text(hint).fixedSize(horizontal: false, vertical: true)
                }
            }
            Section {
                if hub.preference == .usbDirect || hub.nativeOnly {
                    LabeledContent("豆包音源", value: hub.streamLabel)
                } else {
                    LabeledContent("PressMic 听写麦克风") {
                        HStack(spacing: 9) {
                            Button("重新检查") { hub.refresh(force: true) }
                            Text(hub.streamLabel).foregroundStyle(.secondary)
                                .help(hub.deviceNameHint)
                        }
                    }
                }
                if hub.showUSB && hub.usbInventory != .multiple && hub.preference != .usbDirect {
                    LabeledContent("USB 音频转接") {
                        if hub.microphoneAllowed {
                            Granted()
                        } else {
                            Button("允许麦克风访问…") { hub.grantMicrophone() }
                        }
                    }
                }
                Toggle("优先使用 DJI 输入，避免用它播放", isOn: $hub.preferDJI)
                Toggle("登录时打开", isOn: $hub.openAtLogin)
            } footer: {
                Text(hub.audioHint).fixedSize(horizontal: false, vertical: true)
            }
            Section {
                LabeledContent("豆包输入法") {
                    if hub.bindings[.dictate] == Shortcut(61) {
                        Label("右 ⌥", systemImage: "checkmark.circle")
                    } else {
                        Button("单击设为右 ⌥") { hub.useDoubaoPreset() }
                    }
                    Button("打开设置") { hub.openDoubao() }
                }
                LabeledContent("PressMic \(hub.version)") {
                    Button("复制诊断信息") { hub.copyDiagnostics() }
                }
            } footer: {
                Text(hub.doubaoSetup)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct Granted: View {
    var body: some View {
        Label("已允许", systemImage: "checkmark.circle.fill")
            .foregroundStyle(.secondary)
            .font(.callout)
            .labelStyle(.titleAndIcon)
    }
}

private struct Shortcuts: View {
    @Bindable var hub: Hub

    var body: some View {
        Form {
            Section {
                ForEach(TapAction.allCases, id: \.self) { gesture in
                    HStack {
                        ActionLabel(gesture: gesture)
                            .opacity(hub.permits(gesture) ? 1 : 0.45)
                        Spacer()
                        Button {
                            hub.shortcutIssue = nil
                            hub.editing = hub.editing == gesture ? nil : gesture
                        } label: {
                            if hub.editing == gesture {
                                Text("按下快捷键…").foregroundStyle(.tint)
                                    .padding(.horizontal, 9).frame(height: 28)
                                    .background(Color.accentColor.opacity(0.10), in: .capsule)
                            } else {
                                Keycaps(shortcut: hub.bindings[gesture]).padding(.vertical, 4)
                            }
                        }
                        .accessibilityLabel(String(localized: "更改\(gesture.label)\(gesture.name)快捷键"))
                        .accessibilityValue(
                            hub.editing == gesture
                                ? String(localized: "请按下快捷键，按 Esc 取消") : hub.bindings[gesture].spoken
                        )
                        .help("点击录入，Esc 取消")
                        .buttonStyle(.plain)
                    }
                    .frame(minHeight: 34)
                }
            } header: {
                Text("配对键")
            } footer: {
                if let issue = hub.shortcutIssue {
                    Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.primary)
                } else if hub.editing != nil {
                    Text("按下组合键，或轻点一个修饰键。按 Esc 取消。")
                } else {
                    Text(
                        String(
                            localized:
                                "点击右侧按键更改。请在豆包「语音输入」中将免按模式也设为 \(hub.bindings[.dictate].keycaps.joined())，选择按一次开始、再按一次结束。")
                    )
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            Section {
                Toggle("允许双击发送和三击撤销", isOn: $hub.allowMultiTap)
                Picker("连击间隔", selection: $hub.pace) {
                    Text("快 · 320 ms").tag(Pace.fast)
                    Text("标准 · 400 ms").tag(Pace.normal)
                    Text("慢 · 600 ms").tag(Pace.relaxed)
                }
                HStack {
                    Button("恢复默认快捷键") { hub.resetBindings() }
                        .disabled(hub.bindings == Bindings() || hub.editing != nil)
                    Spacer()
                    Button("试按…") { hub.section = .practice }
                }
            } footer: {
                Text("默认单击立即听写。开启连击会增加等待时间。部分发射器双击会切换连接模式，请先试按。")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .scrollBounceBehavior(.basedOnSize)
        .background(KeyRecorder(hub: hub, recording: hub.editing))
        .onChange(of: hub.shortcutIssue) { _, issue in
            if let issue { AccessibilityNotification.Announcement(issue).post() }
        }
    }
}

private struct Practice: View {
    let hub: Hub
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        VStack(spacing: 12) {
            if hub.practicing {
                Button { hub.tap() } label: {
                    VStack(spacing: 10) {
                        Image(systemName: "waveform.circle.fill")
                            .font(.system(size: 76))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(hub.taps == 0 ? Color.accentColor : Color.green)
                            .scaleEffect(hub.taps > 0 && !reduced ? 0.93 : 1)
                        Text("试按配对键").font(.headline)
                        Text("也可以点图标模拟，不会发送快捷键。").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 158)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("试按配对键")
            }

            HStack(spacing: 16) {
                ForEach(TapAction.allCases, id: \.self) { gesture in
                    let selected = (hub.taps > 0 ? hub.taps : hub.result?.rawValue) == gesture.rawValue
                    VStack(spacing: 8) {
                        Dots(count: gesture.rawValue, highlighted: selected)
                        Text(gesture.label + " · " + gesture.name).fontWeight(.medium)
                        Keycaps(shortcut: hub.bindings[gesture])
                    }
                    .padding(.vertical, 12)
                    .frame(width: 122)
                    .background(selected ? Color.accentColor.opacity(0.09) : .clear, in: .rect(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(selected ? Color.accentColor : .clear))
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(selected ? [.isSelected] : [])
                }
            }
            .animation(reduced ? nil : .snappy(duration: 0.14), value: hub.taps)
            .animation(reduced ? nil : .snappy(duration: 0.14), value: hub.resultIndex)
            if hub.stream != nil {
                ProgressView(value: Double(hub.previewLevel))
                    .frame(width: 130).tint(.green)
                    .accessibilityLabel("PressMic 听写麦克风电平")
            }
            Button("结束试按") { hub.section = .shortcuts }
                .controlSize(.large)
        }
        .padding(.top, 3)
        .onChange(of: hub.resultIndex) { _, _ in
            if let result = hub.result {
                AccessibilityNotification.Announcement(String(localized: "识别为\(result.label)，\(result.name)")).post()
            }
        }
    }
}
