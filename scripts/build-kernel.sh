#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KSRC="${PROJECT_DIR}/kernel/linux"
KBUILD="${PROJECT_DIR}/build/kernel"
FRAG="${PROJECT_DIR}/kernel/beagleplay-debug.config"
JOBS="${JOBS:-$(nproc)}"

export ARCH=arm64
export CROSS_COMPILE=aarch64-linux-gnu-

FAST_MODE="${FAST:-0}"
for arg in "$@"; do
    case "$arg" in
        --fast|-f) FAST_MODE=1 ;;
        -h|--help)
            echo "Usage: $0 [--fast|-f]"
            echo "  (default)  Full build: Image, Image.gz, modules, BeaglePlay DTB, scripts_gdb"
            echo "  --fast,-f  Fast rebuild: only builds Image (skips modules, Image.gz, DTB, scripts_gdb)"
            echo "  RECONFIG=1 Regenerate .config from defconfig + beagleplay-debug.config"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg (use --help)" >&2
            exit 1
            ;;
    esac
done

mkdir -p "${KBUILD}"

if [ ! -f "${KBUILD}/.config" ] || [ "${RECONFIG:-0}" = "1" ]; then
    echo "=== [1/4] Configuring ARM64 kernel (defconfig + beagleplay-debug.config) ==="
    make -C "${KSRC}" O="${KBUILD}" defconfig
    "${KSRC}/scripts/kconfig/merge_config.sh" -m -O "${KBUILD}" "${KBUILD}/.config" "${FRAG}"
    make -C "${KSRC}" O="${KBUILD}" olddefconfig
fi

if [ "${FAST_MODE}" = "1" ]; then
    echo "=== [FAST] Rebuilding kernel Image only (-j${JOBS}) ==="
    make -C "${KSRC}" O="${KBUILD}" -j"${JOBS}" Image
    mkdir -p "${PROJECT_DIR}/tftpboot"
    cp -u "${KBUILD}/arch/arm64/boot/Image" "${PROJECT_DIR}/tftpboot/Image"
    echo ""
    echo "Fast kernel rebuild complete!"
    echo "  Kernel Image : ${KBUILD}/arch/arm64/boot/Image"
    echo "  Debug ELF    : ${KBUILD}/vmlinux"
    exit 0
fi

echo "=== [2/4] Building Image, Image.gz, modules, and BeaglePlay DTB (-j${JOBS}) ==="
make -C "${KSRC}" O="${KBUILD}" -j"${JOBS}" Image Image.gz modules ti/k3-am625-beagleplay.dtb

echo "=== [3/4] Building GDB Python helper scripts (scripts_gdb) ==="
make -C "${KSRC}" O="${KBUILD}" -j"${JOBS}" scripts_gdb

echo "=== [4/4] Staging TFTP boot artifacts ==="
mkdir -p "${PROJECT_DIR}/tftpboot"
cp -v "${KBUILD}/arch/arm64/boot/Image" "${PROJECT_DIR}/tftpboot/Image"
cp -v "${KBUILD}/arch/arm64/boot/Image.gz" "${PROJECT_DIR}/tftpboot/Image.gz"
cp -v "${KBUILD}/arch/arm64/boot/dts/ti/k3-am625-beagleplay.dtb" "${PROJECT_DIR}/tftpboot/k3-am625-beagleplay.dtb"

echo ""
echo "Kernel build complete!"
echo "  Kernel Image : ${KBUILD}/arch/arm64/boot/Image"
echo "  Debug ELF    : ${KBUILD}/vmlinux"
echo "  BeaglePlay DTB: ${KBUILD}/arch/arm64/boot/dts/ti/k3-am625-beagleplay.dtb"
