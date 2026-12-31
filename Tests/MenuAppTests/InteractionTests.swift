import Foundation
import Testing
import RemoteCore
@testable import MenuApp

@Test func supportedTransmitterNamesOnly() {
    #expect(MiniName.matches("DJI Mic Mini - ABC123"))
    #expect(MiniName.matches("DJIMicMini-123ABC"))
    #expect(MiniName.matches("DJI Mic Mini"))
    #expect(MiniName.matches("DJI Mic Mini 2 - 123456"))
    #expect(MiniName.matches("DJI Mic Mini 2-ABC987"))
    #expect(MiniName.matches("DJIMicMini2-ABC987"))
    #expect(MiniName.generation("DJI Mic Mini 2-ABC987") == .second)
    #expect(MiniName.generation("DJI Mic Mini-ABC987") == .original)
    #expect(!MiniName.matches("DJI Mic Mini 2-ABC987X"))
    #expect(!MiniName.matches("DJI Mic Mini 2-12345"))
    #expect(!MiniName.matches("DJI Mic Mini 2S - 123456"))
    #expect(!MiniName.matches("other DJI Mic Mini"))
}

@MainActor @Test func doubaoPresetPersistsWithoutReplacingOtherShortcuts() throws {
    let domain = "doubao.test." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let hub = Hub(defaults: defaults)
    #expect(!hub.allowMultiTap)
    #expect(!hub.preferDJI)
    hub.save(Shortcut(99), for: .dictate)
    hub.useDoubaoPreset()
    let restored = Hub(defaults: defaults)
    #expect(restored.bindings[.dictate] == Shortcut(61))
    #expect(restored.bindings[.send] == .standard(.send))
    #expect(restored.bindings[.undo] == .standard(.undo))
    restored.resetBindings()
    restored.save(Shortcut(99), for: .dictate)
    restored.save(Shortcut(61), for: .undo)
    restored.useDoubaoPreset()
    #expect(restored.notice != nil)
    #expect(restored.bindings[.undo] == Shortcut(61))
    #expect(restored.bindings[.dictate] == Shortcut(99))
}

@MainActor @Test func offlinePracticeRemainsIsolated() async throws {
    let control = Interaction()
    var fired: [TapAction] = []
    control.onResult = { action, focus in
        #expect(focus == nil)
        fired.append(action)
    }
    control.canSend = { true }  // Synthetic clicks never take a real snapshot.
    for index in 1...3 {
        control.previewTap()
        control.receive(.button(pressed: false, milliseconds: index * 110), arrived: uptimeMS())
        try await Task.sleep(for: .milliseconds(124))
    }
    try await Task.sleep(for: .milliseconds(360))
    #expect(fired == [.undo])
}

@MainActor @Test func practiceIdentifiesSimulatedPressAndClearsItOnExit() async throws {
    let domain = "test.DouKey." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let hub = Hub(defaults: defaults)
    hub.prepareControls()
    hub.section = .practice
    hub.tap()
    try await Task.sleep(for: .milliseconds(650))
    #expect(hub.practiceFeedback == "模拟 · 单击 · 听写")
    hub.section = .device
    #expect(!hub.simulatedResult && hub.result == nil)
    hub.section = .practice
    hub.result = .dictate
    #expect(hub.practiceFeedback == "实体键 · 单击 · 听写")
}

@MainActor @Test func usbCancelWhileAwaitingThirdTap() async throws {
    let control = Interaction()
    var fired = false
    control.onResult = { _, _ in fired = true }
    for _ in 0..<2 {
        control.usb(true, at: uptimeMS())
        control.usb(false, at: uptimeMS())
        try await Task.sleep(for: .milliseconds(142))
    }
    control.cancel()
    try await Task.sleep(for: .milliseconds(580))
    #expect(!fired)
}

