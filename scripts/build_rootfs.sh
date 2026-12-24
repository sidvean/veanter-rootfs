#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUTPUT_DIR="$ROOT_DIR/dist"
BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/veanter-rootfs.XXXXXX")"
trap 'rm -rf "$BUILD_DIR"' EXIT
mkdir -p "$BUILD_DIR/context" "$OUTPUT_DIR"

cat > "$BUILD_DIR/context/Dockerfile" <<'EOF'
FROM debian:bookworm-slim
ENV DEBIAN_FRONTEND=noninteractive
RUN printf '%s\n' 'APT::Install-Recommends "false";' \
        'APT::Install-Suggests "false";' > /etc/apt/apt.conf.d/99veanter-minimal \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
        bash coreutils ca-certificates curl procps nano apt-utils \
    && rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/* \
        /usr/share/doc/* /usr/share/man/* /tmp/*

FROM scratch
COPY --from=0 / /
EOF

docker buildx build \
    --platform linux/arm64 \
    --output "type=local,dest=$BUILD_DIR/rootfs" \
    -f "$BUILD_DIR/context/Dockerfile" "$BUILD_DIR/context"

ROOTFS_DIR="$BUILD_DIR/rootfs"
mkdir -p "$ROOTFS_DIR/workspace" "$ROOTFS_DIR/etc/profile.d" "$ROOTFS_DIR/tmp"
chmod 1777 "$ROOTFS_DIR/tmp"
rm -f "$ROOTFS_DIR/etc/resolv.conf" "$ROOTFS_DIR/etc/hosts"
printf '%s\n' 'nameserver 1.1.1.1' 'nameserver 8.8.8.8' \
    > "$ROOTFS_DIR/etc/resolv.conf"
printf '%s\n' '127.0.0.1 localhost' > "$ROOTFS_DIR/etc/hosts"
printf '%s\n' \
    'export TERM=xterm-256color' \
    'export LANG=C.UTF-8' \
    'export HOME=/root' \
    'export PS1="\\u@veanter:\\w\\$ "' \
    > "$ROOTFS_DIR/etc/profile.d/veanter.sh"

tar --numeric-owner --owner=0 --group=0 -C "$BUILD_DIR/rootfs" -cJf \
    "$OUTPUT_DIR/veanter-rootfs-arm64.tar.xz" .
SIZE_BYTES="$(stat -c '%s' "$OUTPUT_DIR/veanter-rootfs-arm64.tar.xz")"
if (( SIZE_BYTES >= 45000000 )); then
    echo "Rootfs archive exceeds the 45 MB limit: $SIZE_BYTES bytes." >&2
    exit 1
fi
echo "Created $OUTPUT_DIR/veanter-rootfs-arm64.tar.xz ($SIZE_BYTES bytes)"
