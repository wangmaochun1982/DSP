#!/usr/bin/env bash
# ==============================================================================
# 从控制机一键部署到 10.2.1.137 / 138 / 139（按节点顺序执行）
#
# 推荐：先配置 SSH 免密登录（ssh-copy-id root@10.2.1.137 等），再执行：
#   bash deploy-all.sh
#
# 其他方式:
#   SSH_USER=root SSH_KEY=~/.ssh/id_rsa bash deploy-all.sh
#   SSH_PASS='xxx' bash deploy-all.sh          # 需已安装 sshpass
#   DRIVES_PER_NODE=4 MINIO_PACKAGE=aistor bash deploy-all.sh
# ==============================================================================
set -euo pipefail

NODES=(10.2.1.137 10.2.1.138 10.2.1.139)
SSH_USER="${SSH_USER:-root}"
SSH_KEY="${SSH_KEY:-}"
SSH_PASS="${SSH_PASS:-}"
DRIVES_PER_NODE="${DRIVES_PER_NODE:-1}"
DATA_ROOT="${DATA_ROOT:-/data/minio}"
PARITY="${PARITY:-EC:1}"
MINIO_PACKAGE="${MINIO_PACKAGE:-community}"
AUTO_PREPARE_DISKS="${AUTO_PREPARE_DISKS:-no}"
DISK_DEVICES="${DISK_DEVICES:-}"
MINIO_ROOT_USER="${MINIO_ROOT_USER:-minioadmin}"

if [[ -z "${MINIO_ROOT_PASSWORD:-}" ]]; then
    MINIO_ROOT_PASSWORD="$(tr -dc 'A-Za-z0-9_-' </dev/urandom | head -c 24)"
    echo "[INFO] 自动生成 Root 密码: ${MINIO_ROOT_PASSWORD}（三节点一致，请妥善保存）"
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TMPDIR="$(mktemp -d)"
trap 'rm -rf "$TMPDIR"' EXIT

ssh_opts=(-o StrictHostKeyChecking=accept-new -o ConnectTimeout=10)
[[ -n "$SSH_KEY" ]] && ssh_opts+=(-i "$SSH_KEY")

if [[ -n "$SSH_PASS" ]]; then
    command -v sshpass >/dev/null 2>&1 || { echo "[ERROR] 使用 SSH_PASS 需要安装 sshpass，或改用 SSH 免密登录"; exit 1; }
    ssh_cmd=(sshpass -p "$SSH_PASS" ssh "${ssh_opts[@]}")
    scp_cmd=(sshpass -p "$SSH_PASS" scp "${ssh_opts[@]}")
else
    ssh_cmd=(ssh "${ssh_opts[@]}")
    scp_cmd=(scp "${ssh_opts[@]}")
fi

cp "$SCRIPT_DIR"/minio-deploy.sh "$SCRIPT_DIR"/prepare-disks.sh "$SCRIPT_DIR"/check-cluster.sh "$TMPDIR/"
cat > "$TMPDIR/env.sh" <<EOF
export MINIO_ROOT_USER='${MINIO_ROOT_USER}'
export MINIO_ROOT_PASSWORD='${MINIO_ROOT_PASSWORD}'
export DRIVES_PER_NODE='${DRIVES_PER_NODE}'
export DATA_ROOT='${DATA_ROOT}'
export PARITY='${PARITY}'
export MINIO_PACKAGE='${MINIO_PACKAGE}'
export AUTO_PREPARE_DISKS='${AUTO_PREPARE_DISKS}'
export DISK_DEVICES='${DISK_DEVICES}'
EOF
chmod 600 "$TMPDIR/env.sh"
tar czf "$TMPDIR/minio-cluster.tgz" -C "$TMPDIR" minio-deploy.sh prepare-disks.sh check-cluster.sh env.sh

for ip in "${NODES[@]}"; do
    echo ""
    echo "========== 部署节点 ${ip} =========="
    "${scp_cmd[@]}" "$TMPDIR/minio-cluster.tgz" "${SSH_USER}@${ip}:/tmp/minio-cluster.tgz"
    "${ssh_cmd[@]}" "${SSH_USER}@${ip}" \
        "mkdir -p /opt/minio-cluster && tar xzf /tmp/minio-cluster.tgz -C /opt/minio-cluster && chmod +x /opt/minio-cluster/*.sh && source /opt/minio-cluster/env.sh && bash /opt/minio-cluster/minio-deploy.sh"
done

echo ""
echo "========== 全部节点部署完成 =========="
echo "  S3 API  : http://${NODES[0]}:9000"
echo "  Console : http://${NODES[0]}:9001"
echo "  Root    : ${MINIO_ROOT_USER} / ${MINIO_ROOT_PASSWORD}"
echo "  请在任意节点执行 bash /opt/minio-cluster/check-cluster.sh 复核集群状态"
