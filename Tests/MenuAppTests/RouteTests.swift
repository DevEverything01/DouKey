import AVFoundation
import CoreAudio
import MicAudio
import RemoteCore
import Testing
@testable import MenuApp

private let receiver = Receiver(uid: "usb-fixture", name: "Wireless Mic Rx")

@MainActor @Test func sixModelsDoNotShareOneBluetoothProtocol() {
    let names: [(String, Microphone)] = [
        ("DJI Mic Mini-ABC123", .mini), ("DJIMicMini2-ABC123", .mini2),
        ("DJI Mic Mini 2S (ABC123)", .mini2S), ("DJI Mic RX", .mic),
        ("DJI-MIC2-ABC123", .mic2), ("DJI Mic 3-ABC123", .mic3),
    ]
    #expect(names.count == Microphone.allCases.count)
    for (name, model) in names {
        #expect(Microphone.named(name) == model)
        #expect(Microphone.named(model.rawValue) == model)
        #expect(Receiver.matches(model.rawValue + " RX"))
        #expect(MiniName.matches(name) == (model == .mini || model == .mini2))
        #expect(InputPriority.eligible(name: name, transport: kAudioDeviceTransportTypeBluetooth) == (model != .mic))
    }
    for name in ["DJI Mic 4", "DJI Mic 2S", "DJI Mic Mini 2S - 1234", "Mic Mini", "DJI Camera", "Wireless Mic RX 2"] {
        #expect(!Receiver.matches(name))
        #expect(!MiniName.matches(name))
    }
    #expect(Receiver.matches("Wireless Microphone RX"))
    #expect(Receiver.matches("DJI Mic Series Mobile Receiver"))
}

@MainActor @Test func receiverPortAndProductMustBeUnambiguous() {
    let known: [(UInt32, ReceiverFamily)] = [(0x4008, .legacy), (0x4011, .mini), (0x4015, .multi), (0x4115, .quad)]
    for (product, family) in known {
        var inventory = USB.Inventory.missing
        inventory.include(vendor: 0x1234, product: product, name: "DJI Mic RX", location: 42)
        #expect(inventory == .missing)
        inventory.include(vendor: 0x2ca3, product: product, name: nil, location: 42)
        #expect(inventory.family == family)
        #expect(inventory.buttonEndpoint?.port == 42 && inventory.buttonEndpoint?.product == product)
        inventory.include(vendor: 0x2ca3, product: 0x4015, name: nil, location: 44)
        #expect(inventory == .multiple && inventory.buttonEndpoint == nil && !inventory.attached)
    }
    var unknown = USB.Inventory.missing
    unknown.include(vendor: 0x2ca3, product: 0x4422, name: "DJI Camera", location: 42)
    #expect(unknown == .missing)
    unknown.include(vendor: 0x2ca3, product: 0x4422, name: "DJI Mic 2", location: 42)
    #expect(unknown.attached && unknown.family == .named && unknown.buttonEndpoint == nil)
    #expect(unknown.summary == "DJI USB RX (4422)")
    var noPort = USB.Inventory.missing
    noPort.include(vendor: 0x2ca3, product: 0x4011, name: nil, location: 0)
    #expect(noPort.attached && noPort.buttonEndpoint == nil)
    #expect(USB.Inventory.single(location: 42, product: 0x4011, family: .mini)
        != USB.Inventory.single(location: 42, product: 0x4015, family: .multi))
    #expect(USB.Inventory.single(location: 42, product: 0x4015, family: .mini).buttonEndpoint == nil)
}

@MainActor @Test func inputPriorityRequiresOnePhysicalCandidate() {
    #expect(InputPriority.eligible(name: "DJI Mic Mini 2-ABC123", transport: kAudioDeviceTransportTypeBluetooth))
    #expect(InputPriority.eligible(name: "Wireless Mic Rx", transport: kAudioDeviceTransportTypeUSB))
    #expect(!InputPriority.eligible(name: "DJI Mic Mini", transport: kAudioDeviceTransportTypeVirtual))
    #expect(!InputPriority.eligible(name: "External Mic", transport: kAudioDeviceTransportTypeUSB))
    #expect(InputPriority.target([41], current: 11) == 41)
    #expect(InputPriority.target([41, 42], current: 11) == nil)
    #expect(InputPriority.target([41], current: 41) == nil)
    #expect(InputPriority.target([], current: 11) == nil)
}

@MainActor @Test func inputPriorityLeavesNonDJIAudioAlone() {
    #expect(InputPriority.isMicOutput(name: "DJI Mic Mini 2-123ABC", transport: kAudioDeviceTransportTypeBluetooth))
    #expect(!InputPriority.isMicOutput(name: "AirPods Pro", transport: kAudioDeviceTransportTypeBluetooth))
    #expect(!InputPriority.isMicOutput(name: "F27G50Q", transport: kAudioDeviceTransportTypeHDMI))
    #expect(!InputPriority.isMicOutput(name: "DJI Mic Mini 2-123ABC", transport: kAudioDeviceTransportTypeUSB))
    #expect(InputPriority.isMicOutput(name: "DJI Mic Mini 2S-123ABC", transport: kAudioDeviceTransportTypeBluetooth))
    #expect(!InputPriority.isMicOutput(name: "PressMic 听写麦克风", transport: kAudioDeviceTransportTypeVirtual))
    #expect(Set(InputPriority.selectors).count == 3)
}
private let ready = AudioRoutes.Snapshot(
    virtualID: 17, virtualWritable: true, virtualRunning: true, receiver: receiver, component: .ready)

