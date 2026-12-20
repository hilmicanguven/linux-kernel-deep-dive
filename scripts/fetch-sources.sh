#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KSRC="${PROJECT_DIR}/kernel/linux"
BB_VER="1.36.1"
BB_TAR="${PROJECT_DIR}/rootfs/busybox-${BB_VER}.tar.bz2"

mkdir -p "${PROJECT_DIR}/kernel" "${PROJECT_DIR}/rootfs"

if [ ! -d "${KSRC}" ]; then
    echo "=== Cloning mainline Linux 6.12 LTS ==="
    git clone --depth 1 --branch linux-6.12.y \
        https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git "${KSRC}"
else
    echo "Linux source already exists at ${KSRC}, skipping."
fi

if [ ! -f "${BB_TAR}" ]; then
    echo "=== Downloading BusyBox ${BB_VER} ==="
    curl -fL -o "${BB_TAR}" "https://busybox.net/downloads/busybox-${BB_VER}.tar.bz2"
else
    echo "BusyBox archive already exists at ${BB_TAR}, skipping."
fi

echo "Done! Next run ./scripts/build-kernel.sh and ./scripts/build-rootfs.sh"
