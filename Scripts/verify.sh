#!/bin/bash
# Verify the exact app and HAL bundle from the ZIP. No installation, permissions
# or running audio devices are required.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -gt 1 || ( $# -eq 1 && "${1:-}" != --full ) ]]; then
    echo "Usage: $0 [--full]" >&2
    exit 2
fi
export SANITIZE=0
# Only the opt-in priority policy can change a physical audio route.
# Direct Core Audio writes must target our virtual PCM property.
if grep -REn 'kAudioHardwarePropertyDefault|default(Input|Output|SystemOutput|SoundEffects)Device|AVCaptureDevice\.default|setDefault(Input|Output|SoundEffects)Device' Sources Driver |
    grep -vE '^Sources/MenuApp/InputPriority\.swift:[0-9]+:.*(kAudioHardwarePropertyDefault(Input|Output|SystemOutput)Device|system\.(default|setDefault)(Input|Output|SoundEffects)Device)'; then
    echo 'Unexpected default audio device access' >&2
    exit 1
fi
test "$(grep -Ec 'system\.setDefaultInputDevice\(' Sources/MenuApp/InputPriority.swift)" = 1
test "$(grep -Ec 'system\.setDefault(Output|SoundEffects)Device\(speakers\)' Sources/MenuApp/InputPriority.swift)" = 2
if grep -Eq 'AudioDevice(Start|CreateIOProcID)|AVAudioEngine' Sources/MenuApp/InputPriority.swift; then
    echo 'Priority selection must never start audio I/O' >&2
    exit 1
fi
test "$(grep -REh 'AudioObjectSetPropertyData[[:space:]]*\(' Sources Driver | wc -l | tr -d ' ')" = 1
grep -q 'AudioObjectSetPropertyData(device, &address' Sources/MicAudio/MicAudio.c
grep -q 'const AudioObjectPropertyAddress address = {VM_PCM,' Sources/MicAudio/MicAudio.c
if grep -REn 'AXUIElementPerformAction|AXUIElementSetAttributeValue|AXEnhancedUserInterface|URLSession|[Cc]odex|[Hh]omebrew|github\.com|local\.dji-vibe-mic' Sources Driver Resources; then
    echo 'Unexpected UI automation, network, or upstream reference' >&2
    exit 1
fi
/bin/bash Tests/Deployment/Toolchain.sh
/bin/bash Tests/Deployment/BuildFailure.sh
# Keep timing-sensitive device fixtures off competing MainActor workloads.
swift test --disable-keychain --no-parallel
./Scripts/test-driver.sh
./Scripts/build.sh
(cd dist && shasum -a 256 -c SHA256SUMS)
stage="$(mktemp -d "$PWD/build/verify.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
ditto -x -k dist/DouKey.zip "$stage"
delivery="$stage/Delivery.noindex"
test -s "$delivery/README.txt"
codesign --verify --strict "$delivery/Deploy"
ditto -x -k "$delivery/Application.zip" "$stage"
app="$stage/DouKey.app"
resources="$app/Contents/Resources"
codesign --verify --deep --strict "$app"
test "$(plutil -extract CFBundleDisplayName raw "$app/Contents/Info.plist")" = 豆键
for key in CFBundleName CFBundleExecutable; do
    test "$(plutil -extract "$key" raw "$app/Contents/Info.plist")" = DouKey
done
test "$(plutil -extract LSUIElement raw "$app/Contents/Info.plist")" = true
test "$(plutil -extract CFBundleIconFile raw "$app/Contents/Info.plist")" = AppIcon.icns
iconutil -c iconset -o "$stage/AppIcon.iconset" "$resources/AppIcon.icns"
for side in 16 32 128 256 512; do
    for scale in 1 2; do
        suffix=""
        if [[ "$scale" == 2 ]]; then suffix="@2x"; fi
        icon="$stage/AppIcon.iconset/icon_${side}x${side}${suffix}.png"
        test -s "$icon"
        sips -g pixelWidth -g pixelHeight "$icon" | awk -v expected="$((side * scale))" \
            '/pixel(Width|Height):/ {if ($2 != expected) exit 1; ++n} END{if (n!=2) exit 1}'
    done
