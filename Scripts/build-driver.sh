#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bundle="${1:-build/PressMicInput.driver}"
mkdir -p "$bundle/Contents/MacOS"
cp Driver/Info.plist "$bundle/Contents/Info.plist"
flags=(-O2)
if [[ $# -gt 1 ]]; then shift; flags=("$@"); fi
xcrun clang -std=c11 "${flags[@]}" -mmacosx-version-min=26.0 -fvisibility=hidden -Wall -Wextra -Werror \
    -Wno-unused-parameter -I Sources/MicAudio/include -bundle Driver/PressMicInput.c \
    -framework CoreAudio -framework CoreFoundation -o "$bundle/Contents/MacOS/PressMicInput"
codesign -s "${SIGN_IDENTITY:--}" -f --timestamp=none "$bundle"
codesign --verify --strict "$bundle"
