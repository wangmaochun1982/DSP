#!/usr/bin/env bash
# ==============================================================================
# 危险操作：格式化 DISK_DEVICES 中列出的磁盘为 XFS 并挂载（写入 fstab）
#   DRIVES_PER_NODE=1 时挂载到 /data/minio
#   DRIVES_PER_NODE>1 时挂载到 /data/minio/disk1、disk2 ...
# 磁盘上的所有数据将被永久清除！请务必确认 DISK_DEVICES 列表无误。
#
# 用法示例（单盘，每节点执行，按实际盘符调整）:
#   DISK_DEVICES="/dev/sdb" CONFIRM_WIPE=YES bash prepare-disks.sh
# ==============================================================================
set -euo pipefail

DISK_DEVICES=(${DISK_DEVICES:-})
DATA_ROOT="${DATA_ROOT:-/data/minio}"
DRIVES_PER_NODE="${DRIVES_PER_NODE:-1}"
CONFIRM_WIPE="${CONFIRM_WIPE:-NO}"

log()  { echo -e "\033[32m[INFO]\033[0m $*"; }
die()  { echo -e "\033[31m[ERROR]\033[0m $*" >&2; exit 1; }

[[ $(id -u) -eq 0 ]] || die "请使用 root 用户执行"
[[ "$CONFIRM_WIPE" == "YES" ]] || die "拒绝执行：请显式设置 CONFIRM_WIPE=YES 以确认格式化磁盘（数据将全部丢失）"
(( ${#DISK_DEVICES[@]} > 0 )) || die "请通过 DISK_DEVICES 指定待格式化磁盘，例如 DISK_DEVICES='/dev/sdb /dev/sdc'"
(( ${#DISK_DEVICES[@]} == DRIVES_PER_NODE )) || die "DISK_DEVICES 数量(${#DISK_DEVICES[@]})与 DRIVES_PER_NODE(${DRIVES_PER_NODE}) 不一致"

echo "即将格式化以下磁盘（全部数据将丢失）:"
for dev in "${DISK_DEVICES[@]}"; do
    [[ -b "$dev" ]] || die "$dev 不是块设备"
    findmnt -n -R "$dev" >/dev/null 2>&1 && die "$dev（或其分区）已挂载，拒绝格式化: $(findmnt -n -R "$dev" | head -n 1)"
    echo "  - $dev  $(lsblk -dn -o SIZE,MODEL "$dev" | tr -s ' ')"
done
read -r -p "输入 YES 继续: " ans
[[ "$ans" == "YES" ]] || die "已取消"

idx=0
for dev in "${DISK_DEVICES[@]}"; do
    idx=$((idx + 1))
    if (( DRIVES_PER_NODE == 1 )); then mnt="${DATA_ROOT}"; else mnt="${DATA_ROOT}/disk${idx}"; fi
    log "格式化 $dev -> XFS"
    wipefs -a "$dev" >/dev/null
    mkfs.xfs -f "$dev" >/dev/null
    uuid="$(blkid -s UUID -o value "$dev")"
    [[ -n "$uuid" ]] || die "无法获取 $dev 的 UUID"
    mkdir -p "$mnt"
    if ! grep -q "UUID=${uuid}" /etc/fstab; then
        echo "UUID=${uuid} ${mnt} xfs defaults,noatime 0 2" >> /etc/fstab
    fi
    mount "$mnt" || die "挂载 $mnt 失败"
    log "  已挂载 $dev (UUID=${uuid}) -> ${mnt}"
done

log "磁盘准备完成，当前 XFS 挂载:"
findmnt -t xfs -o TARGET,SOURCE,FSTYPE,SIZE
