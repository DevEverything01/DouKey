import CoreAudio
import Foundation
import MicAudio
import RemoteCore

/// A hardware identity. Never resolve the receiver through the current default.
nonisolated struct Receiver: Equatable, Sendable {
    let uid: String
    let name: String

    static func matches(_ name: String) -> Bool {
        Microphone.isReceiverName(name)
    }
}

nonisolated struct AudioRoute: Equatable, Sendable {
    enum Source: Equatable, Sendable { case bluetooth, usb(Receiver) }
    let device: AudioDeviceID
    let source: Source
}

/// Observes audio state. The optional routing policy lives in InputPriority.
final class AudioRoutes {
    private var component = ComponentCache()
    private let system = AudioHardwareSystem.shared
    private var observing: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var watched: Set<AudioObjectID> = []
    private var watchingPriority = false
    var onChange: () -> Void = {}
    var onRestart: () -> Void = {}
    var observingAll: Bool { observing.count == watched.count + 2 + (watchingPriority ? InputPriority.selectors.count : 0) }

    nonisolated struct Snapshot: Equatable, Sendable {
        var virtualID: AudioDeviceID?
        var virtualWritable = false
        var virtualRunning = false
        var receiver: Receiver?
        var nativeBluetooth: [String] = []
        var hfpRunning = false
        var component: InputComponent = .missing
        var inputReady: Bool { component == .ready && virtualID != nil && virtualWritable }
        var bluetoothAvailable: Bool { inputReady && !hfpRunning }

        func canTrigger(_ link: Link?, preference: Preference, microphoneAllowed: Bool, forwarding: Bool) -> Bool {
            if preference == .usbDirect { return link == .usb && receiver != nil }
            guard inputReady else { return false }
            switch link {
            case .bluetooth: return preference.usesBluetooth && bluetoothAvailable
            case .usb:
                return preference != .bluetooth && microphoneAllowed && receiver != nil && (!virtualRunning || forwarding)
            case nil: return false
            }
        }

        /// An open button channel is useful even with no audio client.
        /// An audio client conversely does not need HID or Accessibility access.
        func route(
            preference: Preference, bluetoothLive: Bool, usbAttached: Bool, microphoneAllowed: Bool,
            enabled: Bool
        ) -> AudioRoute? {
            guard preference != .usbDirect, enabled, virtualRunning, inputReady, let virtualID else { return nil }
            if preference.usesBluetooth, bluetoothLive, !hfpRunning {
                return AudioRoute(device: virtualID, source: .bluetooth)
            }
            if preference != .bluetooth, usbAttached, microphoneAllowed, let receiver {
                return AudioRoute(device: virtualID, source: .usb(receiver))
            }
            return nil
        }
    }

    private(set) var state = Snapshot()

    private func observe(_ id: AudioObjectID, selector: AudioObjectPropertySelector) {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self, !self.observing.isEmpty else { return }
                if selector == kAudioHardwarePropertyServiceRestarted {
                    self.stop()
                    self.onRestart()
                } else {
                    self.onChange()
                }
            }
        }
        if AudioObjectAddPropertyListenerBlock(id, &address, .main, listener) == noErr {
            observing.append((id, address, listener))
        }
    }

    func stop() {
        for (id, var address, listener) in observing {
            AudioObjectRemovePropertyListenerBlock(id, &address, .main, listener)
        }
        observing.removeAll()
        watched = []
        watchingPriority = false
    }

    func update(observeChanges: Bool, force: Bool, preferDJI: Bool, usbAttached: Bool) {
        // Fail closed on loss of the audio service. An old route must not
        // retain a decoder or a capture session after its device disappears.
        let devices = (try? system.devices) ?? []
        let matches = devices.filter {
            (try? $0.transportType) == kAudioDeviceTransportTypeVirtual && (try? $0.uid) == VM_DEVICE_UID
        }
        let virtual = matches.count == 1 ? matches.first : nil
        let receivers: [Receiver] = devices.compactMap { device in
            guard (try? device.transportType) == kAudioDeviceTransportTypeUSB,
                let name = try? device.name, Receiver.matches(name),
                let uid = try? device.uid, !uid.isEmpty,
                (try? device.inputStreamConfiguration.isEmpty) == false
            else { return nil }
            return Receiver(uid: uid, name: name)
        }
        let hfp = devices.filter {
            guard let transport = try? $0.transportType,
                [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(transport),
                let name = try? $0.name
            else { return false }
            return MiniName.matches(name)
        }
        var updated = Snapshot()
        updated.nativeBluetooth = devices.compactMap { device -> String? in
            guard let transport = try? device.transportType,
                [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(transport),
                let name = try? device.name, let model = Microphone.named(name),
                model.nativeBluetooth, !MiniName.matches(name),
                (try? device.inputStreamConfiguration.isEmpty) == false else { return nil }
            return name
        }.sorted()
        if let virtual {
            updated.virtualID = virtual.id
            let address = AudioObjectPropertyAddress(
                mSelector: AudioObjectPropertySelector(VM_PCM), mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            updated.virtualWritable = (try? virtual.isPropertySettable(address: address)) == true
            updated.virtualRunning = (try? virtual.isRunningInAProcess) == true
        }
        if usbAttached, receivers.count == 1 { updated.receiver = receivers[0] }
        updated.hfpRunning = hfp.contains { (try? $0.isRunningInAProcess) == true }
        updated.component = InputComponent.resolve(
            disk: component.disk(force: force), loaded: virtual != nil,
            version: virtual.flatMap { InputComponent.loadedVersion($0.id) }, writable: updated.virtualWritable)
        let watch = Set(hfp.map(\.id) + [virtual?.id].compactMap { $0 })
        if !observeChanges {
            stop()
        } else if !observingAll || watch != watched || watchingPriority != preferDJI {
            stop()
            watched = watch
            watchingPriority = preferDJI
            observe(system.id, selector: kAudioHardwarePropertyDevices)
            observe(system.id, selector: kAudioHardwarePropertyServiceRestarted)
            if preferDJI {
                for selector in InputPriority.selectors { observe(system.id, selector: selector) }
            }
            for id in watch { observe(id, selector: kAudioDevicePropertyDeviceIsRunningSomewhere) }
        }
        if observeChanges && preferDJI { InputPriority.apply(devices: devices, usbUID: updated.receiver?.uid) }
        state = updated
    }
}
