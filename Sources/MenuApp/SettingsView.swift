import SwiftUI
import RemoteCore

extension Hub {
    var openAtLogin: Bool {
        get { loginEnabled }
        set { setLogin(newValue) }
    }
    var showUSB: Bool { !preference.usesBluetooth || (preference == .automatic && usbInventory != .missing) }
    var showTransmitterPicker: Bool {
        preference.usesBluetooth && (transmitters.count > 1 || !transmitter.isEmpty || radioState == .ambiguous)
    }
    var settingsSize: NSSize {
        let height: CGFloat = switch section {
        case .device: 314 + (setup == nil ? 0 : 58) + (showTransmitterPicker ? 44 : 0)
        case .shortcuts: 404 + (allowMultiTap ? 126 : 0) + (bindings == Bindings() ? 0 : 42)
            + (showUSB && usbInventory.family != nil ? 42 : 0)
        case .practice: 300
        }
        return NSSize(width: 410, height: height)
    }
}

struct SettingsView: View {
    @Bindable var hub: Hub
    var updateWindow: (String, NSSize) -> Void = { _, _ in }

    var body: some View {
        VStack(spacing: 0) {
            Text(hub.section.title)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44)
                .overlay(alignment: .trailing) {
                    if hub.section == .device {
                        Button { hub.section = .shortcuts } label: {
                            Image(systemName: "gearshape").font(.title3).frame(width: 30, height: 30)
                        }
                        .buttonStyle(.plain)
                        .help("更多设置")
                        .accessibilityLabel("更多设置")
                        .padding(.trailing, 14)
                    } else {
                        Button("完成") { hub.section = .device }
                            .buttonStyle(.link)
                            .padding(.trailing, 20)
                    }
                }
            switch hub.section {
            case .device: DeviceView(hub: hub)
            case .shortcuts: PreferencesView(hub: hub)
            case .practice: Practice(hub: hub)
            }
        }
        .frame(width: hub.settingsSize.width, height: hub.settingsSize.height, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: hub.settingsSize, initial: true) { _, size in
            updateWindow(hub.section.title, size)
        }
        .alert(item: $hub.notice) { issue in
            Alert(title: Text(issue.title), message: Text(issue.detail), dismissButton: .default(Text("好")))
        }
    }
}

private struct DeviceView: View {
    @Bindable var hub: Hub

