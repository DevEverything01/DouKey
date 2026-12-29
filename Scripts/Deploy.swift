// One-shot installer. All changes outside the app are confined to the PressMic audio component.
import AppKit
import CoreAudio
import CryptoKit
import Darwin
import Foundation
import Security

private let files = FileManager.default
private let bundleID = "local.pressmic"
private let inputID = "local.pressmic.input"
private let inputUID = "local.pressmic.input.v2"
private let name = "PressMic.app"
private let driver = URL(fileURLWithPath: "/Library/Audio/Plug-Ins/HAL/PressMicInput.driver")
private let resources = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.deletingLastPathComponent()

// Deploy runs outside the bundle. Keep text in its native authorization
// sheet local to the signed executable, separate from the fixed command.
private enum InputMessage {
    case install, remove

    var text: String {
        let languages = ["en", "zh-Hans", "ja", "ko"]
        return switch (self, Bundle.preferredLocalizations(from: languages).first) {
        case (.install, "zh-Hans"): "安装或更新「PressMic 听写麦克风」。不会重启音频服务，系统可能需要稍后重启 Mac。"
        case (.install, "ja"): "音声入力用マイクをインストールまたは更新します。オーディオサービスは再起動しません。後で Mac の再起動が必要な場合があります。"
        case (.install, "ko"): "받아쓰기 마이크를 설치하거나 업데이트합니다. 오디오 서비스는 재시작하지 않습니다. 나중에 Mac을 재시동해야 할 수 있습니다."
        case (.install, _):
            "Install or update the dictation mic without restarting audio services. You may need to restart your Mac later."
        case (.remove, "zh-Hans"): "移除「PressMic 听写麦克风」和安装收据。不会重启音频服务。"
        case (.remove, "ja"): "音声入力用マイクとインストール記録を削除します。オーディオサービスは再起動しません。"
        case (.remove, "ko"): "받아쓰기 마이크와 설치 기록을 삭제합니다. 오디오 서비스는 재시작하지 않습니다."
        case (.remove, _): "Remove the dictation mic and its installation receipt without restarting audio services."
        }
    }
}

private struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

@MainActor private func status(_ message: String) {
    print(message)
    fflush(stdout)
}
@MainActor private func present(_ item: URL) -> Bool {
    var info = stat()
    return lstat(item.path, &info) == 0
}

@MainActor private func check(_ item: URL, id: String, version: String? = nil) throws {
    guard item.standardizedFileURL.path == item.resolvingSymlinksInPath().path,
        let data = try? Data(contentsOf: item.appendingPathComponent("Contents/Info.plist")),
        let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
        plist["CFBundleIdentifier"] as? String == id,
        let release = plist["CFBundleShortVersionString"] as? String,
        version == nil || release == version
    else {
        throw Failure("Unexpected component or version at " + item.lastPathComponent)
    }
    var code: SecStaticCode?
    guard SecStaticCodeCreateWithPath(item as CFURL, [], &code) == errSecSuccess, let code,
        SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), nil) == errSecSuccess
    else { throw Failure("Signature check failed for " + item.lastPathComponent) }
}

@discardableResult
@MainActor private func run(_ binary: String, _ arguments: [String], quiet: Bool = false) throws -> String {
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: binary)
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = output
    if quiet { process.standardError = FileHandle.nullDevice }
    try process.run()
    let bytes = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw Failure(
            binary == "/usr/bin/osascript"
                ? "Authorization cancelled or system installation failed."
                : "Operation failed: " + URL(fileURLWithPath: binary).lastPathComponent)
    }
    return String(decoding: bytes, as: UTF8.self)
}

@MainActor private func verifyIdle() throws {
    guard let input = try AudioHardwareSystem.shared.device(forUID: inputUID) else { return }
    guard try input.uid == inputUID else { throw Failure("Could not identify the dictation input.") }
    if try input.isRunningInAProcess {
        throw Failure("INPUT_BUSY: Stop using the dictation mic and try again.")
    }
}

@MainActor private func permission(_ prompt: String, command: String) throws {
    // No Apple event goes to another app. macOS handles authentication.
    // Only fixed system operations are authorized. No password crosses this process.
    let program = """
        on run values
            do shell script (item 2 of values) with prompt (item 1 of values) with administrator privileges
        end run
        """
    try run("/usr/bin/osascript", ["-e", program, prompt, command])
}

@MainActor private func digest(_ url: URL) throws -> String {
    let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
    return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
}

