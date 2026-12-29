import Foundation

/// Product names are hints for native audio, never proof of a button protocol.
public enum Microphone: String, CaseIterable, Sendable {
    case mini = "DJI Mic Mini"
    case mini2 = "DJI Mic Mini 2"
    case mini2S = "DJI Mic Mini 2S"
    case mic = "DJI Mic"
    case mic2 = "DJI Mic 2"
    case mic3 = "DJI Mic 3"

    public static func named(_ name: String) -> Self? {
        let text = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        // A longer model prefix must win, including 2S vs 2.
        for model in [Self.mini2S, .mini2, .mini, .mic3, .mic2, .mic] {
            let base = model.rawValue.lowercased()
            let compact = base.replacingOccurrences(of: " ", with: "")
            for prefix in [base, compact, "dji-" + compact.dropFirst(3)] where text.hasPrefix(prefix) {
                let rest = text.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
                if rest.isEmpty || rest == "rx" || rest == "receiver" { return model }
                let suffix: Substring
                if rest.first == "(", rest.last == ")" {
                    suffix = rest.dropFirst().dropLast()
                } else if rest.first == "-" || rest.first == "_" {
                    suffix = rest.dropFirst()
                } else { continue }
                let id = suffix.trimmingCharacters(in: .whitespaces).utf8
                if id.count == 6 && id.allSatisfy({ (48...57).contains($0) || (97...122).contains($0) }) {
                    return model
                }
            }
        }
        return nil
    }

    public static func isReceiverName(_ name: String) -> Bool {
        let value = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return ["wireless mic rx", "wireless microphone rx", "dji mic series mobile receiver"].contains(value)
            || named(value) != nil
    }

    public var nativeBluetooth: Bool { self != .mic }
}

/// These IDs identify receiver families, not transmitter models.
/// The USB HID collection and the audio stream must be checked separately.
public enum ReceiverFamily: String, Sendable {
    case legacy = "DJI Mic RX"
    case mini = "Mini / Mini 2 / Mobile RX"
    case multi = "Mic 3 / Mini 2S"
    case quad = "Mic 3 / Mini 2S · 四声道"
    case named = "DJI USB RX"

    public static func identify(vendor: UInt32, product: UInt32, name: String?) -> Self? {
        guard vendor == Shutter.vendor, product > 0, product <= UInt16.max else { return nil }
        switch product {
        case 0x4008: return .legacy
        case 0x4011: return .mini
        case 0x4015: return .multi
        case 0x4115: return .quad
        default:
            // Unknown firmware may still expose a named USB audio receiver.
            // It is eligible for audio, never for exclusive button capture.
            guard let name, Microphone.isReceiverName(name) else { return nil }
            return .named
        }
    }

    public var allowsButtonMatching: Bool { self != .named }
}