@MainActor @Test func switchingTransportsDropsPendingSequence() async throws {
    let control = Interaction()
    var fired: [TapAction] = []
    control.onResult = { action, _ in fired.append(action) }
    control.receive(.button(pressed: false, milliseconds: 110), arrived: uptimeMS())
    control.receive(.button(pressed: true, milliseconds: 220), arrived: uptimeMS())
    control.receive(.button(pressed: false, milliseconds: 330), arrived: uptimeMS())
    control.reset(.normal)
    for _ in 0..<2 {
        control.usb(true, at: uptimeMS())
        control.usb(false, at: uptimeMS())
        try await Task.sleep(for: .milliseconds(112))
    }
    try await Task.sleep(for: .milliseconds(550))
    #expect(fired.isEmpty)
}

@MainActor @Test func timeoutsNeverPlayBackActions() {
    let control = Interaction()
    var fired: [TapAction] = []
    control.onResult = { action, _ in fired.append(action) }
    for (index, bit) in "010010000000".enumerated() {
        let signal = Radio.Signal.button(pressed: bit == "1", milliseconds: 110 * (index + 1))
        control.receive(signal, arrived: uptimeMS() - (index == 5 ? 300 : 0))
    }
    #expect(fired.isEmpty)
}

@MainActor @Test func reconnectionAtTheTailOfATriple() {
    let control = Interaction()
    var fired: [TapAction] = []
    control.onResult = { gesture, _ in fired.append(gesture) }
    control.reset(.normal, changedDevice: true)
    for (index, bit) in "010010000000".enumerated() {
        let signal = Radio.Signal.button(pressed: bit == "1", milliseconds: 110 * (index + 1))
        control.receive(signal, arrived: uptimeMS())
    }
    #expect(fired.isEmpty)
}

@MainActor @Test func staleFirstPressCannotBecomeDouble() {
    let control = Interaction()
    var fired: [TapAction] = []
    control.onResult = { gesture, _ in fired.append(gesture) }
    for (index, bit) in "100100100000000".enumerated() {
        // The radio clock may have been running for minutes before the app
        // became active. Don't compare it directly to the host's uptime.
        let signal = Radio.Signal.button(pressed: bit == "1", milliseconds: 400_000 + 110 * index)
        control.receive(signal, arrived: uptimeMS() - (index == 0 ? 600 : 0))
    }
    #expect(fired.isEmpty)
}

@MainActor @Test func bluetoothRequiresWritableVirtualInputAndFreeRadio() {
    var route = AudioRoutes.Snapshot()
    route.virtualID = 37
    #expect(!route.bluetoothAvailable)
    route.virtualWritable = true
    #expect(!route.bluetoothAvailable)
    route.component = .ready
    #expect(route.bluetoothAvailable)
    route.hfpRunning = true
    #expect(!route.bluetoothAvailable)
    route.hfpRunning = false
    route.virtualID = nil
    #expect(!route.bluetoothAvailable)
}

@MainActor @Test func settingsPersistIndependently() throws {
    let domain = "test.DouKey." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let first = Hub(defaults: defaults)
    first.pace = .fast
    first.preference = .usb
    first.save(Shortcut(13, [.maskControl, .maskShift]), for: .send)
    let second = Hub(defaults: defaults)
    #expect(second.pace == .fast)
    #expect(second.preference == .usb)
    #expect(second.bindings[.send].key == 13)
    #expect(second.bindings[.undo] == Shortcut.standard(.undo))
    #expect(second.bindings[.dictate] == Shortcut.standard(.dictate))
    second.resetBindings()
    #expect(Hub(defaults: defaults).bindings[.send] == Shortcut.standard(.send))
}

@MainActor @Test func reopeningSettingsStartsOnDeviceWithoutArmingTheTestButton() throws {
    let domain = "test.DouKey." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    defaults.set(true, forKey: "paused")
    let hub = Hub(defaults: defaults)
    #expect(hub.paused)
    #expect(hub.status == "已暂停")
    #expect(hub.setup == nil)
    #expect(!hub.showUSB && !hub.showTransmitterPicker)
    let height = hub.settingsSize.height
    hub.preference = .usb
    #expect(hub.showUSB && hub.settingsSize.height == height)
    hub.section = .shortcuts
    hub.editing = .send
    hub.section = .practice
    #expect(hub.editing == nil && hub.practicing)
    let reopened = Hub(defaults: defaults)
    #expect(reopened.section == .device)
    #expect(!reopened.practicing)
    #expect(reopened.paused && !reopened.ready)
    #expect(reopened.stream == nil)
}

