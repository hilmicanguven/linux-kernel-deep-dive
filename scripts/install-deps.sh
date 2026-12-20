#!/usr/bin/env bash
set -euo pipefail

echo "Installing ARM64 kernel build, QEMU/GDB debugging, and TFTP/NFS packages..."
sudo apt-get update
sudo apt-get install -y \
    git \
    build-essential \
    gcc-aarch64-linux-gnu \
    binutils-aarch64-linux-gnu \
    bison \
    flex \
    bc \
    libssl-dev \
    libncurses-dev \
    libelf-dev \
    device-tree-compiler \
    u-boot-tools \
    gdb-multiarch \
    qemu-system-arm \
    cpio \
    curl \
    xz-utils \
    tftpd-hpa \
    nfs-kernel-server \
    picocom

echo "All dependencies installed successfully."
