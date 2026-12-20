#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KBUILD="${PROJECT_DIR}/build/kernel"
VMLINUX="${KBUILD}/vmlinux"
GDB_PORT="${GDB_PORT:-1234}"

if [ ! -f "${VMLINUX}" ]; then
    echo "Error: vmlinux not found at ${VMLINUX}"
    echo "Run ${PROJECT_DIR}/scripts/build-kernel.sh first."
    exit 1
fi

echo "Launching gdb-multiarch for ${VMLINUX} (connecting to localhost:${GDB_PORT})..."
echo "Useful commands once connected:"
echo "  hbreak start_kernel    # Set hardware breakpoint at kernel C entry"
echo "  c                      # Continue boot"
echo "  bt / n / s / list      # Backtrace, next, step, show source"
echo "  lx-dmesg               # Print kernel ring buffer"
echo "  lx-ps                  # List kernel tasks"
echo "  lx-symbols             # Load symbols for insmod'd .ko modules"
echo "  list                   # List source file content"
echo "  info local             # List local variables"
echo "  info args              # List function arguments"
echo "  where                  # See where you are here"
echo ""

exec gdb-multiarch \
    -iex "add-auto-load-safe-path ${PROJECT_DIR}" \
    "${VMLINUX}" \
    -ex "set architecture aarch64" \
    -ex "target remote :${GDB_PORT}"