@MainActor @Test func compactMenuOnlyShowsEnabledGesturesAndCancelsHiddenRecorders() throws {
    let domain = "test.DouKey." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let hub = Hub(defaults: defaults)
    #expect(hub.enabledGestures == [.dictate])
    #expect(hub.setup?.action == .bluetooth)
    hub.preference = .usbDirect
    #expect(hub.doubaoSource == "USB 接收器")
    #expect(hub.setup?.action == .check)
    #expect(hub.setup?.message.contains("USB") == true)
    hub.section = .shortcuts
    hub.allowMultiTap = true
    #expect(hub.enabledGestures == [.dictate, .send, .undo])
    hub.editing = .send
    hub.allowMultiTap = false
    #expect(hub.editing == nil && hub.enabledGestures == [.dictate])
    hub.section = .practice
    #expect(hub.practicing)
    hub.section = .device
    #expect(!hub.practicing && hub.result == nil)
}

@MainActor private final class RadioTestClock {
    var now = 10_000
}

@MainActor @Test func immediateUSBPressRequiresFreshEdgeAndIgnoresBounce() {
    let clock = RadioTestClock()
    let control = Interaction(now: { clock.now })
    var actions: [TapAction] = []
    control.onResult = { action, _ in actions.append(action) }
    func edge(_ down: Bool, _ delta: Int) {
        clock.now += delta
        control.usb(down, at: clock.now, singleTapOnly: true)
    }
    edge(true, 0)
    #expect(actions == [.dictate])
    #expect(!control.isPending)
    edge(false, 25)
    edge(true, 20)
    edge(false, 20)
    #expect(actions == [.dictate])
    edge(true, 900)
    edge(false, 80)
    #expect(actions == [.dictate, .dictate])
    clock.now += 1500
    control.usb(true, at: clock.now - 500, singleTapOnly: true)
    #expect(actions.count == 2)
    #expect(!control.isPending)
}

@MainActor @Test func mini2SingleTapLatencyAndSuppression() {
    func exercise(_ levels: String, immediate: Bool) -> [(Int, TapAction)] {
        let clock = RadioTestClock()
        let control = Interaction(now: { clock.now })
        var events: [(Int, TapAction)] = []
        control.onResult = { action, _ in events.append((clock.now - 10_000, action)) }
        for (index, level) in levels.enumerated() {
            clock.now = 10_000 + index * 110
            control.receive(.button(pressed: level == "1", milliseconds: (index + 1) * 110),
                            arrived: clock.now, singleTapOnly: immediate)
        }
        return events
    }
    let presses = "0100000000100000000"
    let fast = exercise(presses, immediate: true)
    let normal = exercise(presses, immediate: false)
    #expect(fast.map(\.0) == [110, 1100])
    #expect(normal.map(\.0) == [550, 1540])
    #expect(fast.map(\.1) == [.dictate, .dictate])
    #expect(exercise("011110000000", immediate: true).map(\.1) == [.dictate])
    #expect(exercise("010010000000", immediate: true).map(\.1) == [.dictate])
    #expect(exercise("010010000000", immediate: false).map(\.1) == [.send])
    #expect(exercise("10000000", immediate: true).isEmpty)
}

