# Rocky Linux 9 三节点 MinIO（社区版 AGPLv3）安装步骤

> 供人工逐条确认执行。除标注 `[仅某节点]` 外，以下命令均需在 **三台节点分别以 root 执行**。
> 版本：社区版 Server `RELEASE.2025-04-22T22-12-26Z` + 社区版 Client `mc RELEASE.2025-07-21T05-28-08Z`，**无需许可证激活，支持三节点分布式**。

## 一、部署信息

| 项目             | 值                                                           |
| ---------------- | ------------------------------------------------------------ |
| 操作系统         | Rocky Linux 9（x86_64）                                      |
| 节点 1 / 主机名  | `10.2.1.137` → `minio1`                                      |
| 节点 2 / 主机名  | `10.2.1.138` → `minio2`                                      |
| 节点 3 / 主机名  | `10.2.1.139` → `minio3`                                      |
| 数据目录         | 每节点一个 `/data/minio`（共 3 个 drive，**不需要 disk1/disk2 或多块盘**） |
| 纠删码           | `EC:1`（2 份数据 + 1 份校验，可用约 66%，可容忍任意 1 台节点或 1 块盘故障） |
| S3 API / Console | `9000` / `9001`                                              |
| Server RPM       | `https://dl.minio.org.cn/server/minio/release/linux-amd64/archive/minio-20250422221226.0.0-1.x86_64.rpm` |
| Server SHA256    | `3c0afcc5a09effdc6093650e938d3b0c08443756a7cbbfd36750b9203b94cd89` |
| mc 客户端        | `https://dl.minio.org.cn/client/mc/release/linux-amd64/mc`   |
| mc SHA256        | `ea4a453be116071ab1ccbd24eb8755bf0579649f41a7b94ab9e68571bb9f4a1e` |

**执行前须知：**

1. 3 节点 × 1 目录 = 3 个 drive，MinIO 默认纠删码为 `EC:1`，可容忍 1 台节点宕机；**不能**设 `EC:2`（3 盘最多 1 份校验），也**不能**容忍 2 台同时宕机。
2. `/data/minio` 应是 **XFS** 文件系统且为空目录；可以是 `/data` 分区下的目录，也可以是单独一块 XFS 盘直接挂载到 `/data/minio`。启动后只能通过 S3 API / `mc` / Console 访问，禁止手工改动目录里的文件。
3. 三节点 `/etc/hosts`、`/etc/default/minio` 必须完全一致（步骤 11 有 SHA256 校验）。
4. Root 凭据一旦首次初始化成功就固化在后端磁盘上，**之后不可随意更改**，否则登录报 `AccessDenied`。请先在步骤 7 定好密码（示例 `Minio2026StrongKey`，建议纯字母数字）。
5. 服务**直接以 root 运行**，不创建 `minio-user`、不做用户降权；MinIO 启动时可能打印 root 运行警告，属正常提示，不影响使用。
6. 社区版为 AGPLv3 开源归档版本，官方已停止安全更新；个人/内网使用不受节点数、容量或许可证限制。

---

## 步骤 0：环境检查

- [ ] 在三台节点分别执行：

```bash
cat /etc/redhat-release
uname -m
ping -c 2 10.2.1.137
ping -c 2 10.2.1.138
ping -c 2 10.2.1.139
df -hT /data
lsblk -o NAME,SIZE,FSTYPE,MOUNTPOINT
timedatectl
```

确认：三节点互通、架构 `x86_64`、`/data` 为 `xfs`、时间基本一致。

## 步骤 1：安装基础依赖

- [ ] 三节点执行：

```bash
dnf install -y wget curl xfsprogs util-linux policycoreutils-python-utils chrony
```

## 步骤 2：配置顺序主机名（MinIO 分布式 `{1...3}` 扩展表示法要求）

- [ ] 三节点执行完全相同的内容：

```bash
cp -a /etc/hosts /etc/hosts.bak.$(date +%Y%m%d%H%M%S)
sed -i '/# >>> MINIO CLUSTER >>>/,/# <<< MINIO CLUSTER <<</d' /etc/hosts
cat >> /etc/hosts <<'EOF'
# >>> MINIO CLUSTER >>>
10.2.1.137 minio1
10.2.1.138 minio2
10.2.1.139 minio3
# <<< MINIO CLUSTER <<<
EOF
getent hosts minio1 minio2 minio3
```

## 步骤 3：启用时间同步

- [ ] 三节点执行：

```bash
systemctl enable --now chronyd
timedatectl | grep -E 'NTP service|System clock'
```

## 步骤 4：准备 `/data/minio`（二选一）

### 方案 A：直接用现有 `/data` 分区（最简单）

- [ ] 三节点执行：

```bash
df -hT /data     # 确认 FSTYPE 为 xfs
mkdir -p /data/minio
findmnt -n -o FSTYPE -T /data/minio
```