// The driver path is never provided by a caller. Refuse foreign bundles or
// redirects. A damaged copy with a matching receipt can be repaired.
@MainActor private func ownedDriver() throws {
    if !present(driver) { return }
    let info = driver.appendingPathComponent("Contents/Info.plist")
    guard driver.resolvingSymlinksInPath().path == driver.path else {
        throw Failure("Refusing a redirected HAL path.")
    }
    if present(info),
        let id = try? run("/usr/bin/plutil", ["-extract", "CFBundleIdentifier", "raw", info.path], quiet: true)
    {
        guard id.trimmingCharacters(in: .whitespacesAndNewlines) == inputID else {
            throw Failure("A different driver owns the destination. No changes made.")
        }
    } else if (try? run("/usr/sbin/pkgutil", ["--pkg-info", inputID + ".pkg"], quiet: true)) == nil {
        throw Failure("Unknown item at the driver destination. No changes made.")
    }
}

@MainActor private func installDriver(_ expected: String) throws {
    try ownedDriver()
    if (try? check(driver, id: inputID, version: expected)) != nil {
        status("HAL unchanged · " + expected)
        return
    }
    let pkg = resources.appendingPathComponent("PressMicInput.pkg")
    let hash = try digest(pkg)
    guard
        try String(contentsOf: resources.appendingPathComponent("Package.sha256"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines) == hash
    else { throw Failure("Local package checksum mismatch.") }
    let package = "'" + pkg.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    // Recheck the exact package bytes in a private, root-owned directory.
    // The package has a single HAL bundle, with no install or restart scripts.
    try verifyIdle()
    status("Installing audio component · " + expected)
    try permission(
        InputMessage.install.text,
        command: """
            set -eu
            export PATH=/usr/bin:/bin:/usr/sbin:/sbin
            d=$(/usr/bin/mktemp -d /tmp/pressmic-input.XXXXXXXX)
            trap '/bin/rm -rf "$d"' EXIT
            /bin/cp \(package) "$d/input.pkg"
            actual=$(/usr/bin/shasum -a 256 "$d/input.pkg")
            test "${actual%% *}" = '\(hash)'
            /usr/sbin/installer -pkg "$d/input.pkg" -target /
            """)
    try check(driver, id: inputID, version: expected)
}

@MainActor private func removeDriver() throws {
    try ownedDriver()
    let receipt = (try? run("/usr/sbin/pkgutil", ["--pkg-info", inputID + ".pkg"], quiet: true)) != nil
    if !present(driver) && !receipt { return }
    try verifyIdle()
    try permission(
        InputMessage.remove.text,
        command: """
            set -eu
            target=/Library/Audio/Plug-Ins/HAL/PressMicInput.driver
            test ! -L "$target"
            if id=$(/usr/bin/plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist" 2>/dev/null); then
                test "$id" = local.pressmic.input
            elif [ -e "$target" ]; then
                /usr/sbin/pkgutil --pkg-info local.pressmic.input.pkg >/dev/null
            fi
            /bin/rm -rf "$target"
            if /usr/sbin/pkgutil --pkg-info local.pressmic.input.pkg >/dev/null 2>&1; then
                /usr/sbin/pkgutil --forget local.pressmic.input.pkg
            fi
            """)
    guard !present(driver) else { throw Failure("The driver could not be removed.") }
    status("HAL removed. If still listed, restart your Mac when convenient.")
}

@MainActor private func stopIfRunning(_ paths: [String]) throws -> URL? {
    let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        .filter { paths.contains($0.bundleURL?.path ?? "") && !$0.isTerminated }
    guard let app = apps.first, let url = app.bundleURL else { return nil }
    guard apps.count == 1, app.terminate() else { throw Failure("Please quit the app before continuing.") }
    for _ in 0..<100 {
        if app.isTerminated { return url }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
    throw Failure("The app is busy. Please try again when idle.")
}

@MainActor private func reopen(_ url: URL) {
    do { try run("/usr/bin/open", ["-g", url.path, "--args", "--background"]) } catch {
        status("Open the application from Finder to resume.")
    }
}

@MainActor func install(
    _ app: URL, version: String,
    onFreshInstall: (@MainActor (URL) -> Void)? = nil,
    applyDriver: @MainActor (String) throws -> Void = installDriver
) throws {
    let inputVersion = try String(contentsOf: resources.appendingPathComponent("Driver.version"), encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    let folder = app.deletingLastPathComponent()
    let stage = folder.appendingPathComponent(".pressmic-install-" + UUID().uuidString + ".noindex")
    try files.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    var preserveBackup = false
    defer { if !preserveBackup { try? files.removeItem(at: stage) } }
    let prepared = stage.appendingPathComponent(name)
    try run("/usr/bin/ditto", ["-x", "-k", resources.appendingPathComponent("Application.zip").path, stage.path])
    try check(prepared, id: bundleID, version: version)
    let replace = present(app)
    if replace { try check(app, id: bundleID) }
    if replace, (try? check(driver, id: inputID, version: inputVersion)) != nil,
        files.contentsEqual(atPath: app.path, andPath: prepared.path)
    {
        status("Application and HAL already verified · " + version)
        return
    }
    try verifyIdle()
    let running = try stopIfRunning([app.path])
    var committed = false
    defer {
        if let running {
            reopen(committed ? app : running)
        } else if committed && !replace {
            onFreshInstall?(app)
        }
    }
    try verifyIdle()
    let flags = UInt32(replace ? RENAME_SWAP : RENAME_EXCL)
    guard renamex_np(prepared.path, app.path, flags) == 0 else {
        throw Failure("Could not replace app. Check Applications permissions and disk space.")
    }
    do {
        try check(app, id: bundleID, version: version)
        try applyDriver(inputVersion)
    } catch {
        // Roll back the app on cancellation, disk failure or rejected package.
        let recovered =
            replace ? renamex_np(prepared.path, app.path, UInt32(RENAME_SWAP)) : rename(app.path, prepared.path)
        if recovered != 0 {
            preserveBackup = true
            throw Failure("The system could not restore the previous application. Check Applications permissions.")
        }
        throw error
    }
    committed = true
    status("Application verified · " + version)
    if let device = try? AudioHardwareSystem.shared.device(forUID: inputUID), (try? device.uid) == inputUID {
        var key = AudioObjectPropertyAddress(
            mSelector: 0x766d7672, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var len = UInt32(MemoryLayout.size(ofValue: value))
        if AudioObjectHasProperty(device.id, &key),
            AudioObjectGetPropertyData(device.id, &key, 0, nil, &len, &value) == noErr,
            let loaded = value?.takeRetainedValue(), loaded as String == inputVersion
        {
            status("Core Audio loaded · " + inputVersion)
            return
        }
    }
    status("Installed on disk. Restart your Mac when convenient to load the audio component.")
}

@MainActor private func openDevice(_ app: URL) {
    // Opening a window is best effort. A GUI failure must not roll back
    // the successfully verified installation or start a second instance.
    do {
        try run("/usr/bin/open", [app.path, "--args", "--first-install"])
    } catch {
        status("Open PressMic from Applications to finish setup.")
    }
}

@MainActor private func removeLogin(_ binary: URL) {
    _ = try? run(binary.path, ["--remove-login"], quiet: true)
}

@MainActor func uninstall(
    _ app: URL, removeInput: @MainActor () throws -> Void = removeDriver,
    unregister: @MainActor (URL) -> Void = removeLogin
) throws {
    if present(app) { try check(app, id: bundleID) }
    try verifyIdle()
    let running = try stopIfRunning([app.path])
    do {
        try removeInput()
        if present(app) {
            let binary = app.appendingPathComponent("Contents/MacOS/PressMic")
            unregister(binary)
            try files.removeItem(at: app)
        }
    } catch {
        if let running { reopen(running) }
        throw error
    }
}

@MainActor private func main() throws {
    guard getuid() != 0, geteuid() != 0 else { throw Failure("Run installation as a normal user.") }
    let args = CommandLine.arguments
    guard args.count >= 3 else { throw Failure("Missing deployment arguments.") }
    let folder = URL(fileURLWithPath: args[2], isDirectory: true).standardizedFileURL
    let app = folder.appendingPathComponent(name)
    switch args[1] {
    case "install" where args.count == 4 && folder.path == "/Applications":
        try install(app, version: args[3], onFreshInstall: openDevice)
    case "uninstall" where args.count == 3 && folder.path == "/Applications": try uninstall(app)
    default: throw Failure("Invalid deployment operation.")
    }
}

do {
    #if DEPLOYMENT_TEST
        try exerciseDeployment()
    #else
        try main()
    #endif
} catch {
    FileHandle.standardError.write(Data(("Installation error: " + String(describing: error) + "\n").utf8))
    exit(1)
}
