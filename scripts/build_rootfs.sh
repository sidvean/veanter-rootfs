#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="${ROOT_DIR}/dist"
WORK_DIR="${ROOT_DIR}/.work-rootfs"

rm -rf "${WORK_DIR}"
mkdir -p "${DIST_DIR}" "${WORK_DIR}"

echo "Building minimal Debian bookworm arm64 rootfs..."

cat > "${WORK_DIR}/Dockerfile" <<'EOF'
FROM --platform=linux/arm64 debian:bookworm-slim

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
 && printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > /etc/resolv.conf \
 && printf '127.0.0.1 localhost\n' > /etc/hosts \
 && printf 'export TERM=xterm-256color\nexport LANG=C.UTF-8\nexport HOME=/root\nexport PS1="veanter:\\w\\$ "\n' \
      > /etc/profile.d/veanter.sh \
 && chmod 644 /etc/profile.d/veanter.sh \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/* /usr/share/doc/* /usr/share/man/* /tmp/*
EOF

docker buildx build \
  --platform linux/arm64 \
  --output "type=local,dest=${WORK_DIR}/root" \
  -f "${WORK_DIR}/Dockerfile" \
  "${WORK_DIR}"

echo "Compressing rootfs with xz..."
tar --numeric-owner -C "${WORK_DIR}/root" -cf - . | xz -T0 -6 > "${DIST_DIR}/veanter-rootfs-arm64.tar.xz"

SIZE_BYTES="$(stat -c%s "${DIST_DIR}/veanter-rootfs-arm64.tar.xz")"
SIZE_MB="$(( SIZE_BYTES / 1024 / 1024 ))"
echo "Built ${DIST_DIR}/veanter-rootfs-arm64.tar.xz (${SIZE_MB} MB / ${SIZE_BYTES} bytes)"

if (( SIZE_MB > 45 )); then
  echo "ERROR: Rootfs exceeds 45 MB limit (${SIZE_MB} MB)." >&2
  exit 1
fi

rm -rf "${WORK_DIR}"