### 方案 B：单独一块 XFS 盘挂载到 `/data/minio`（推荐，数据与系统盘隔离）

- [ ] 先用 `lsblk` 核对裸盘设备名（示例 `/dev/sdb`，**切勿选到系统盘或已有数据的盘**），再逐条执行：

```bash
wipefs -a /dev/sdb
mkfs.xfs -f /dev/sdb
UUID=$(blkid -s UUID -o value /dev/sdb)
mkdir -p /data/minio
echo "UUID=${UUID} /data/minio xfs defaults,noatime 0 2" >> /etc/fstab
mount /data/minio
findmnt -t xfs -o TARGET,SOURCE,FSTYPE,SIZE
```

> 三台机器的盘符可能不同，但挂载点必须统一为 `/data/minio`；fstab 用 UUID 可避免重启后盘符漂移。不要用 RAID/LVM，MinIO 自己做纠删码。

## 步骤 5：确认 root 对数据目录的权限（无需创建专用用户）

- [ ] 三节点执行：

```bash
chown -R root:root /data/minio
chmod -R u+rwx /data/minio
ls -ld /data/minio
```

> 服务以 root 运行，不需要 `minio-user` 账号；`/data/minio` 属主保持 `root:root` 即可。

## 步骤 6：下载并安装社区版 MinIO Server RPM

- [ ] 三节点执行：

```bash
cd /tmp
wget -O minio.rpm \
  https://dl.minio.org.cn/server/minio/release/linux-amd64/archive/minio-20250422221226.0.0-1.x86_64.rpm
echo "3c0afcc5a09effdc6093650e938d3b0c08443756a7cbbfd36750b9203b94cd89  minio.rpm" | sha256sum -c -
dnf install -y minio.rpm
```

- [ ] 确认安装结果与路径：

```bash
rpm -q minio
rpm -ql minio | grep -E 'bin/minio|systemd/system/minio.service'
/usr/local/bin/minio --version
```

> 若二进制不在 `/usr/local/bin/minio`，记下实际路径并替换下文 systemd 文件中的 `/usr/local/bin/minio`。

## 步骤 7：创建 `/etc/default/minio`（三节点内容必须完全一致）

- [ ] 三节点执行（把密码改成自己的强密码，保持三节点一致）：

```bash
cat > /etc/default/minio <<'EOF'
# >>> MINIO CLUSTER CONFIG >>>
MINIO_VOLUMES="http://minio{1...3}:9000/data/minio"
MINIO_OPTS="--console-address :9001 --address :9000"
MINIO_ROOT_USER=minioadmin
MINIO_ROOT_PASSWORD=Minio2026StrongKey
MINIO_STORAGE_CLASS_STANDARD=EC:1
MINIO_CONFIG_ENV_FILE=/etc/default/minio
# <<< MINIO CLUSTER CONFIG <<<
EOF
chmod 600 /etc/default/minio
chown root:root /etc/default/minio
cat /etc/default/minio
```

> `root:root 600` 权限：systemd 以 root 读取环境文件并直接以 root 运行服务。
> 注意 `MINIO_VOLUMES` 不含 `disk{1...2}`，就是三台各自的 `/data/minio`。

## 步骤 8：配置 systemd 服务

- [ ] 三节点执行：

```bash
cat > /etc/systemd/system/minio.service <<'EOF'
[Unit]
Description=MinIO Object Storage Server
Documentation=https://min.io/docs/minio/linux/index.html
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
systemctl daemon-reload
systemctl enable minio.service
```

> 显式指定 `User=root` / `Group=root`（也可直接删掉这两行，systemd 默认即为 root）。若之前已按旧手册部署过，需 `systemctl daemon-reload && systemctl restart minio` 生效。

## 步骤 9：防火墙与 SELinux

- [ ] 三节点执行：

```bash
# 防火墙（若 firewalld 处于 active）
if systemctl is-active --quiet firewalld; then
  firewall-cmd --permanent --add-port=9000/tcp
  firewall-cmd --permanent --add-port=9001/tcp
  firewall-cmd --reload
fi

# SELinux（若非 Disabled）
if command -v getenforce >/dev/null 2>&1 && [ "$(getenforce)" != "Disabled" ]; then
  semanage port -a -t http_port_t -p tcp 9000 2>/dev/null || semanage port -m -t http_port_t -p tcp 9000 2>/dev/null || true
  semanage port -a -t http_port_t -p tcp 9001 2>/dev/null || semanage port -m -t http_port_t -p tcp 9001 2>/dev/null || true
  semanage fcontext -a -t var_lib_t "/data/minio(/.*)?" 2>/dev/null || semanage fcontext -m -t var_lib_t "/data/minio(/.*)?" 2>/dev/null || true
  restorecon -R /data/minio
fi
```

## 步骤 10：启动三节点服务

