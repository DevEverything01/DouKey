#!/bin/bash
# Exercise the preflight without changing the selected developer tools or
# prompting macOS to install them. A deliberately wrong release stops good
# toolchains before any build, packaging, or deployment can start.
set -euo pipefail
cd "$(dirname "$0")/../.."
stage="$(mktemp -d "${TMPDIR:-/tmp}/pressmic-tools.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
cat > "$stage/xcode-select" <<'SH'
#!/bin/bash
[[ "$*" == -p && "$fixture" != missing ]]
SH
cat > "$stage/xcrun" <<'SH'
#!/bin/bash
case "$*" in
    '--sdk macosx --show-sdk-version') echo "$sdk_fixture" ;;
    '--sdk macosx --find clang') [[ "$fixture" != no-clang ]] ;;
    '--sdk macosx swiftc -version')
        [[ "$fixture" != no-swift ]] || exit 1
        echo "Apple Swift version $swift_fixture (swiftlang)" ;;
    *) exit 2 ;;
esac
SH
chmod +x "$stage"/{xcode-select,xcrun}

expect_failure() {
    local result
    if result="$(PATH="$stage:/usr/bin:/bin" fixture="$1" sdk_fixture="$2" swift_fixture="$3" \
        /bin/bash Scripts/build.sh release invalid-version 2>&1)" || [[ "$result" != *"$4"* ]]; then
        echo "Unexpected toolchain result ($1 $2 $3): $result" >&2
        exit 1
    fi
}
expect_failure missing 26.0 6.2 'xcode-select --install'
expect_failure no-clang 27.3 6.4 'Command Line Tools are unavailable'
expect_failure no-swift 27.3 6.4 'Command Line Tools are unavailable'
expect_failure installed unknown 6.4 'Command Line Tools are unavailable'
expect_failure installed 15.4 6.2 'Found Swift 6.2 and SDK 15.4'
expect_failure installed 26.0 6.1.2 'Found Swift 6.1 and SDK 26.0'
expect_failure installed 26 6.2 'Requested and source versions differ'
expect_failure installed 27.3 6.4.4 'Requested and source versions differ'
echo 'PASS: missing, incomplete, old and supported Apple toolchains'
