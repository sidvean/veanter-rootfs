#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SDK_ROOT="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
NDK_ROOT="${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}"
if [[ -z "$NDK_ROOT" && -n "$SDK_ROOT" && -d "$SDK_ROOT/ndk" ]]; then
    NDK_ROOT="$(find "$SDK_ROOT/ndk" -mindepth 1 -maxdepth 1 -type d | sort -V | tail -n 1)"
fi
if [[ -z "$NDK_ROOT" ]]; then
    echo "Set ANDROID_NDK_HOME or ANDROID_SDK_ROOT before running verification." >&2
    exit 1
fi

TOOLCHAIN="$NDK_ROOT/toolchains/llvm/prebuilt/linux-x86_64/bin"
READELF="$TOOLCHAIN/llvm-readelf"
ZIPALIGN="${ANDROID_HOME:-${SDK_ROOT:-}}/build-tools/${ANDROID_BUILD_TOOLS_VERSION:-35.0.0}/zipalign"
if [[ ! -x "$READELF" ]]; then
    echo "NDK llvm-readelf not found: $READELF" >&2
    exit 1
fi
if [[ ! -x "$ZIPALIGN" ]]; then
    if command -v zipalign >/dev/null 2>&1; then
        ZIPALIGN="$(command -v zipalign)"
    else
        echo "Android build-tools zipalign not found: $ZIPALIGN" >&2
        exit 1
    fi
fi

LIB_DIR="$ROOT_DIR/dist/arm64-v8a"
LIBRARIES=(libveanter_pty.so libproot.so libproot-loader.so)
for library in "${LIBRARIES[@]}"; do
    path="$LIB_DIR/$library"
    if [[ ! -f "$path" ]]; then
        echo "Missing native library: $path" >&2
        exit 1
    fi
    "$READELF" -lW "$path" | python3 -c '
import re
import sys

loads = []
for line in sys.stdin:
    if re.match(r"\s*LOAD\s", line):
        alignment = line.split()[-1]
        loads.append(int(alignment, 0))
if not loads:
    raise SystemExit("No PT_LOAD segments found.")
if any(alignment < 0x4000 for alignment in loads):
    raise SystemExit("PT_LOAD segment alignment is below 0x4000: " +
                     ", ".join(hex(value) for value in loads))
' || {
        echo "16 KB ELF alignment check failed: $library" >&2
        exit 1
    }
    echo "16 KB PT_LOAD alignment verified: $library"
done

VERIFY_DIR="$(mktemp -d "${TMPDIR:-/tmp}/veanter-zipalign.XXXXXX")"
trap 'rm -rf "$VERIFY_DIR"' EXIT
mkdir -p "$VERIFY_DIR/lib/arm64-v8a"
cp "${LIBRARIES[@]/#/$LIB_DIR/}" "$VERIFY_DIR/lib/arm64-v8a/"
(
    cd "$VERIFY_DIR"
    zip -0 -q -r veanter-libs.zip lib/arm64-v8a
)
"$ZIPALIGN" -f -P 16 4 "$VERIFY_DIR/veanter-libs.zip" "$VERIFY_DIR/veanter-libs-aligned.zip"
"$ZIPALIGN" -v -c -P 16 4 "$VERIFY_DIR/veanter-libs-aligned.zip"
