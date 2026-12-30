#!/usr/bin/env bash
# ==============================================================================
# Rocky Linux 9 三节点分布式 MinIO 一键部署脚本（在每台节点上以 root 执行）
# 节点: 10.2.1.137(minio1) / 10.2.1.138(minio2) / 10.2.1.139(minio3)
# 数据目录: /data/minio（3 节点 x 1 目录 = 3 盘，EC:1，可容忍 1 节点故障）
#
# 用法:
#   export MINIO_ROOT_USER=minioadmin
#   export MINIO_ROOT_PASSWORD='YourStrongPassw0rd!'
#   bash minio-deploy.sh
#
# 可选环境变量:
#   DATA_ROOT=/data/minio          数据目录（DRIVES_PER_NODE>1 时其下建 disk1..diskN）
#   DRIVES_PER_NODE=1              每节点目录/盘数（1 时直接用 DATA_ROOT）
#   MINIO_PACKAGE=community|aistor    默认 community（AGPLv3 社区版）
#   PARITY=EC:1                    纠删码奇偶校验（3 盘最大 EC:1）
#   AUTO_PREPARE_DISKS=no          设为 yes 时自动格式化 DISK_DEVICES（危险）
#   DISK_DEVICES="/dev/sdb /dev/sdc"
# ==============================================================================
set -euo pipefail

# ---------- 基础配置 ----------
NODES=(10.2.1.137 10.2.1.138 10.2.1.139)
HOST_NAMES=(minio1 minio2 minio3)
API_PORT="${API_PORT:-9000}"
CONSOLE_PORT="${CONSOLE_PORT:-9001}"
DRIVES_PER_NODE="${DRIVES_PER_NODE:-1}"
DATA_ROOT="${DATA_ROOT:-/data/minio}"
MINIO_PACKAGE="${MINIO_PACKAGE:-community}"
PARITY="${PARITY:-EC:1}"
AUTO_PREPARE_DISKS="${AUTO_PREPARE_DISKS:-no}"
DISK_DEVICES=(${DISK_DEVICES:-})
ENABLE_CHRONY="${ENABLE_CHRONY:-yes}"

MINIO_ROOT_USER="${MINIO_ROOT_USER:-}"
MINIO_ROOT_PASSWORD="${MINIO_ROOT_PASSWORD:-}"

log()  { echo -e "\033[32m[INFO]\033[0m $(date '+%F %T') $*"; }
warn() { echo -e "\033[33m[WARN]\033[0m $*"; }
die()  { echo -e "\033[31m[ERROR]\033[0m $*" >&2; exit 1; }

drive_dir() {
    if (( DRIVES_PER_NODE == 1 )); then echo "${DATA_ROOT}"; else echo "${DATA_ROOT}/disk${1}"; fi
}

# ---------- 前置检查 ----------
[[ $(id -u) -eq 0 ]] || die "请使用 root 用户执行"
[[ -f /etc/redhat-release ]] || die "本脚本仅适用于 Rocky/RHEL 系列"
grep -qE 'release 9\.' /etc/redhat-release || warn "非 Rocky/RHEL 9，请确认兼容性"

