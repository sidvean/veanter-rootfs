#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="${ROOT_DIR}/dist"
WORK_DIR="${ROOT_DIR}/.work-rootfs"
ROOTFS_DIR="${WORK_DIR}/root"

rm -rf "${WORK_DIR}"
mkdir -p "${DIST_DIR}" "${WORK_DIR}"

echo "Building minimal Debian bookworm arm64 rootfs..."

cat > "${WORK_DIR}/Dockerfile" <<'EOF'
FROM debian:bookworm-slim

ENV DEBIAN_FRONTEND=noninteractive

RUN printf 'APT::Install-Recommends "false";\nAPT::Install-Suggests "false";\n' \
      > /etc/apt/apt.conf.d/99veanter-minimal \
 && apt-get update \
 && apt-get install -y --no-install-recommends \
      bash \
      coreutils \
      ca-certificates \
      curl \
      procps \
      nano \
      apt-utils \
 && mkdir -p /workspace /tmp \
 && chmod 1777 /tmp \
 && printf 'export TERM=xterm-256color\nexport LANG=C.UTF-8\nexport HOME=/root\nexport PS1="veanter:\\w\\$ "\n' \
      > /etc/profile.d/veanter.sh \
 && chmod 644 /etc/profile.d/veanter.sh \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/* /usr/share/doc/* /usr/share/man/* /tmp/*
EOF

docker buildx build \
  --platform linux/arm64 \
  --output "type=local,dest=${ROOTFS_DIR}" \
  -f "${WORK_DIR}/Dockerfile" \
  "${WORK_DIR}"

# Docker manages these paths as read-only bind-mounted files during RUN.
# Replace them only after Buildx has exported the root filesystem.
if [[ ! -d "${ROOTFS_DIR}/etc" ]]; then
  echo "ERROR: exported rootfs is missing /etc." >&2
  exit 1
fi
rm -f "${ROOTFS_DIR}/etc/resolv.conf" "${ROOTFS_DIR}/etc/hosts"
printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > "${ROOTFS_DIR}/etc/resolv.conf"
printf '127.0.0.1 localhost\n' > "${ROOTFS_DIR}/etc/hosts"
chmod 644 "${ROOTFS_DIR}/etc/resolv.conf" "${ROOTFS_DIR}/etc/hosts"

for required in bin/bash usr/bin/apt-get workspace etc/resolv.conf etc/hosts; do
  if [[ ! -e "${ROOTFS_DIR}/${required}" ]]; then
    echo "ERROR: exported rootfs is missing ${required}." >&2
    exit 1
  fi
done

echo "Compressing rootfs with xz..."
tar --numeric-owner -C "${ROOTFS_DIR}" -cf - . | xz -T0 -6 > "${DIST_DIR}/veanter-rootfs-arm64.tar.xz"

SIZE_BYTES="$(stat -c%s "${DIST_DIR}/veanter-rootfs-arm64.tar.xz")"
SIZE_MB="$(( SIZE_BYTES / 1024 / 1024 ))"
echo "Built ${DIST_DIR}/veanter-rootfs-arm64.tar.xz (${SIZE_MB} MB / ${SIZE_BYTES} bytes)"

if (( SIZE_BYTES > 45 * 1024 * 1024 )); then
  echo "ERROR: Rootfs exceeds 45 MiB limit (${SIZE_MB} MiB)." >&2
  exit 1
fi

rm -rf "${WORK_DIR}"
