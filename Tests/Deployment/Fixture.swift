import Darwin
import Foundation

// Compiled only for verification. Use real, signed apps in a temporary
// directory. Fault injection replaces privileged operations and login items.
@MainActor func exerciseDeployment() throws {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    let previous = root.appendingPathComponent("fixture.noindex/DouKey.app")
    let target = root.appendingPathComponent("example.noindex/DouKey.app")
    let version = CommandLine.arguments[1]
    enum Failure: Error { case cancelled, unexpected }

    // Failed first install leaves no app. A failed upgrade restores the old
    // version byte-for-byte. Authorization denial on removal leaves it intact.
    func fail(_ version: String) throws { throw Failure.cancelled }
    var launches: [URL] = []
    func open(_ url: URL) { launches.append(url) }
    do {
        try install(target, version: version, onFreshInstall: open, applyDriver: fail)
        throw Failure.unexpected
    } catch Failure.cancelled {}
    guard !fm.fileExists(atPath: target.path), launches.isEmpty else { throw Failure.unexpected }
    try install(
        target, version: version, onFreshInstall: open,
        applyDriver: { _ in
            guard launches.isEmpty else { throw Failure.unexpected }
        })
    guard launches == [target], fm.fileExists(atPath: target.path) else { throw Failure.unexpected }
    try install(target, version: version, onFreshInstall: open, applyDriver: { _ in })
    guard launches == [target] else { throw Failure.unexpected }
    try fm.removeItem(at: target)
    let legacy = target.deletingLastPathComponent().appendingPathComponent("PressMic.app")
    try fm.copyItem(at: previous, to: legacy)
    do { try install(target, version: version, applyDriver: fail); throw Failure.unexpected }
    catch Failure.cancelled {}
    guard fm.contentsEqual(atPath: previous.path, andPath: legacy.path),
        !fm.fileExists(atPath: target.path) else { throw Failure.unexpected }
    try install(target, version: version, onFreshInstall: open, applyDriver: { _ in })
    guard !fm.fileExists(atPath: legacy.path), fm.fileExists(atPath: target.path),
        launches == [target] else { throw Failure.unexpected }
    try fm.copyItem(at: previous, to: legacy)
    do {
        try install(target, version: version, applyDriver: fail)
        throw Failure.unexpected
    } catch let problem where String(describing: problem).contains("PressMic.app 和 DouKey.app") {}
    guard fm.contentsEqual(atPath: previous.path, andPath: legacy.path),
        !fm.contentsEqual(atPath: previous.path, andPath: target.path) else { throw Failure.unexpected }
    try fm.removeItem(at: target)
    try fm.moveItem(at: legacy, to: target)
    do { try install(target, version: version, applyDriver: fail); throw Failure.unexpected } catch Failure.cancelled
    {}
    guard fm.contentsEqual(atPath: previous.path, andPath: target.path) else { throw Failure.unexpected }
    try install(target, version: version, onFreshInstall: open, applyDriver: { _ in })
    guard !fm.contentsEqual(atPath: previous.path, andPath: target.path), launches == [target]
    else { throw Failure.unexpected }
    var loginRemoved = false
    do {
        try uninstall(target, removeInput: { throw Failure.cancelled }, unregister: { _ in loginRemoved = true })
        throw Failure.unexpected
    } catch Failure.cancelled {}
    guard !loginRemoved && fm.fileExists(atPath: target.path) else { throw Failure.unexpected }
    try uninstall(target, removeInput: {}, unregister: { _ in loginRemoved = true })
    guard loginRemoved, !fm.fileExists(atPath: target.path) else { throw Failure.unexpected }
    print("PASS: app deployment, first launch, rollback, uninstall and verification")
}