(( ${#NODES[@]} == ${#HOST_NAMES[@]} )) || die "NODES 与 HOST_NAMES 数量不一致"
(( ${#NODES[@]} >= 2 && DRIVES_PER_NODE >= 1 )) || die "分布式 MinIO 至少需要 2 个节点、每节点至少 1 个目录"
[[ -n "$MINIO_ROOT_USER" && -n "$MINIO_ROOT_PASSWORD" ]] || die "请设置 MINIO_ROOT_USER 与 MINIO_ROOT_PASSWORD 环境变量，且三节点必须一致"
(( ${#MINIO_ROOT_PASSWORD} >= 8 )) || die "MINIO_ROOT_PASSWORD 长度至少 8 位"

log "开始部署：${#NODES[@]} 节点 x ${DRIVES_PER_NODE} 盘，数据目录 ${DATA_ROOT}，端口 ${API_PORT}/${CONSOLE_PORT}"

# ---------- 1. 安装基础依赖 ----------
for pkg in wget curl xfsprogs util-linux policycoreutils-python-utils chrony; do
    rpm -q "$pkg" >/dev/null 2>&1 || { log "安装依赖: $pkg"; dnf install -y "$pkg" >/dev/null; }
done

# ---------- 2. 配置顺序主机名解析（MinIO 分布式要求 {1...3} 扩展表示法）----------
log "配置 /etc/hosts 顺序主机名"
cp -a /etc/hosts "/etc/hosts.bak.$(date +%Y%m%d%H%M%S)"
sed -i '/# >>> MINIO CLUSTER >>>/,/# <<< MINIO CLUSTER <<</d' /etc/hosts
{
    echo '# >>> MINIO CLUSTER >>>'
    for i in "${!NODES[@]}"; do
        echo "${NODES[$i]} ${HOST_NAMES[$i]}"
    done
    echo '# <<< MINIO CLUSTER <<<'
} >> /etc/hosts
for i in "${!NODES[@]}"; do
    getent hosts "${HOST_NAMES[$i]}" | grep -q "${NODES[$i]}" || die "主机名解析失败: ${HOST_NAMES[$i]}"
done

# ---------- 3. 时间同步 ----------
if [[ "$ENABLE_CHRONY" == "yes" ]]; then
    log "启用 chronyd 时间同步"
    systemctl enable --now chronyd >/dev/null 2>&1 || warn "chronyd 启动失败，请人工检查"
fi

# ---------- 4. 磁盘准备与检查 ----------
if [[ "$AUTO_PREPARE_DISKS" == "yes" ]]; then
    (( ${#DISK_DEVICES[@]} == DRIVES_PER_NODE )) || die "AUTO_PREPARE_DISKS=yes 时 DISK_DEVICES 数量需等于 DRIVES_PER_NODE (${DRIVES_PER_NODE})"
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    [[ -f "$SCRIPT_DIR/prepare-disks.sh" ]] || die "找不到 prepare-disks.sh"
    CONFIRM_WIPE=YES DISK_DEVICES="${DISK_DEVICES[*]}" DRIVES_PER_NODE="$DRIVES_PER_NODE" DATA_ROOT="$DATA_ROOT" \
        bash "$SCRIPT_DIR/prepare-disks.sh"
fi

log "校验 ${DRIVES_PER_NODE} 个数据目录（$(drive_dir 1)）"
for n in $(seq 1 "$DRIVES_PER_NODE"); do
    d="$(drive_dir "$n")"
    mkdir -p "$d"
    fstype="$(findmnt -n -o FSTYPE -T "$d" || true)"
    [[ "$fstype" == "xfs" ]] || die "${d} 所在文件系统为 ${fstype:-未挂载}，MinIO 要求 XFS"
    if [[ -n "$(ls -A "$d")" ]]; then
        die "${d} 非空，MinIO 数据目录必须为空"
    fi
    log "  盘 ${n}: ${d} <- $(findmnt -n -o SOURCE -T "$d") (xfs)"
done

# ---------- 5. 安装 MinIO RPM ----------
case "$MINIO_PACKAGE" in
    community)
        # AGPLv3 社区版归档镜像（官方 dl.min.io 已下线社区版，国内镜像可访问）
        RPM_URL="https://dl.minio.org.cn/server/minio/release/linux-amd64/archive/minio-20250422221226.0.0-1.x86_64.rpm"
        RPM_SHA="3c0afcc5a09effdc6093650e938d3b0c08443756a7cbbfd36750b9203b94cd89"
        ;;
    aistor)
        # 当前官方 AIStor 版本（MinIO Software License，官方文档面向 RHEL 10+）
        RPM_URL="https://dl.min.io/aistor/minio/release/linux-amd64/aistor-20260919170525.0.0-1.x86_64.rpm"
        RPM_SHA="d0dbbb99209140334fe2628837ead27d96ba5a0dddb16bac623b51315fc73ee2"
        ;;
    *) die "MINIO_PACKAGE 仅支持 community 或 aistor" ;;
esac

if [[ -x /usr/local/bin/minio ]]; then
    log "MinIO 已安装: $(/usr/local/bin/minio --version | head -n 1)"
else
    log "下载 MinIO RPM: $RPM_URL"
    curl -fSL --retry 3 -o /tmp/minio-server.rpm "$RPM_URL"
    echo "${RPM_SHA}  /tmp/minio-server.rpm" | sha256sum -c - || die "RPM 校验和不匹配，已中止"
    dnf install -y /tmp/minio-server.rpm
    rm -f /tmp/minio-server.rpm
    log "安装完成: $(/usr/local/bin/minio --version | head -n 1)"
fi

# ---------- 6. 确认 root 对数据目录的权限（直接以 root 运行）----------
for n in $(seq 1 "$DRIVES_PER_NODE"); do
    chown -R root:root "$(drive_dir "$n")"
    chmod -R u+rwx "$(drive_dir "$n")"
done

# ---------- 7. 生成 /etc/default/minio（三节点必须完全一致）----------
host_range="{1...${#NODES[@]}}"
if (( DRIVES_PER_NODE == 1 )); then
    volume_path="${DATA_ROOT}"
    selinux_path="${DATA_ROOT}(/.*)?"
else
    volume_path="${DATA_ROOT}/disk{1...${DRIVES_PER_NODE}}"
    selinux_path="${DATA_ROOT}/disk[0-9]+(/.*)?"
fi
log "写入 /etc/default/minio"
cat > /etc/default/minio <<EOF
# >>> MINIO CLUSTER CONFIG >>>
MINIO_VOLUMES="http://minio${host_range}:${API_PORT}${volume_path}"
MINIO_OPTS="--console-address :${CONSOLE_PORT} --address :${API_PORT}"
MINIO_ROOT_USER=${MINIO_ROOT_USER}
MINIO_ROOT_PASSWORD=${MINIO_ROOT_PASSWORD}
MINIO_STORAGE_CLASS_STANDARD=${PARITY}
MINIO_CONFIG_ENV_FILE=/etc/default/minio
# <<< MINIO CLUSTER CONFIG <<<
EOF
chmod 600 /etc/default/minio
chown root:root /etc/default/minio

# ---------- 8. 配置 systemd 服务 ----------
log "配置 systemd 服务"
cat > /etc/systemd/system/minio.service <<'EOF'
[Unit]
Description=MinIO Object Storage Server
Documentation=https://docs.min.io/
Wants=network-online.target
After=network-online.target
AssertFileIsExecutable=/usr/local/bin/minio

[Service]
WorkingDirectory=/usr/local
User=root
Group=root
ProtectProc=invisible
EnvironmentFile=-/etc/default/minio
ExecStartPre=/bin/bash -c 'if [ -z "${MINIO_VOLUMES}" ]; then echo "MINIO_VOLUMES not set in /etc/default/minio"; exit 1; fi'
ExecStart=/usr/local/bin/minio server $MINIO_OPTS $MINIO_VOLUMES
Restart=always
LimitNOFILE=65536
TasksMax=infinity
TimeoutStopSec=infinity
SendSIGKILL=no

[Install]
WantedBy=multi-user.target
EOF

# ---------- 9. 防火墙与 SELinux ----------
if systemctl is-active --quiet firewalld; then
    log "开放防火墙端口 ${API_PORT}/${CONSOLE_PORT}"
    firewall-cmd --permanent --add-port="${API_PORT}/tcp" --add-port="${CONSOLE_PORT}/tcp" >/dev/null
    firewall-cmd --reload >/dev/null
fi

if command -v getenforce >/dev/null 2>&1 && [[ "$(getenforce)" != "Disabled" ]]; then
    log "配置 SELinux 端口与数据目录上下文"
    semanage port -a -t http_port_t -p tcp "$API_PORT" 2>/dev/null || \
        semanage port -m -t http_port_t -p tcp "$API_PORT" 2>/dev/null || true
    semanage port -a -t http_port_t -p tcp "$CONSOLE_PORT" 2>/dev/null || \
        semanage port -m -t http_port_t -p tcp "$CONSOLE_PORT" 2>/dev/null || true
    semanage fcontext -a -t var_lib_t "${selinux_path}" 2>/dev/null || \
        semanage fcontext -m -t var_lib_t "${selinux_path}" 2>/dev/null || true
    restorecon -RF "${DATA_ROOT}" 2>/dev/null || true
fi

# ---------- 10. 启动服务 ----------
log "启动并启用 minio.service"
systemctl daemon-reload
systemctl enable --now minio.service

ok=0
for i in $(seq 1 30); do
    if curl -sf --max-time 2 "http://127.0.0.1:${API_PORT}/minio/health/live" >/dev/null; then
        ok=1; break
    fi
    sleep 1
done
(( ok == 1 )) || { journalctl -u minio.service -n 40 --no-pager; die "MinIO 健康检查未通过，请查看上方日志"; }

echo ""
log "本节点部署完成"
echo "  /etc/default/minio SHA256: $(sha256sum /etc/default/minio | awk '{print $1}')"
echo "  S3 API   : http://${NODES[0]}:${API_PORT}  (三节点均可访问)"
echo "  Console  : http://${NODES[0]}:${CONSOLE_PORT}"
echo "  账号     : ${MINIO_ROOT_USER}"
echo "  校验命令 : bash check-cluster.sh"
echo ""
