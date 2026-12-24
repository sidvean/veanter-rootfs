#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${ROOT_DIR}/dist/arm64-v8a"
WORK_DIR="${ROOT_DIR}/.work-proot"

rm -rf "${WORK_DIR}"
mkdir -p "${OUT_DIR}" "${WORK_DIR}"

TERMUX_REPO="https://packages.termux.dev/apt/termux-main"
PACKAGES_URL="${TERMUX_REPO}/dists/stable/main/binary-aarch64/Packages"

echo "Fetching Termux aarch64 package index..."
curl -fsSL --retry 3 "${PACKAGES_URL}" -o "${WORK_DIR}/Packages"

find_deb_path() {
  local pkg_name="$1"
  awk -v pkg="${pkg_name}" '
    $0 == "Package: " pkg { found = 1; next }
    found && /^Filename: / { print $2; exit }
    found && /^$/ { found = 0 }
  ' "${WORK_DIR}/Packages"
}

download_and_extract_deb() {
  local pkg_name="$1"
  local rel_path
  rel_path="$(find_deb_path "${pkg_name}")"
  if [[ -z "${rel_path}" ]]; then
    echo "ERROR: Package '${pkg_name}' not found in Termux index." >&2
    exit 1
  fi
  local deb_file="${WORK_DIR}/${pkg_name}.deb"
  echo "Downloading ${pkg_name} from ${TERMUX_REPO}/${rel_path}..."
  curl -fsSL --retry 3 "${TERMUX_REPO}/${rel_path}" -o "${deb_file}"
  dpkg-deb -x "${deb_file}" "${WORK_DIR}/extracted"
}

mkdir -p "${WORK_DIR}/extracted"
download_and_extract_deb "proot"
download_and_extract_deb "libtalloc"

BIN_DIR="${WORK_DIR}/extracted/data/data/com.termux/files/usr/bin"
LIB_DIR="${WORK_DIR}/extracted/data/data/com.termux/files/usr/lib"
LIBEXEC_DIR="${WORK_DIR}/extracted/data/data/com.termux/files/usr/libexec"

if [[ ! -f "${BIN_DIR}/proot" ]]; then
  echo "ERROR: proot binary not found after extraction." >&2
  exit 1
fi

cp "${BIN_DIR}/proot" "${OUT_DIR}/libproot.so"

LOADER_SRC="$(find "${LIBEXEC_DIR}" "${LIB_DIR}" "${BIN_DIR}" -maxdepth 3 -type f -name 'loader' 2>/dev/null | head -n 1 || true)"
if [[ -n "${LOADER_SRC}" ]]; then
  cp "${LOADER_SRC}" "${OUT_DIR}/libproot-loader.so"
  echo "Copied proot loader from ${LOADER_SRC}"
else
  echo "WARNING: Separate proot loader binary not found in package; checking for libtalloc."
fi

TALLOC_SRC="$(find "${LIB_DIR}" -maxdepth 2 -type f -name 'libtalloc.so*' 2>/dev/null | head -n 1 || true)"
if [[ -n "${TALLOC_SRC}" ]]; then
  cp "${TALLOC_SRC}" "${OUT_DIR}/libtalloc.so"
fi

chmod 755 "${OUT_DIR}"/*.so
ls -lh "${OUT_DIR}"
rm -rf "${WORK_DIR}"
