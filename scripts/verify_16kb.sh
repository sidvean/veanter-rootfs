#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIB_DIR="${ROOT_DIR}/dist/arm64-v8a"
TMP_DIR="${ROOT_DIR}/.work-verify"

rm -rf "${TMP_DIR}"
mkdir -p "${TMP_DIR}/lib/arm64-v8a"

NDK="${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}"
READELF="${NDK}/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-readelf"

if [[ ! -x "${READELF}" ]]; then
  echo "ERROR: llvm-readelf not found at ${READELF}" >&2
  exit 1
fi

ZIPALIGN="$(find "${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}/build-tools" -type f -name zipalign 2>/dev/null | sort -V | tail -n 1 || true)"
if [[ -z "${ZIPALIGN}" || ! -x "${ZIPALIGN}" ]]; then
  echo "ERROR: zipalign not found under ANDROID_SDK_ROOT/build-tools." >&2
  exit 1
fi

FAIL=0
for so in "${LIB_DIR}"/*.so; do
  name="$(basename "${so}")"
  echo "Checking ELF PT_LOAD alignment for ${name}..."
  BAD_ALIGN="$("${READELF}" -l "${so}" | awk '
    $1 == "LOAD" {
      # Align is usually the last field (e.g., 0x4000, 0x10000, 0x1000)
      align = $NF
      sub(/^0x/, "", align)
      val = strtonum("0x" align)
      if (val < 16384) {
        print "  FAIL: LOAD segment align 0x" align " (< 0x4000)"
      }
    }
  ')"
  if [[ -n "${BAD_ALIGN}" ]]; then
    echo "${BAD_ALIGN}" >&2
    FAIL=1
  else
    echo "  PASS: ${name} is 16 KB aligned."
  fi
  cp "${so}" "${TMP_DIR}/lib/arm64-v8a/${name}"
done

if (( FAIL != 0 )); then
  echo "ERROR: One or more .so files failed 16 KB ELF alignment verification." >&2
  exit 1
fi

(
  cd "${TMP_DIR}"
  zip -0 -r -q test-unaligned.zip lib/
)
"${ZIPALIGN}" -p -f -v 4 "${TMP_DIR}/test-unaligned.zip" "${TMP_DIR}/test-aligned.zip" >/dev/null
"${ZIPALIGN}" -v -c -P 16 4 "${TMP_DIR}/test-aligned.zip"

echo "PASS: zipalign -v -c -P 16 4 succeeded for all arm64-v8a libraries."
rm -rf "${TMP_DIR}"
