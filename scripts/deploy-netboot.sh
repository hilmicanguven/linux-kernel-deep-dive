#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KSRC="${PROJECT_DIR}/kernel/linux"
KBUILD="${PROJECT_DIR}/build/kernel"
TFTP_DIR="${PROJECT_DIR}/tftpboot"
NFS_DIR="${PROJECT_DIR}/nfsroot"

export ARCH=arm64
export CROSS_COMPILE=aarch64-linux-gnu-

echo "=== Copying Kernel Image & BeaglePlay DTB to ${TFTP_DIR} ==="
mkdir -p "${TFTP_DIR}"
cp -v "${KBUILD}/arch/arm64/boot/Image" "${TFTP_DIR}/Image"
cp -v "${KBUILD}/arch/arm64/boot/Image.gz" "${TFTP_DIR}/Image.gz"
cp -v "${KBUILD}/arch/arm64/boot/dts/ti/k3-am625-beagleplay.dtb" "${TFTP_DIR}/k3-am625-beagleplay.dtb"

echo "=== Installing in-tree kernel modules to ${NFS_DIR} ==="
make -C "${KSRC}" O="${KBUILD}" INSTALL_MOD_PATH="${NFS_DIR}" modules_install

echo "=== Copying custom out-of-tree modules to ${NFS_DIR}/root/modules ==="
mkdir -p "${NFS_DIR}/root/modules"
find "${PROJECT_DIR}/modules" -maxdepth 2 -name "*.ko" -exec cp -v {} "${NFS_DIR}/root/modules/" \; 2>/dev/null || true

echo ""
echo "Deployment to TFTP + NFS complete!"
ls -lh "${TFTP_DIR}"
