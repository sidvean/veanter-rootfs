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

SDK="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
ZIPALIGN="$(find "${SDK}/build-tools" -type f -name zipalign 2>/dev/null | sort -V | tail -n 1 || true)"
if [[ -z "${ZIPALIGN}" || ! -x "${ZIPALIGN}" ]]; then
  echo "ERROR: zipalign not found under ${SDK}/build-tools." >&2
  exit 1
fi

EXPECTED_LIBS=(
  libveanter_pty.so
  libproot.so
  libproot-loader.so
  libtalloc.so
)
for name in "${EXPECTED_LIBS[@]}"; do
  if [[ ! -s "${LIB_DIR}/${name}" ]]; then
    echo "ERROR: required native library is missing or empty: ${LIB_DIR}/${name}" >&2
    exit 1
  fi
done

FAIL=0
for so in "${LIB_DIR}"/*.so; do
  name="$(basename "${so}")"
  echo "Checking ELF PT_LOAD alignment for ${name}..."
  BAD_ALIGN="$("${READELF}" -l "${so}" | awk '
    function hex_to_dec(value, i, digit, result) {
      sub(/^0[xX]/, "", value)
      result = 0
      for (i = 1; i <= length(value); i++) {
        digit = index("0123456789abcdef", tolower(substr(value, i, 1))) - 1
        if (digit < 0) return -1
        result = result * 16 + digit
      }
      return result
    }
    $1 == "LOAD" {
      align = $NF
      value = hex_to_dec(align)
      if (value < 0) {
        print "  FAIL: could not parse LOAD alignment " align
      } else if (value < 16384) {
        print "  FAIL: LOAD segment align " align " (< 0x4000)"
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

"${ZIPALIGN}" -P 16 -f -v 4 "${TMP_DIR}/test-unaligned.zip" "${TMP_DIR}/test-aligned.zip" >/dev/null
"${ZIPALIGN}" -v -c -P 16 4 "${TMP_DIR}/test-aligned.zip"

echo "PASS: zipalign -v -c -P 16 4 succeeded for all arm64-v8a libraries."
rm -rf "${TMP_DIR}"
