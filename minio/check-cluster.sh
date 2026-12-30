#!/usr/bin/env bash
# ==============================================================================
# MinIO 三节点集群巡检脚本（在任意节点上以 root 执行）
# ==============================================================================
set -u

NODES=(10.2.1.137 10.2.1.138 10.2.1.139)
HOST_NAMES=(minio1 minio2 minio3)
API_PORT="${API_PORT:-9000}"
CONSOLE_PORT="${CONSOLE_PORT:-9001}"
DRIVES_PER_NODE="${DRIVES_PER_NODE:-1}"
DATA_ROOT="${DATA_ROOT:-/data/minio}"
drive_dir() { if (( DRIVES_PER_NODE == 1 )); then echo "${DATA_ROOT}"; else echo "${DATA_ROOT}/disk${1}"; fi; }

echo "==================== 系统信息 ===================="
hostname; cat /etc/redhat-release; timedatectl | grep -E 'Time zone|NTP service|System clock'
echo ""
echo "==================== 版本与主机名解析 ===================="
/usr/local/bin/minio --version 2>/dev/null | head -n 2 || echo "minio 未安装"
grep -A5 '# >>> MINIO CLUSTER >>>' /etc/hosts || true
echo ""
echo "==================== 服务状态 ===================="
systemctl status minio.service --no-pager | head -n 12 || true
ss -lntp | grep -E ":(${API_PORT}|${CONSOLE_PORT})\b" || echo "未监听 ${API_PORT}/${CONSOLE_PORT}"
echo ""
echo "==================== 数据目录 ===================="
for n in $(seq 1 "$DRIVES_PER_NODE"); do
    d="$(drive_dir "$n")"
    findmnt -o TARGET,SOURCE,FSTYPE,SIZE,USED,AVAIL -T "$d" || echo "${d} 不存在"
done
echo ""
echo "==================== 配置一致性 ===================="
sha256sum /etc/default/minio 2>/dev/null || echo "/etc/default/minio 不存在"
grep -E '^(MINIO_VOLUMES|MINIO_OPTS|MINIO_STORAGE_CLASS_STANDARD)=' /etc/default/minio 2>/dev/null || true
echo ""
echo "==================== 节点健康探测 ===================="
for i in "${!NODES[@]}"; do
    ip="${NODES[$i]}"; name="${HOST_NAMES[$i]}"
    code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 "http://${ip}:${API_PORT}/minio/health/live" || echo "000")
    ready=$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 "http://${ip}:${API_PORT}/minio/health/cluster" || echo "000")
    printf "  %-8s %-14s  live=%s  cluster=%s\n" "$name" "$ip" "$code" "$ready"
done
echo ""
echo "==================== 最近日志 ===================="
journalctl -u minio.service -n 25 --no-pager 2>/dev/null || true
