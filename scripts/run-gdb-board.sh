#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KBUILD="${PROJECT_DIR}/build/kernel"
VMLINUX="${KBUILD}/vmlinux"

GDB_PORT="${GDB_PORT:-1235}"
SERIAL_DEV="${SERIAL_DEV:-/dev/ttyUSB0}"
BAUD="${BAUD:-115200}"
DIRECT_MODE=0

for arg in "$@"; do
    case "$arg" in
        --direct)
            DIRECT_MODE=1
            ;;
        -h|--help)
            echo "Usage: $0 [--direct]"
            echo "  (default) Connect to localhost:${GDB_PORT} via scripts/kgdb-mux.py"
            echo "  --direct  Connect directly to ${SERIAL_DEV} at ${BAUD} baud (close picocom first)"
            echo "Environment overrides: GDB_PORT=1235 SERIAL_DEV=/dev/ttyUSB0 BAUD=115200"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg (use --help)" >&2
            exit 1
            ;;
    esac
done

if [ ! -f "${VMLINUX}" ]; then
    echo "Error: vmlinux not found at ${VMLINUX}"
    echo "Run ${PROJECT_DIR}/scripts/build-kernel.sh first."
    exit 1
fi

echo "Launching gdb-multiarch for physical BeaglePlay (${VMLINUX})..."
echo "Useful commands once attached:"
echo "  bt                     # Backtrace where kernel stopped"
echo "  lx-ps                  # List all running tasks"
echo "  lx-dmesg               # Dump kernel log buffer"
echo "  lx-lsmod               # List loaded kernel modules"
echo "  lx-symbols ${PROJECT_DIR}/modules/hello_debug"
echo "  b hello_proc_read      # Breakpoint in module"
echo "  c                      # Continue kernel execution"
echo "  detach                 # Detach GDB cleanly and resume BeaglePlay"
echo ""

if [ "${DIRECT_MODE}" = "1" ]; then
    echo "Target: direct serial ${SERIAL_DEV} @ ${BAUD} baud"
    exec gdb-multiarch \
        -iex "add-auto-load-safe-path ${PROJECT_DIR}" \
        "${VMLINUX}" \
        -ex "set architecture aarch64" \
        -ex "set remotetimeout 10" \
        -ex "set serial baud ${BAUD}" \
        -ex "target remote ${SERIAL_DEV}"
else
    echo "Target: multiplexed KGDB on localhost:${GDB_PORT} (via scripts/kgdb-mux.py)"
    exec gdb-multiarch \
        -iex "add-auto-load-safe-path ${PROJECT_DIR}" \
        "${VMLINUX}" \
        -ex "set architecture aarch64" \
        -ex "set remotetimeout 10" \
        -ex "target remote :${GDB_PORT}"
fi