done
cmp "$app/Contents/MacOS/DouKey" build/Products.noindex/DouKey.app/Contents/MacOS/DouKey
cmp "$resources/LICENSE.txt" LICENSE
cmp "$resources/NOTICE.md" NOTICE.md
test "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = local.pressmic
test "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" = "$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
cmp "$resources/liblc3-LICENSE.txt" Vendor/liblc3/LICENSE
cmp "$resources/liblc3.txt" Vendor/liblc3/UPSTREAM.txt
test ! -e "$resources/PressMicInput.pkg"
cmp "$delivery/PressMicInput.pkg" build/PressMicInput.pkg
echo "$(cat "$delivery/Package.sha256")  $delivery/PressMicInput.pkg" | shasum -a 256 -c -
test "$(cat "$delivery/Driver.version")" = "$(plutil -extract CFBundleShortVersionString raw Driver/Info.plist)"
# Test the real file operations against a separately signed older fixture.
# No changes to /Applications, installed drivers or login items.
mkdir "$delivery"/{example,fixture}.noindex
fixture="$delivery/fixture.noindex/DouKey.app"
ditto "$app" "$fixture"
plutil -replace CFBundleShortVersionString -string 0.0.1 "$fixture/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$fixture"
cp Scripts/Deploy.swift "$stage/main.swift"
xcrun swiftc -swift-version 6 -DDEPLOYMENT_TEST "$stage/main.swift" \
    Tests/Deployment/Fixture.swift -o "$delivery/Exercise"
"$delivery/Exercise" "$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
pkgutil --expand-full "$delivery/PressMicInput.pkg" "$stage/input"
grep -q 'install-location="/Library/Audio/Plug-Ins/HAL"' "$stage/input/PackageInfo"
test ! -e "$stage/input/Scripts"
test "$(ls -A "$stage/input/Payload")" = PressMicInput.driver
driver="$stage/input/Payload/PressMicInput.driver"
test "$(plutil -extract CFBundleIdentifier raw "$driver/Contents/Info.plist")" = local.pressmic.input
test "$(plutil -extract CFBundleName raw "$driver/Contents/Info.plist")" = 豆键听写麦克风
grep -q 'identifier="local.pressmic.input.pkg"' "$stage/input/PackageInfo"
codesign --verify --strict "$driver"
cmp "$driver/Contents/MacOS/PressMicInput" build/PressMicInput.driver/Contents/MacOS/PressMicInput
for binary in "$delivery/Deploy" "$app/Contents/MacOS/DouKey" "$driver/Contents/MacOS/PressMicInput"; do
    if LC_ALL=C grep -aqE '/Users/|/private/tmp/|/var/folders/|ScreenCaptureKit' "$binary"; then
        echo "Found a local build path or debug-only dependency in the release" >&2
        exit 1
    fi
    otool -L "$binary" | awk 'NR > 1 && $1 !~ /^\/(System\/Library|usr\/lib)\// {
        print "Unexpected dependency:", $1
        exit 1
    }'
done
./build/Host "$driver"
echo 'PASS: archived application, driver, package layout and dependencies'

# Keep Mac builds and sanitizers local. Run each suite in sequence so the
# timing fixtures do not contend with another test process.
if [[ "${1:-}" == --full ]]; then

    ./Scripts/test-buffer.sh
    SANITIZE=address ./Scripts/test-driver.sh
    SANITIZE=thread ./Scripts/test-driver.sh
    swift test --disable-keychain --no-parallel -c release
    swift test --disable-keychain --no-parallel --scratch-path .build/Sanitized --sanitize address
    swift test --disable-keychain --no-parallel --scratch-path .build/ThreadSanitizer --sanitize thread
    echo 'PASS: local release, driver and application checks'
fi