@MainActor @Test func mini2SingleTapStillRequiresFreshReportsAfterReset() {
    let clock = RadioTestClock()
    let interaction = Interaction(now: { clock.now })
    var results: [TapAction] = []
    interaction.onResult = { action, _ in results.append(action) }
    interaction.reset(.normal, changedDevice: true)
    for (index, bit) in "01000000010000000001".enumerated() {
        clock.now = 10_000 + 110 * index
        let arrival = index == 9 ? clock.now - 400 : clock.now
        interaction.receive(.button(pressed: bit == "1", milliseconds: 110 * (index + 1)),
                            arrived: arrival, singleTapOnly: true)
        if index < 19 { #expect(results.isEmpty) }
    }
    #expect(results == [.dictate])
}

@MainActor @Test func validButBackloggedBluetoothCannotSend() {
    let control = Interaction()
    var results = [TapAction]()
    control.onResult = { action, _ in results.append(action) }
    // Every report is logically valid, but a half-second sequence arrived
    // in one scheduler turn. Do not replay the past as a fresh double.
    let stamp = uptimeMS()
    for (index, bit) in "0100100000000".enumerated() {
        control.receive(.button(pressed:bit == "1",milliseconds:110*(index+1)),arrived:stamp)
    }
    #expect(results.isEmpty)
    #expect(!control.isPending)
}

@MainActor @Test func ambiguousTransmittersDoNotTakeControl() {
    #expect(Bluetooth.choose(connected:["a","b"],preferred:"",pinned:nil) == nil)
    #expect(Bluetooth.choose(connected:["a"],preferred:"",pinned:nil) == "a")
    #expect(Bluetooth.choose(connected:["b"],preferred:"",pinned:"a") == nil)
    #expect(Bluetooth.choose(connected:["b","a"],preferred:"",pinned:"a") == "a")
    #expect(Bluetooth.choose(connected:["b","a"],preferred:"b",pinned:"a") == "b")
    #expect(Bluetooth.choose(connected:["a"],preferred:"b",pinned:nil) == nil)
}

@MainActor @Test func instanceLockHasOneOwnerAndSurvivesRelaunch() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:folder) }
    var first:Instance? = Instance(directory:folder)
    let second = Instance(directory:folder)
    #expect(first?.acquire() == true)
    #expect(!second.acquire())
    first = nil
    #expect(second.acquire())
}

@MainActor @Test func diagnosticsContainNoPersonalOrHardwareIdentifiers() {
    let domain = "test.safe."+UUID().uuidString
    let prefs = UserDefaults(suiteName:domain)!
    defer { prefs.removePersistentDomain(forName:domain) }
    prefs.set("PRIVATE_IDENTIFIER",forKey:"transmitter")
    let hub = Hub(defaults:prefs)
    let report = hub.diagnosticSummary
    #expect(report.contains("豆键 ") && report.contains("按键连接 · 未连接"))
    #expect(report.contains("重连 0 次"))
    #expect(!report.contains("PRIVATE_IDENTIFIER"))
    #expect(!report.contains("/Users/"))
    #expect(!report.contains("http"))
    #expect(report.contains("USB 未连接 · HID 未启用 · 未找到音源 · 未收到实体按键"))
    #expect(report.split(separator:"\n").count == 6)
}

@MainActor @Test func cancelThenResetCannotTurnTailOfTripleIntoSend() async throws {
    let control = Interaction()
    var actions: [TapAction] = []
    control.onResult = { action, _ in actions.append(action) }
    for index in 0..<3 {
        control.usb(true, at: uptimeMS())
        control.usb(false, at: uptimeMS())
        if index == 0 {
            control.cancel()
            control.reset(.normal)
        }
        try await Task.sleep(for: .milliseconds(200))
    }
    try await Task.sleep(for: .milliseconds(360))
    #expect(actions.isEmpty)
    #expect(!control.isPending)
}

@MainActor @Test func usbResetPreservesRejectionAfterBounce() {
    let control = Interaction(now: { 10_100 })
    var candidates = 0
    control.canSend = { candidates += 1; return false }
    control.usb(true, at: 10_000)
    control.usb(false, at: 10_020)
    control.usb(true, at: 10_030) // too soon to be a second tap
    #expect(!control.isPending)
    control.reset(.fast)
    control.usb(false, at: 10_050)
    control.usb(true, at: 10_230)
    #expect(!control.isPending)
    #expect(candidates == 1)
    control.cancel()
}
