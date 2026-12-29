#!/bin/bash
# Inject a failure in each compiler or packaging task, one at a time.
# No real compiler, installed application or audio component is involved.
set -euo pipefail
cd "$(dirname "$0")/../.."
out="$(mktemp -d "${TMPDIR:-/tmp}/pressmic-fail.XXXXXXXX")"
trap 'rm -rf "$out"' EXIT
mkdir -p "$out"/{Scripts,bin,Resources,Driver,Sources/MicAudio/include}
mkdir -p "$out"/build/{Delivery.noindex,Products.noindex/PressMic.app}
cp Scripts/{build.sh,compile-release.sh,Deploy.swift} "$out/Scripts/"
cp Sources/MicAudio/include/MicAudio.h "$out/Sources/MicAudio/include/"
cp Resources/Info.plist "$out/Resources/"
cp Driver/Info.plist "$out/Driver/"
cd "$out"
echo previous >build/Delivery.noindex/proof
echo previous >build/Products.noindex/PressMic.app/proof
cat >bin/xcrun <<'MOCK'
#!/bin/bash
case "$*" in
    '--sdk macosx --show-sdk-version') echo 27.3; exit 0 ;;
    '--sdk macosx --find clang') exit 0 ;;
    '--sdk macosx swiftc -version') echo 'Apple Swift version 6.4.4'; exit 0 ;;
    *'/main.swift'*) part=deploy ;;
    *'Scripts/Icon.swift'*) part=icon ;;
    *'-typecheck -'*) cat >/dev/null; part=media ;;
    'clang '*) part=audio ;;
    *'-module-name RemoteCore'*) part=core ;;
    *'-module-name MenuApp'*) part=app ;;
    *) echo 'unknown invocation' >&2;exit 93 ;;
esac
echo "$part" >>"$trace"
if [[ "$part" == "$failure" ]]; then echo "probe failed $part" >&2; exit 39; fi
exit 0
MOCK
cat >Scripts/package-input.sh <<'MOCK'
#!/bin/bash
echo 'package' >>"$trace"
if [[ "$failure" == package ]]; then echo 'probe failed package' >&2; exit 40; fi
sleep 0.05
echo 'package-complete' >>"$trace"
MOCK
chmod +x bin/xcrun Scripts/package-input.sh
for failure in deploy icon media audio core app package; do
    export failure trace="$out/$failure.trace"
    if PATH="$PWD/bin:/usr/bin:/bin:/usr/sbin:/sbin" /bin/bash Scripts/build.sh release >test.log 2>&1; then
        echo "Build succeeded despite a failed $failure step" >&2
        exit 1
    fi
    grep -q "probe failed $failure" test.log || { cat test.log; exit 1; }
    [[ "$failure" == package ]] || grep -q 'package-complete' "$trace"
    test "$(cat build/Delivery.noindex/proof)" = previous
    test "$(cat build/Products.noindex/PressMic.app/proof)" = previous
    ! compgen -G 'build/app.*' >/dev/null || exit 1
done
echo 'PASS: compiler and packaging failures stop the build and preserve existing products'
