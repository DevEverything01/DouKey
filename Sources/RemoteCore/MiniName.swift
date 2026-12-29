import Foundation

/// Require the observed six-character suffix for Mini 2. A supported
/// name still needs one standard SPP record and checked status reports.
public enum MiniName {
    public static func matches(_ name: String) -> Bool {
        generation(name) != nil
    }

    public enum Generation: Sendable { case original, second }

    public static func generation(_ name: String) -> Generation? {
        let label = name.lowercased().trimmingCharacters(in: .whitespaces)
        for prefix in ["dji mic mini 2", "djimicmini2", "dji mic mini", "djimicmini"] where label.hasPrefix(prefix) {
            let model: Generation = prefix.hasSuffix("2") ? .second : .original
            let rest = label.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            if rest.isEmpty { return model == .original ? model : nil }
            let id: Substring
            if rest.first == "(", rest.last == ")" {
                id = rest.dropFirst().dropLast()
            } else if rest.first == "-" || rest.first == "_" {
                id = rest.dropFirst()
            } else {
                return nil
            }
            let code = id.trimmingCharacters(in: .whitespaces).utf8
            guard code.count == 6, code.allSatisfy({ (48...57).contains($0) || (97...122).contains($0) })
            else { return nil }
            return model
        }
        return nil
    }
}
