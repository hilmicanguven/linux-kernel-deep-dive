#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TFTP_DIR="${PROJECT_DIR}/tftpboot"
NFS_DIR="${PROJECT_DIR}/nfsroot"
SUBNET="${1:-192.168.1.0/24}"

echo "Configuring TFTP (${TFTP_DIR}) and NFS (${NFS_DIR}) for subnet ${SUBNET}..."
echo "Usage: sudo $0 [SUBNET]   (default: 192.168.1.0/24, or pass '*' for any local LAN)"

mkdir -p "${TFTP_DIR}" "${NFS_DIR}"

# Configure tftpd-hpa
cat > /etc/default/tftpd-hpa << EOF
TFTP_USERNAME="tftp"
TFTP_DIRECTORY="${TFTP_DIR}"
TFTP_ADDRESS=":69"
TFTP_OPTIONS="--secure --create"
EOF

chmod -R a+rX "${TFTP_DIR}"
# Allow tftp user to traverse parent directories down to PROJECT_DIR
_dir="${PROJECT_DIR}"
while [ "${_dir}" != "/" ]; do
    chmod o+x "${_dir}" || true
    _dir="$(dirname "${_dir}")"
done

# Configure NFS export (idempotent)
EXPORT_LINE="${NFS_DIR} ${SUBNET}(rw,sync,no_subtree_check,no_root_squash)"
if grep -qF "${NFS_DIR}" /etc/exports; then
    echo "Updating existing ${NFS_DIR} entry in /etc/exports..."
    sed -i "\|^${NFS_DIR} |c\\${EXPORT_LINE}" /etc/exports
else
    echo "Adding ${NFS_DIR} to /etc/exports..."
    echo "${EXPORT_LINE}" >> /etc/exports
fi

exportfs -ra
systemctl restart tftpd-hpa
systemctl restart nfs-kernel-server

echo ""
echo "=== TFTP & NFS Status ==="
systemctl --no-pager is-active tftpd-hpa nfs-kernel-server
exportfs -v
echo ""
echo "Done! Your PC's IP addresses:"
ip -br -4 addr show
