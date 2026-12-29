#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
flags=(-O2)
case "${SANITIZE:-0}" in
    0) ;;
    address) flags=(-O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all) ;;
    thread) flags=(-O1 -g -fsanitize=thread) ;;
    *) echo "SANITIZE accepts address or thread" >&2; exit 2 ;;
esac
out="build/test-buffer-${SANITIZE:-0}"
"${CC:-cc}" -std=c11 -Wall -Wextra -Werror "${flags[@]}" -I Driver -I Sources/MicAudio/include \
    Tests/HAL/Buffer.c -pthread -lm -o "$out"
"$out"
