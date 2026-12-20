#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KERNEL_IMG="${PROJECT_DIR}/build/kernel/arch/arm64/boot/Image"
INITRAMFS="${PROJECT_DIR}/initramfs/initramfs.cpio.gz"
GDB_PORT="${GDB_PORT:-1234}"

if [ ! -f "${KERNEL_IMG}" ]; then
    echo "Error: Kernel image not found at ${KERNEL_IMG}"
    echo "Run ${PROJECT_DIR}/scripts/build-kernel.sh first."
    exit 1
fi

if [ ! -f "${INITRAMFS}" ]; then
    echo "Error: Initramfs not found at ${INITRAMFS}"
    echo "Run ${PROJECT_DIR}/scripts/build-rootfs.sh first."
    exit 1
fi

DEBUG_FLAGS=()
if [ "${1:-}" = "--debug" ] || [ "${1:-}" = "-d" ]; then
    echo "Starting QEMU PAUSED, waiting for GDB on tcp::${GDB_PORT}..."
    echo "In another terminal, run: ${PROJECT_DIR}/scripts/run-gdb.sh"
    DEBUG_FLAGS=(-gdb "tcp::${GDB_PORT}" -S)
elif [ "${1:-}" = "--gdb-nowait" ]; then
    echo "Starting QEMU with GDB server on tcp::${GDB_PORT} (not paused)..."
    DEBUG_FLAGS=(-gdb "tcp::${GDB_PORT}")
fi

echo "Tip: Press Ctrl-A then X to exit QEMU."
exec qemu-system-aarch64 \
    -machine virt \
    -cpu cortex-a53 \
    -smp 2 \
    -m 1024 \
    -nographic \
    -kernel "${KERNEL_IMG}" \
    -initrd "${INITRAMFS}" \
    -append "console=ttyAMA0 earlycon nokaslr rdinit=/init" \
    "${DEBUG_FLAGS[@]}"
