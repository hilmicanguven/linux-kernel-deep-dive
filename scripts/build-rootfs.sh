#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BB_VER="1.36.1"
BB_TAR="${PROJECT_DIR}/rootfs/busybox-${BB_VER}.tar.bz2"
BB_SRC="${PROJECT_DIR}/rootfs/busybox-${BB_VER}"
BB_BUILD="${PROJECT_DIR}/build/busybox"
STAGE="${PROJECT_DIR}/rootfs/stage"
INITRAMFS_OUT="${PROJECT_DIR}/initramfs/initramfs.cpio.gz"
NFSROOT="${PROJECT_DIR}/nfsroot"
JOBS="${JOBS:-$(nproc)}"

export ARCH=arm64
export CROSS_COMPILE=aarch64-linux-gnu-

if [ ! -d "${BB_SRC}" ]; then
    echo "=== Extracting BusyBox ${BB_VER} ==="
    tar -xf "${BB_TAR}" -C "${PROJECT_DIR}/rootfs"
fi

mkdir -p "${BB_BUILD}"

if [ ! -f "${BB_BUILD}/busybox" ] || [ "${REBUILD_BB:-0}" = "1" ]; then
    echo "=== Configuring and cross-compiling BusyBox (static ARM64) ==="
    make -C "${BB_SRC}" O="${BB_BUILD}" defconfig
    sed -i 's/# CONFIG_STATIC is not set/CONFIG_STATIC=y/' "${BB_BUILD}/.config"
    sed -i 's/CONFIG_TC=y/# CONFIG_TC is not set/' "${BB_BUILD}/.config"
    make -C "${BB_SRC}" O="${BB_BUILD}" oldconfig < /dev/null
    make -C "${BB_SRC}" O="${BB_BUILD}" -j"${JOBS}"
fi

echo "=== Staging minimal ARM64 root filesystem ==="
rm -rf "${STAGE}"
mkdir -p "${STAGE}"
make -C "${BB_SRC}" O="${BB_BUILD}" CONFIG_PREFIX="${STAGE}" install

mkdir -p "${STAGE}"/{dev,proc,sys,tmp,run,etc/init.d,root,lib/modules}

cat > "${STAGE}/etc/passwd" << 'EOF'
root:x:0:0:root:/root:/bin/sh
EOF

cat > "${STAGE}/etc/group" << 'EOF'
root:x:0:
EOF

cat > "${STAGE}/etc/hostname" << 'EOF'
linux-kernel-deep-dive
EOF

cat > "${STAGE}/init" << 'EOF'
#!/bin/sh
mount -t proc none /proc
mount -t sysfs none /sys
mount -t devtmpfs none /dev 2>/dev/null || true
mkdir -p /dev/pts /sys/kernel/debug
mount -t devpts none /dev/pts 2>/dev/null || true
mount -t debugfs none /sys/kernel/debug 2>/dev/null || true

hostname -F /etc/hostname 2>/dev/null || true
echo 7 > /proc/sys/kernel/printk 2>/dev/null || true

echo ""
echo "==================================================="
echo "  Linux Kernel Deep Dive — ARM64 Lab (QEMU & BeaglePlay)"
echo "  Kernel: $(uname -a)"
echo "  Modules in /root/modules (if built):"
ls -la /root/modules 2>/dev/null || true
echo "==================================================="
echo ""

# Launch interactive shell with a controlling terminal (enables Ctrl-C & job control)
while true; do
    setsid cttyhack /bin/sh
done
EOF
chmod +x "${STAGE}/init"

# Also replace /sbin/init symlink with our /init script for NFS root boot compatibility
rm -f "${STAGE}/sbin/init"
cp "${STAGE}/init" "${STAGE}/sbin/init"

# Copy any built custom kernel modules into /root/modules inside the rootfs
mkdir -p "${STAGE}/root/modules"
find "${PROJECT_DIR}/modules" -maxdepth 2 -name "*.ko" -exec cp -v {} "${STAGE}/root/modules/" \; 2>/dev/null || true

echo "=== Packing initramfs (${INITRAMFS_OUT}) ==="
mkdir -p "$(dirname "${INITRAMFS_OUT}")"
(cd "${STAGE}" && find . -print0 | cpio --null -ov --format=newc 2>/dev/null | gzip -9 > "${INITRAMFS_OUT}")

echo "=== Syncing starter rootfs to NFS export (${NFSROOT}) ==="
mkdir -p "${NFSROOT}"
cp -a --remove-destination "${STAGE}/." "${NFSROOT}/"

echo ""
echo "Rootfs & initramfs ready!"
echo "  QEMU initramfs : ${INITRAMFS_OUT} ($(du -h "${INITRAMFS_OUT}" | cut -f1))"
echo "  NFS rootfs     : ${NFSROOT}"