    private var connection: some View {
        HStack(spacing: 12) {
            Image(systemName: hub.paused ? "mic.slash.fill" : "waveform")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(hub.paused ? Color.secondary : Color.accentColor)
                .frame(width: 46, height: 46)
                .background((hub.paused ? Color.secondary : Color.accentColor).opacity(0.11), in: .rect(cornerRadius: 14))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(hub.displayName).font(.title3.weight(.semibold)).lineLimit(1)
                HStack(spacing: 5) {
                    Circle().fill(hub.ready ? Color.green : .secondary).frame(width: 7, height: 7)
                    Text(hub.status).font(.callout).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button(hub.paused ? "继续监听" : "暂停") { hub.paused.toggle() }
                .accessibilityLabel(hub.paused ? "继续监听" : "暂停监听")
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                connection
                if let setup = hub.setup {
                    HStack(spacing: 10) {
                        Text(setup.message).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if let action = setup.action {
                            Button(action.rawValue) { hub.perform(action) }.fixedSize()
                        }
                    }
                    .frame(minHeight: 40)
                }
                VStack(spacing: 0) {
                    HStack {
                        Text("连接方式")
                        Spacer()
                        Picker("连接方式", selection: $hub.preference) {
                            Text("蓝牙优先").tag(Preference.automatic)
                            Text("仅蓝牙").tag(Preference.bluetooth)
                            Text("USB 直连豆包").tag(Preference.usbDirect)
                            Text("USB 转接至虚拟麦克风").tag(Preference.usb)
                        }
                        .labelsHidden().fixedSize()
                    }
                    .frame(height: 42)
                    if hub.showTransmitterPicker {
                        Divider()
                        Picker("发射器", selection: $hub.transmitter) {
                            Text("自动选择").tag("")
                            if !hub.transmitter.isEmpty && !hub.transmitters.contains(where: { $0.id == hub.transmitter }) {
                                Text("已选发射器不在附近").tag(hub.transmitter)
                            }
                            ForEach(hub.transmitters) { Text($0.name).tag($0.id) }
                        }
                        .frame(height: 42)
                    }
                    Divider()
                    HStack {
                        Text("豆包麦克风").fixedSize()
                        Spacer()
                        Text(hub.doubaoSource).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle).help(hub.doubaoSource)
                    }
                    .frame(height: 42)
                    Divider()
                    Button { hub.section = .shortcuts } label: {
                        HStack {
                            Text("免按快捷键")
                            Spacer()
                            Keycaps(shortcut: hub.bindings[.dictate])
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(height: 42).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help("修改快捷键")
                }
                .padding(.horizontal, 14)
                .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.07)))
                HStack(spacing: 12) {
                    Button { hub.openDoubao() } label: {
                        HStack {
                            Text("豆包设置")
                            Image(systemName: "arrow.up.right").font(.caption)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    Button { hub.section = .practice } label: {
                        Text("试按配对键").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .controlSize(.large)
            }
            .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct PreferencesView: View {
    @Bindable var hub: Hub

    var body: some View {
        Form {
            Section {
                ForEach(hub.enabledGestures, id: \.self) { gesture in
                    HStack {
                        ActionLabel(gesture: gesture)
                        Spacer()
                        Button {
                            hub.shortcutIssue = nil
                            hub.editing = hub.editing == gesture ? nil : gesture
                        } label: {
                            if hub.editing == gesture {
                                Text("按下快捷键…").foregroundStyle(.tint)
                            } else {
                                Keycaps(shortcut: hub.bindings[gesture])
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("更改\(gesture.label)\(gesture.name)快捷键")
                        .accessibilityValue(hub.editing == gesture ? "按 Esc 取消" : hub.bindings[gesture].spoken)
                        .help("点击录入，Esc 取消")
                    }
                }
                Toggle("双击发送，三击撤销", isOn: $hub.allowMultiTap)
                if hub.allowMultiTap {
                    Picker("连击间隔", selection: $hub.pace) {
                        Text("快 · 320 ms").tag(Pace.fast)
                        Text("标准 · 400 ms").tag(Pace.normal)
                        Text("慢 · 600 ms").tag(Pace.relaxed)
                    }
                }
                if hub.bindings != Bindings() {
                    HStack {
                        if hub.bindings[.dictate] != Shortcut(61) {
                            Button("单击设为右 ⌥") { hub.useDoubaoPreset() }
                        }
                        Spacer()
                        Button("全部恢复默认") { hub.resetBindings() }
                    }
                    .disabled(hub.editing != nil)
                }
            } footer: {
                if let issue = hub.shortcutIssue {
                    Label(issue, systemImage: "exclamationmark.triangle")
                } else if hub.editing != nil {
                    Text("按下组合键或轻点修饰键，Esc 取消。")
                } else {
                    Text(hub.allowMultiTap ? "连击会延后听写。部分发射器双击会切换连接模式。" : "点击键帽修改快捷键。豆包免按模式需设为相同按键。")
                }
            }
            Section {
                Toggle("优先使用 DJI 输入，避免用它播放", isOn: $hub.preferDJI)
                Toggle("登录时打开", isOn: $hub.openAtLogin)
            }
            Section {
                if hub.showUSB, let family = hub.usbInventory.family {
                    LabeledContent("接收器", value: family.rawValue)
                }
                LabeledContent("音频", value: hub.streamLabel)
                HStack {
                    Text("PressMic \(hub.version)").foregroundStyle(.secondary)
                    Spacer()
                    Button("重新连接") { hub.reconnect() }
                    Button("复制诊断信息") { hub.copyDiagnostics() }
                }
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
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

    private var feedback: String {
        if hub.taps > 0 { return "收到 \(hub.taps) 次按键" }
        guard let result = hub.result else { return "按下配对键，或点击图标模拟" }
        return result.label + " · " + (hub.permits(result) ? result.name : "未启用")
    }

    var body: some View {
        VStack(spacing: 14) {
            Button { hub.tap() } label: {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 84))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(hub.taps > 0 ? Color.green : Color.accentColor)
                    .scaleEffect(hub.taps > 0 && !reduced ? 0.93 : 1)
                    .animation(reduced ? nil : .snappy(duration: 0.14), value: hub.taps)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("模拟配对键")
            Text(feedback).font(.headline)
            if let result = hub.result, hub.permits(result) {
                Keycaps(shortcut: hub.bindings[result])
            }
            Text("试按不会发送快捷键").font(.callout).foregroundStyle(.secondary)
            if hub.stream != nil {
                ProgressView(value: Double(hub.previewLevel))
                    .frame(width: 130).tint(.green)
                    .accessibilityLabel("麦克风电平")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: hub.resultIndex) { _, _ in
            if hub.result != nil { AccessibilityNotification.Announcement(feedback).post() }
        }
    }
}
