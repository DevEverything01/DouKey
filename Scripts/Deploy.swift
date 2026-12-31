// One-shot installer. All changes outside the app are confined to the DouKey audio component.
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
private let name = "DouKey.app"
private let legacyName = "PressMic.app"
private let driver = URL(fileURLWithPath: "/Library/Audio/Plug-Ins/HAL/PressMicInput.driver")
private let resources = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.deletingLastPathComponent()

// Deploy runs outside the bundle. Keep text in its native authorization
// sheet local to the signed executable, separate from the fixed command.
private enum InputMessage {
    case install, remove

    var text: String {
        let languages = ["en", "zh-Hans", "ja", "ko"]
        return switch (self, Bundle.preferredLocalizations(from: languages).first) {
        case (.install, "zh-Hans"): "安装或更新「豆键听写麦克风」。不会重启音频服务，系统可能需要稍后重启 Mac。"
        case (.install, "ja"): "音声入力用マイクをインストールまたは更新します。オーディオサービスは再起動しません。後で Mac の再起動が必要な場合があります。"
        case (.install, "ko"): "받아쓰기 마이크를 설치하거나 업데이트합니다. 오디오 서비스는 재시작하지 않습니다. 나중에 Mac을 재시동해야 할 수 있습니다."
        case (.install, _):
            "Install or update the dictation mic without restarting audio services. You may need to restart your Mac later."
        case (.remove, "zh-Hans"): "移除「豆键听写麦克风」和安装收据。不会重启音频服务。"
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
        throw Failure("组件或版本不匹配，请检查 " + item.lastPathComponent)
    }
    var code: SecStaticCode?
    guard SecStaticCodeCreateWithPath(item as CFURL, [], &code) == errSecSuccess, let code,
        SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), nil) == errSecSuccess
    else { throw Failure("签名校验失败，请重新构建 " + item.lastPathComponent) }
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
                ? "授权已取消，或系统未能完成操作。"
                : "操作失败，未能执行 " + URL(fileURLWithPath: binary).lastPathComponent)
    }
    return String(decoding: bytes, as: UTF8.self)
}

@MainActor private func verifyIdle() throws {
    guard let input = try AudioHardwareSystem.shared.device(forUID: inputUID) else { return }
    guard try input.uid == inputUID else { throw Failure("无法确认虚拟麦克风，请检查驱动是否已加载。") }
    if try input.isRunningInAProcess {
        throw Failure("虚拟麦克风正被使用。请结束听写，退出占用它的应用后重试。")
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
        throw Failure("驱动安装路径指向其他位置。为避免误改，已停止操作。")
    }
    if present(info),
        let id = try? run("/usr/bin/plutil", ["-extract", "CFBundleIdentifier", "raw", info.path], quiet: true)
    {
        guard id.trimmingCharacters(in: .whitespacesAndNewlines) == inputID else {
            throw Failure("目标位置已有其他驱动，已停止操作。")
        }
    } else if (try? run("/usr/sbin/pkgutil", ["--pkg-info", inputID + ".pkg"], quiet: true)) == nil {
        throw Failure("无法确认目标位置的驱动属于豆键，已停止操作。")
    }
}