@Test func onlyAnExplicitReaderCanStartAudio() {
    for enabled in [true, false] {
        for running in [true, false] {
            for writable in [true, false] {
                for bt in [true, false] {
                    for attached in [true, false] {
                        for permitted in [true, false] {
                            for preference in Preference.allCases {
                                var snapshot = ready
                                snapshot.virtualRunning = running
                                snapshot.virtualWritable = writable
                                let route = snapshot.route(
                                    preference: preference, bluetoothLive: bt,
                                    usbAttached: attached, microphoneAllowed: permitted, enabled: enabled)
                                let demanded = enabled && running && writable && preference != .usbDirect
                                if !demanded { #expect(route == nil) }
                                if let route {
                                    #expect(route.device == 17)
                                    switch route.source {
                                    case .bluetooth:
                                        #expect(bt && preference != .usb)
                                    case .usb(let device):
                                        #expect(device == receiver)
                                        #expect(attached && permitted && preference != .bluetooth)
                                        #expect(!bt || preference == .usb)
                                    }
                                }
                                if demanded {
                                    let possible =
                                        (bt && preference != .usb)
                                        || (attached && permitted && preference != .bluetooth)
                                    #expect((route != nil) == possible)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Test func fallbackStaysOnTheSameVirtualDevice() {
    var route = ready
    let bt = AudioRoute(device: 17, source: .bluetooth)
    let usb = AudioRoute(device: 17, source: .usb(receiver))
    func current(_ online: Bool) -> AudioRoute? {
        route.route(
            preference: .automatic, bluetoothLive: online, usbAttached: true,
            microphoneAllowed: true, enabled: true)
    }
    #expect(current(true) == bt)
    route.hfpRunning = true
    #expect(current(true) == usb)
    route.hfpRunning = false
    #expect(current(false) == usb)
    route.receiver = nil
    #expect(current(false) == nil)
    route.receiver = receiver
    #expect(current(false) == usb)
    #expect(current(true) == bt)
    route.virtualRunning = false
    #expect(current(true) == nil)
    route.virtualRunning = true
    route.virtualID = nil
    #expect(current(true) == nil)
}

@Test func onlyReceiverNamesMatch() {
    #expect(Receiver.matches("Wireless Mic Rx"))
    #expect(Receiver.matches("DJI Mic Mini"))
    #expect(!Receiver.matches("MacBook Air Microphone"))
    #expect(!Receiver.matches("Virtual Wireless Mic Rx"))
    #expect(!Receiver.matches("PressMic 听写麦克风"))
    #expect(!Receiver.matches("DJI Mic Mini 2 - 123"))
}

@Test func directUSBNeedsAReceiverAndButtonButNoDriverAndNeverForwardsAudio() {
    var direct = AudioRoutes.Snapshot(receiver: receiver)
    #expect(Preference.usbDirect.select(bluetooth: true, usb: true) == .usb)
    #expect(Preference.usbDirect.select(bluetooth: true, usb: false) == nil)
    #expect(direct.canTrigger(.usb, preference: .usbDirect, microphoneAllowed: false, forwarding: false))
    for link: Link? in [nil, .bluetooth] {
        #expect(!direct.canTrigger(link, preference: .usbDirect, microphoneAllowed: true, forwarding: true))
    }
    #expect(!direct.canTrigger(.usb, preference: .usb, microphoneAllowed: true, forwarding: false))
    direct.receiver = nil
    #expect(!direct.canTrigger(.usb, preference: .usbDirect, microphoneAllowed: true, forwarding: true))
    #expect(ready.route(preference: .usbDirect, bluetoothLive: true, usbAttached: true,
                        microphoneAllowed: true, enabled: true) == nil)
}

@Test func unknownOrStaleDriversFailClosedEvenIfCoreAudioHasTheUID() {
    let checks: [(InputComponent.Disk, Bool, String?, Bool, InputComponent)] = [
        (.missing, true, VM_DRIVER_VERSION, true, .missing),
        (.damaged, true, VM_DRIVER_VERSION, true, .damaged),
        (.mismatch, true, VM_DRIVER_VERSION, true, .mismatch),
        (.installed, false, nil, false, .unloaded),
        (.installed, true, "2.0.0", true, .stale),
        (.installed, true, nil, true, .stale),
        (.installed, true, VM_DRIVER_VERSION, false, .unavailable),
        (.installed, true, VM_DRIVER_VERSION, true, .ready),
    ]
    for (disk, loaded, version, writable, expected) in checks {
        var snapshot = ready
        snapshot.component = InputComponent.resolve(disk: disk, loaded: loaded, version: version, writable: writable)
        #expect(snapshot.component == expected)
        for bluetooth in [true,false] {
            let route = snapshot.route(preference: .automatic, bluetoothLive: bluetooth, usbAttached: true,
                                      microphoneAllowed: true, enabled: true)
            #expect((route != nil) == (expected == .ready))
        }
    }
}

@MainActor @Test func multipleUSBReceiversCannotStartAudio() {
    for inventory in [USB.Inventory.missing, .multiple, .single(location: nil, product: 0x4011, family: .mini),
                      .single(location: 0x14200000, product: 0x4011, family: .mini)] {
        let route = ready.route(
            preference: .usb, bluetoothLive: false, usbAttached: inventory.attached,
            microphoneAllowed: true, enabled: true)
        switch inventory {
        case .missing, .multiple:
            #expect(route == nil)
        case .single:
            // HID needs the port identity. A uniquely resolved audio UID
            // remains usable independently of access to button reports.
            #expect(route?.source == .usb(receiver))
        }
    }
}
