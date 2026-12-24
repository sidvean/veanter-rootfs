#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SDK_ROOT="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
NDK_ROOT="${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}"

if [[ -z "$NDK_ROOT" && -n "$SDK_ROOT" && -d "$SDK_ROOT/ndk" ]]; then
    NDK_ROOT="$(find "$SDK_ROOT/ndk" -mindepth 1 -maxdepth 1 -type d | sort -V | tail -n 1)"
fi
if [[ -z "$NDK_ROOT" || ! -f "$NDK_ROOT/source.properties" ]]; then
    echo "Set ANDROID_NDK_HOME to Android NDK r28 or newer." >&2
    exit 1
fi

NDK_MAJOR="$(sed -n 's/^Pkg.Revision[[:space:]]*=[[:space:]]*\([0-9]*\).*/\1/p' \
    "$NDK_ROOT/source.properties")"
if [[ -z "$NDK_MAJOR" || "$NDK_MAJOR" -lt 28 ]]; then
    echo "Android NDK r28 or newer is required (found ${NDK_MAJOR:-unknown})." >&2
    exit 1
fi

TOOLCHAIN="$NDK_ROOT/toolchains/llvm/prebuilt/linux-x86_64/bin"
CC="$TOOLCHAIN/aarch64-linux-android24-clang"
if [[ ! -x "$CC" ]]; then
    echo "Android NDK arm64 clang not found: $CC" >&2
    exit 1
fi

OUTPUT_DIR="$ROOT_DIR/dist/arm64-v8a"
mkdir -p "$OUTPUT_DIR"
"$CC" \
    --sysroot="$NDK_ROOT/toolchains/llvm/prebuilt/linux-x86_64/sysroot" \
    -std=c11 -O2 -fPIC -Wall -Wextra -Werror \
    -Wl,-z,max-page-size=16384 \
    -Wl,-z,common-page-size=16384 \
    -Wl,-z,relro -Wl,-z,now \
    -shared "$ROOT_DIR/native/veanter_pty/veanter_pty.c" \
    -o "$OUTPUT_DIR/libveanter_pty.so"