- [ ] 依次在 `137 → 138 → 139` 执行（分布式节点间会互相等待，建议三台都执行后再看日志）：

```bash
systemctl start minio.service
systemctl status minio.service --no-pager
journalctl -u minio.service -n 30 --no-pager
curl -s -o /dev/null -w 'live=%{http_code}\n' http://127.0.0.1:9000/minio/health/live
```

三节点全部启动后，日志末尾应出现 `Status: 3 Online, 0 Offline.` 摘要。

## 步骤 11：集群验收

- [ ] 在任意节点执行配置一致性与健康探测：

```bash
# 三节点 /etc/default/minio 的 SHA256 必须完全相同
for ip in 10.2.1.137 10.2.1.138 10.2.1.139; do
  echo -n "$ip: "; ssh $ip sha256sum /etc/default/minio
done

# live 与 cluster 均应为 200
for ip in 10.2.1.137 10.2.1.138 10.2.1.139; do
  printf "%s live=%s cluster=%s\n" "$ip" \
    "$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 http://$ip:9000/minio/health/live)" \
    "$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 http://$ip:9000/minio/health/cluster)"
done

ss -lntp | grep -E ':(9000|9001)\b'
```

- [ ] 浏览器登录 Console：`http://10.2.1.137:9001`（138/139 等价），账号为步骤 7 的 `MINIO_ROOT_USER` / `MINIO_ROOT_PASSWORD`。
  S3 Endpoint：`http://10.2.1.137:9000`。

## 步骤 12：安装社区版 mc 客户端并验证

- [ ] 在任意节点（或管理机）执行：

```bash
wget -O /usr/local/bin/mc https://dl.minio.org.cn/client/mc/release/linux-amd64/mc
chmod +x /usr/local/bin/mc
echo "ea4a453be116071ab1ccbd24eb8755bf0579649f41a7b94ab9e68571bb9f4a1e  /usr/local/bin/mc" | sha256sum -c -
mc --version
```

- [ ] 配置别名并查看集群信息：

```bash
mc alias set myminio http://10.2.1.137:9000 minioadmin Minio2026StrongKey
mc admin info myminio
```

正常输出应显示 `3 nodes, 3 drives, 1 pool`，每个节点 `Network: 3/3 OK`、`Drives: 1/1 OK`。可再做读写冒烟测试：

```bash
mc mb myminio/test-bucket
echo hello > /tmp/minio-test.txt
mc cp /tmp/minio-test.txt myminio/test-bucket/
mc cat myminio/test-bucket/minio-test.txt
mc rm myminio/test-bucket/minio-test.txt
mc rb myminio/test-bucket
```

（可选）停掉任意一台验证容错：停 1 台后读写仍正常，恢复后 `mc admin heal myminio --recursive` 自愈。

---

## 步骤 13：常见故障排查

**A. `ERROR: ACCESS DENIED` / `Permission denied`（启动或登录时）**

1. 目录属主与 SELinux：

   ```bash
   chown -R root:root /data/minio
   chmod -R u+rwx /data/minio
   restorecon -R /data/minio
   systemctl restart minio
   journalctl -u minio -n 50 --no-pager
   ```

   若日志有 `avc: denied`，为 SELinux 拦截：可先 `setenforce 0` 验证，确认后按步骤 9 补永久规则再 `setenforce 1`。

2. 三节点 `/etc/default/minio` SHA256 不一致 → 同步并全部重启。

3. 密码含 `!`、`$`、引号、空格导致解析异常 → 改为纯字母数字并三节点同步。

4. 后端曾用其他凭据初始化过（如默认 `minioadmin/minioadmin`）：root 凭据固化在磁盘，只能用原凭据登录；若确认盘内无数据，三节点清空后重新初始化：

   ```bash
   systemctl stop minio
   rm -rf /data/minio/*
   systemctl start minio
   ```

**B. 服务启动失败其他常见原因**

- 目录不在 XFS 上：`findmnt -n -o FSTYPE -T /data/minio`
- 目录非空或有残留非 MinIO 文件：`ls -la /data/minio`
- 节点间 9000 端口不通：`curl -v http://minio2:9000/minio/health/live`
- 时间偏差过大：`timedatectl`、`chronyc tracking`
- 端口被占用：`ss -lntp | grep -E ':(9000|9001)\b'`

---

## 附：同目录辅助脚本（可选）

不想手工逐条敲时，同目录的 `minio-deploy.sh` 已默认使用上述社区版 RPM、单目录 `/data/minio` 与 `EC:1` 配置：

```bash
export MINIO_ROOT_USER=minioadmin
export MINIO_ROOT_PASSWORD='Minio2026StrongKey'
bash minio-deploy.sh
```

另有 `check-cluster.sh`（巡检）、`prepare-disks.sh`（谨慎格式化单块盘挂载 `/data/minio`）、`deploy-all.sh`（免密 SSH 批量推送）。
