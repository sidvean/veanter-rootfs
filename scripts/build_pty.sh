#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${ROOT_DIR}/dist/arm64-v8a"
SRC="${ROOT_DIR}/native/veanter_pty/veanter_pty.c"

mkdir -p "${OUT_DIR}"

NDK="${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}"
if [[ -z "${NDK}" || ! -d "${NDK}" ]]; then
  echo "ERROR: ANDROID_NDK_HOME is not set or does not exist." >&2
  exit 1
fi

CC="${NDK}/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android24-clang"
if [[ ! -x "${CC}" ]]; then
  echo "ERROR: NDK compiler not found at ${CC}" >&2
  exit 1
fi

echo "Building libveanter_pty.so with $(basename "${NDK}")..."
"${CC}" \
  -O2 -fPIC -shared \
  -Wall -Wextra -Werror \
  -Wl,-z,max-page-size=16384 \
  -Wl,-z,common-page-size=16384 \
  -Wl,-z,relro \
  -Wl,-z,now \
  -Wl,-soname,libveanter_pty.so \
  "${SRC}" \
  -o "${OUT_DIR}/libveanter_pty.so"

echo "Built ${OUT_DIR}/libveanter_pty.so ($(stat -c%s "${OUT_DIR}/libveanter_pty.so") bytes)"
