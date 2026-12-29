#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./Scripts/build-driver.sh
stage="$(mktemp -d "$PWD/build/input.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
ditto --norsrc --noextattr build/PressMicInput.driver "$stage/PressMicInput.driver"
pkgbuild --root "$stage" --identifier local.pressmic.input.pkg --version "$(plutil -extract CFBundleShortVersionString raw Driver/Info.plist)" \
    --ownership recommended --install-location /Library/Audio/Plug-Ins/HAL \
    build/PressMicInput.pkg
pkgutil --payload-files build/PressMicInput.pkg
