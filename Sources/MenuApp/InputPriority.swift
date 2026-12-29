import CoreAudio
import Foundation
import RemoteCore

/// Opt-in routing only. Never open a device or start audio I/O.
enum InputPriority {
    static let selectors = [
        kAudioHardwarePropertyDefaultInputDevice,
        kAudioHardwarePropertyDefaultOutputDevice,
        kAudioHardwarePropertyDefaultSystemOutputDevice,
    ]

    static func eligible(name: String, transport: UInt32) -> Bool {
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE, kAudioDeviceTransportTypeUSB:
            if transport == kAudioDeviceTransportTypeUSB { return Receiver.matches(name) }
            return Microphone.named(name)?.nativeBluetooth == true
        default: return false
        }
    }

    static func target(_ candidates: [AudioDeviceID], current: AudioDeviceID?) -> AudioDeviceID? {
        guard candidates.count == 1, let id = candidates.first, id != current else { return nil }
        return id
    }

    static func isMicOutput(name: String, transport: UInt32) -> Bool {
        (transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE)
            && Microphone.named(name)?.nativeBluetooth == true
    }

    private static func restoreSpeakers(_ devices: [AudioHardwareDevice], system: AudioHardwareSystem) {
        func isMic(_ device: AudioHardwareDevice?) -> Bool {
            guard let device, let name = try? device.name, let kind = try? device.transportType else { return false }
            return isMicOutput(name: name, transport: kind)
        }
        guard let speakers = devices.first(where: {
            (try? $0.transportType) == kAudioDeviceTransportTypeBuiltIn
                && (try? $0.uid) == "BuiltInSpeakerDevice"
                && (try? $0.isAlive) == true && (try? $0.outputStreamConfiguration.isEmpty) == false
        }) else { return }
        // Read each setting at the point of use. Changing the first can
        // also update the system effects output. Leave other routes alone.
        if isMic(try? system.defaultOutputDevice) { try? system.setDefaultOutputDevice(speakers) }
        if isMic(try? system.defaultSoundEffectsDevice) { try? system.setDefaultSoundEffectsDevice(speakers) }
    }

    static func apply(devices: [AudioHardwareDevice], usbUID: String?) {
        let system = AudioHardwareSystem.shared
        restoreSpeakers(devices, system: system)
        let candidates = devices.filter {
            guard let name = try? $0.name, let transport = try? $0.transportType,
                eligible(name: name, transport: transport), (try? $0.isAlive) == true,
                (try? $0.inputStreamConfiguration.isEmpty) == false else { return false }
            if transport == kAudioDeviceTransportTypeUSB {
                guard let usbUID, (try? $0.uid) == usbUID else { return false }
            }
            return true
        }
        guard let id = target(candidates.map(\.id), current: try? system.defaultInputDevice?.id),
            let device = candidates.first(where: { $0.id == id }) else { return }
        try? system.setDefaultInputDevice(device)
    }
}
