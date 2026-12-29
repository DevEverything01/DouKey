#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-release}"
if [[ "$EUID" == 0 ]]; then echo 'Build with your regular account, without sudo.' >&2; exit 1; fi
if [[ "$(uname -m)" != arm64 || "$(sw_vers -productVersion | cut -d. -f1)" -lt 26 ]]; then
    echo 'Requires Apple silicon and macOS 26 or later.' >&2; exit 1
fi
# A /usr/bin/swiftc shim does not imply an installed SDK.
# Check before creating build products, without switching developer directories.
if ! xcode-select -p >/dev/null 2>&1; then
    echo 'Apple Command Line Tools are missing. Run xcode-select --install, finish the Apple installer, then retry.' >&2
    exit 1
fi
if ! sdk="$(xcrun --sdk macosx --show-sdk-version 2>/dev/null)" ||
    ! [[ "$sdk" =~ ^[0-9]+([.][0-9]+)*$ ]] ||
    ! xcrun --sdk macosx --find clang >/dev/null 2>&1 ||
    ! swift_version="$(xcrun --sdk macosx swiftc -version 2>&1)" ||
    ! [[ "$swift_version" =~ Swift[[:space:]]version[[:space:]]([0-9]+)\.([0-9]+) ]]; then
    echo 'Apple Command Line Tools are unavailable. Check the active developer tools and any pending Xcode setup, then retry.' >&2
    exit 1
fi
if (( ${sdk%%.*} < 26 || BASH_REMATCH[1] < 6 || (BASH_REMATCH[1] == 6 && BASH_REMATCH[2] < 2) )); then
    echo 'Update Apple Command Line Tools in System Settings > General > Software Update, or update Xcode.' >&2
    echo "Requires Swift 6.2+ and macOS SDK 26+. Found Swift ${BASH_REMATCH[1]}.${BASH_REMATCH[2]} and SDK $sdk." >&2
    exit 1
fi
release="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
driver_version="$(plutil -extract CFBundleShortVersionString raw Driver/Info.plist)"
if [[ -n "${2:-}" && "$2" != "$release" ]]; then echo 'Requested and source versions differ.' >&2; exit 1; fi
grep -Fqx "#define VM_DRIVER_VERSION \"$driver_version\"" Sources/MicAudio/include/MicAudio.h || {
    echo 'Inconsistent audio component versions.' >&2; exit 1
}
case "$mode" in
    release) output=build/Products.noindex/PressMic.app ;;
    debug) output=build/Products.noindex/PressMicDebug.app ;;
    *) echo "usage: $0 [debug|release]" >&2; exit 2 ;;
esac
mkdir -p build/Products.noindex
staging="$(mktemp -d "$PWD/build/app.XXXXXXXX")"
trap 'rm -rf "$staging"' EXIT
if [[ "$mode" == release ]]; then
    echo "Building PressMic $release from source" >&2
    if ! ./Scripts/compile-release.sh "$staging" "$sdk" >build/compiler.log 2>&1; then
        tail -80 build/compiler.log >&2
        echo 'Build failed. Check free space and the installed Command Line Tools.' >&2
        exit 1
    fi
    products="$staging"
else
    swift build -c debug --disable-keychain --product PressMic
    products="$(swift build -c debug --disable-keychain --show-bin-path)"
    xcrun swiftc -O Scripts/Icon.swift -o "$staging/Draw"
fi
bundle="$staging/PressMic.app"
mkdir -p "$bundle/Contents/"{MacOS,Resources}
cp "$products/PressMic" "$bundle/Contents/MacOS/"
cp Resources/Info.plist "$bundle/Contents/"
if [[ "$mode" == release ]]; then
    # Drop local source paths and debug symbols before the final signature.
    codesign --remove-signature "$bundle/Contents/MacOS/PressMic"
    xcrun strip -S -x "$bundle/Contents/MacOS/PressMic"
fi
if [[ "$mode" == debug ]]; then
    plutil -replace CFBundleIdentifier -string local.pressmic.debug "$bundle/Contents/Info.plist"
fi
"$staging/Draw" "$staging/AppIcon.iconset"
iconutil -c icns -o "$bundle/Contents/Resources/AppIcon.icns" "$staging/AppIcon.iconset"
cp LICENSE "$bundle/Contents/Resources/LICENSE.txt"
cp NOTICE.md "$bundle/Contents/Resources/NOTICE.md"
cp Vendor/liblc3/LICENSE "$bundle/Contents/Resources/liblc3-LICENSE.txt"
cp Vendor/liblc3/UPSTREAM.txt "$bundle/Contents/Resources/liblc3.txt"
codesign --force --sign "${SIGN_IDENTITY:--}" --timestamp=none --options runtime --entitlements Resources/Audio.entitlements "$bundle"
codesign --verify --deep --strict "$bundle"
plutil -lint "$bundle/Contents/Info.plist"
if [[ -e "$output" ]]; then mv "$output" "$staging/previous.app"; fi
mv "$bundle" "$output"
if [[ "$mode" == release ]]; then
    delivery="$staging/Delivery.noindex"
    mkdir -p "$delivery"
    mv "$staging/Deploy" "$delivery/Deploy"
    codesign --remove-signature "$delivery/Deploy"
    xcrun strip -S -x "$delivery/Deploy"
    codesign --force --sign - --timestamp=none --options runtime "$delivery/Deploy"
    codesign --verify --strict "$delivery/Deploy"
    ditto --norsrc --noextattr -c -k --keepParent "$output" "$delivery/Application.zip"
    cp build/PressMicInput.pkg "$delivery/"
    shasum -a 256 build/PressMicInput.pkg | awk '{print $1}' > "$delivery/Package.sha256"
    echo "$driver_version" > "$delivery/Driver.version"
    cat > "$delivery/README.txt" <<GUIDE
PressMic $release · 本地预览版 · Apple 芯片 Mac · macOS 26+

本机构建，未做 Apple 公证。请在豆包输入法的语音输入设置中，将免按模式设为右 Option。
请先退出同样在监听这支麦克风的程序。不要同时启动两份 PressMic。

用 USB 接收器时，解压 Application.zip 并打开 PressMic。
选择「USB 直连豆包」，在豆包里选实体接收器，无需安装驱动。
先用「试按」确认实体键有响应。按键需要输入监控，发送快捷键需要辅助功能。
若接收器只提供音频，请使用键盘快捷键。

用 Mic Mini 或 Mini 2 蓝牙按键时，需配套的虚拟输入。
保留此目录的所有文件，在终端进入此目录，以普通用户执行下面的安装命令。
./Deploy install /Applications $release
macOS 会请求管理员确认。若驱动尚未加载，请在方便时重启 Mac。
在豆包里选择「PressMic 听写麦克风」。单击开始听写，再按一次结束。

卸载时先停止听写并退出应用。只用了 USB 直连可直接移除应用。
安装过驱动时，在此目录执行下面的命令。
./Deploy uninstall /Applications

本项目独立维护。完整署名及许可位于应用包内 Contents/Resources。
GUIDE
    if [[ -e build/Delivery.noindex ]]; then mv build/Delivery.noindex "$staging/previous"; fi
    mv "$delivery" build/
    mkdir -p dist
    ditto --norsrc --noextattr -c -k --keepParent build/Delivery.noindex dist/PressMic.zip
    (cd dist && shasum -a 256 PressMic.zip > SHA256SUMS)
fi
echo "$PWD/$output"