@MainActor private func installDriver(_ expected: String) throws {
    try ownedDriver()
    if (try? check(driver, id: inputID, version: expected)) != nil {
        status("麦克风驱动已是所需版本 · " + expected)
        return
    }
    let pkg = resources.appendingPathComponent("PressMicInput.pkg")
    let hash = try digest(pkg)
    guard
        try String(contentsOf: resources.appendingPathComponent("Package.sha256"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines) == hash
    else { throw Failure("驱动安装包校验失败，请重新构建后再试。") }
    let package = "'" + pkg.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    // Recheck the exact package bytes in a private, root-owned directory.
    // The package has a single HAL bundle, with no install or restart scripts.
    try verifyIdle()
    status("正在安装豆键听写麦克风 · " + expected)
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
    guard !present(driver) else { throw Failure("未能移除麦克风驱动，请检查系统授权后重试。") }
    status("驱动已移除。若豆包仍列出该麦克风，请稍后重启 Mac。")
}

@MainActor private func stopIfRunning(_ paths: [String]) throws -> URL? {
    let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        .filter { paths.contains($0.bundleURL?.path ?? "") && !$0.isTerminated }
    guard let app = apps.first, let url = app.bundleURL else { return nil }
    guard apps.count == 1, app.terminate() else { throw Failure("请先从菜单栏退出应用，再重试。") }
    for _ in 0..<100 {
        if app.isTerminated { return url }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
    throw Failure("应用仍在运行，请结束听写并退出后重试。")
}

@MainActor private func reopen(_ url: URL) {
    do { try run("/usr/bin/open", ["-g", url.path, "--args", "--background"]) } catch {
        status("请在访达中重新打开应用。")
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
    // Keep the original bundle ID and HAL path so upgrades retain preferences
    // and replace the existing virtual input instead of registering a second one.
    let legacy = folder.appendingPathComponent(legacyName)
    let migrating = present(legacy)
    if migrating && present(app) {
        throw Failure("检测到 PressMic.app 和 DouKey.app。请退出两者，并将旧版移出应用程序文件夹后重试。")
    }
    let existing = migrating ? legacy : app
    let replace = present(existing)
    if replace { try check(existing, id: bundleID) }
    if replace, !migrating, (try? check(driver, id: inputID, version: inputVersion)) != nil,
        files.contentsEqual(atPath: app.path, andPath: prepared.path)
    {
        status("应用和麦克风驱动均已安装并通过校验 · " + version)
        return
    }
    try verifyIdle()
    let running = try stopIfRunning([existing.path])
    var committed = false
    defer {
        if let running {
            reopen(committed ? app : running)
        } else if committed && !replace {
            onFreshInstall?(app)
        }
    }
    try verifyIdle()
    if migrating {
        guard renamex_np(legacy.path, app.path, UInt32(RENAME_EXCL)) == 0 else {
            throw Failure("无法将 PressMic.app 移到 DouKey.app。请检查文件夹权限及同名项目。")
        }
    }
    defer {
        if migrating && !committed && !preserveBackup,
            renamex_np(app.path, legacy.path, UInt32(RENAME_EXCL)) != 0 {
            status("旧版仍位于 DouKey.app。请检查应用程序文件夹。")
        }
    }
    let flags = UInt32(replace ? RENAME_SWAP : RENAME_EXCL)
    guard renamex_np(prepared.path, app.path, flags) == 0 else {
        throw Failure("无法替换应用。请检查「应用程序」文件夹的写入权限和可用磁盘空间。")
    }
    do {
        if migrating { try check(prepared, id: bundleID) }
        try check(app, id: bundleID, version: version)
        try applyDriver(inputVersion)
    } catch {
        // Roll back the app on cancellation, disk failure or rejected package.
        let recovered =
            replace ? renamex_np(prepared.path, app.path, UInt32(RENAME_SWAP)) : rename(app.path, prepared.path)
        if recovered != 0 {
            preserveBackup = true
            throw Failure("旧版恢复失败。请检查「应用程序」文件夹的写入权限。备份保留在 " + stage.path)
        }
        throw error
    }
    committed = true
    status("豆键已通过校验 · " + version)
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
            status("系统已加载麦克风驱动 · " + inputVersion)
            return
        }
    }
    status("安装完成。请稍后重启 Mac，加载「豆键听写麦克风」。")
}

@MainActor private func openDevice(_ app: URL) {
    // Opening a window is best effort. A GUI failure must not roll back
    // the successfully verified installation or start a second instance.
    do {
        try run("/usr/bin/open", [app.path, "--args", "--first-install"])
    } catch {
        status("请从「应用程序」打开豆键，完成设置。")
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
            let binary = app.appendingPathComponent("Contents/MacOS/DouKey")
            unregister(binary)
            try files.removeItem(at: app)
        }
    } catch {
        if let running { reopen(running) }
        throw error
    }
}

@MainActor private func main() throws {
    guard getuid() != 0, geteuid() != 0 else { throw Failure("请用普通账号运行安装器，无需 sudo。") }
    let args = CommandLine.arguments
    guard args.count >= 3 else { throw Failure("缺少安装参数，请按使用指南输入完整命令。") }
    let folder = URL(fileURLWithPath: args[2], isDirectory: true).standardizedFileURL
    let app = folder.appendingPathComponent(name)
    switch args[1] {
    case "install" where args.count == 4 && folder.path == "/Applications":
        try install(app, version: args[3], onFreshInstall: openDevice)
    case "uninstall" where args.count == 3 && folder.path == "/Applications": try uninstall(app)
    default: throw Failure("命令或安装目录有误，请按使用指南输入完整命令。")
    }
}

do {
    #if DEPLOYMENT_TEST
        try exerciseDeployment()
    #else
        try main()
    #endif
} catch {
    FileHandle.standardError.write(Data(("操作失败 · " + String(describing: error) + "\n").utf8))
    exit(1)
}
