# MinIO 三节点测试环境安装手册

## 01. 部署规划

### 1.1 服务器规划

| 主机 IP | 角色 | 数据目录 |
|---|---|---|
| 10.2.1.137 | MinIO 节点 1 | /data/minio |
| 10.2.1.138 | MinIO 节点 2 | /data/minio |
| 10.2.1.139 | MinIO 节点 3 | /data/minio |

### 1.2 软件规划

| 项目 | 配置 |
|---|---|
| 操作系统 | Rocky Linux 9.9 |
| CPU 架构 | x86_64 |
| 安装方式 | RPM |
| MinIO 版本 | 20240113075303.0.0 |
| API 端口 | 9000 |
| Console 端口 | 9001 |
| 安装方式 | systemd |
| 数据目录 | /data/minio |

### 1.3 目录规划

```text
/data/
└── minio/
    └── MinIO 对象数据
```

注意：

- 每台服务器只使用一块独立数据盘。
- 不创建 disk1、disk2 等虚拟磁盘目录。
- `/data` 必须已经挂载到实际数据盘。
- 不允许 MinIO 数据写入系统盘。

---

## 02. 安装前检查

以下操作在三台服务器分别执行。

### 2.1 检查操作系统

```bash
cat /etc/rocky-release
uname -m
```

预期：

```text
Rocky Linux 9.9
x86_64
```

### 2.2 检查数据盘

```bash
lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS
df -hT
```

确认：

- `/data` 已挂载。
- `/data` 对应独立数据盘。
- 三台服务器均有足够空间。

### 2.3 检查端口

```bash
ss -lntp | grep -E ':9000|:9001'
```

如果没有输出，说明当前没有进程占用这两个端口。

---

## 03. 创建 MinIO 数据目录

三台服务器分别执行：

```bash
mkdir -p /data/minio
```

检查：

```bash
ls -ld /data/minio
df -hT /data
```

---

## 04. 安装 MinIO RPM

### 4.1 固定版本安装

三台服务器分别执行：

```bash
dnf install -y https://dl.minio.org.cn/server/minio/release/linux-amd64/archive/minio-20250422221226.0.0-1.x86_64.rpm

wget -O minio.rpm \
  https://dl.minio.org.cn/server/minio/release/linux-amd64/archive/minio-20250422221226.0.0-1.x86_64.rpm
```

### 4.2 检查安装版本

```bash
minio --version
```

检查 RPM：

```bash
rpm -qa | grep '^minio'
```

### 4.3 检查安装文件

```bash
which minio
```

检查 systemd 服务：

```bash
systemctl cat minio
```

检查服务文件：

```bash
ls -l /usr/lib/systemd/system/minio.service
```

RPM 包通常会安装 MinIO systemd 服务，并使用 `/etc/default/minio` 读取启动环境变量。

---

## 05. 创建 MinIO 运行用户

先检查 RPM 是否已经创建用户：

```bash
id minio-user
```

如果提示用户不存在，再执行：

```bash
groupadd -r minio-user
useradd -M -r -g minio-user minio-user
```

设置数据目录权限：

```bash
chown -R minio-user:minio-user /data/minio
chmod 750 /data/minio
```

检查：

```bash
ls -ld /data/minio
```

预期所有者：

```text
minio-user minio-user
```

---

## 06. 检查 MinIO 服务配置

检查 RPM 安装的服务定义：

```bash
systemctl cat minio
```

重点确认：

```ini
EnvironmentFile=-/etc/default/minio
ExecStart=/usr/local/bin/minio server $MINIO_OPTS $MINIO_VOLUMES
```

注意：以实际安装的 RPM 服务文件为准。如果 `ExecStart` 中的程序路径与上述不同，不要自行覆盖服务文件。

创建配置文件：

```bash
vi /etc/default/minio
```

当前阶段先保留配置文件，不填写未经验证的三节点启动参数。

最终三台都需要统一配置：

- MINIO_ROOT_USER
- MINIO_ROOT_PASSWORD
- MINIO_VOLUMES
- MINIO_OPTS

这些参数将在确认有效的存储拓扑后统一填写。

---

## 07. 防火墙端口规划

MinIO 需要以下端口：

| 端口 | 用途 |
|---|---|
| TCP 9000 | S3 API |
| TCP 9001 | Web Console |

三台服务器分别执行：

```bash
firewall-cmd --permanent --add-port=9000/tcp
firewall-cmd --permanent --add-port=9001/tcp
firewall-cmd --reload
```

检查：

```bash
firewall-cmd --list-ports
```

如果节点间还需要额外通信端口，应根据最终 MinIO 版本及配置补充防火墙规则。

---

## 08. 检查服务状态

当前阶段不要启动 MinIO。

检查安装情况：

```bash
minio --version
```

检查服务：

```bash
systemctl status minio
```

如果显示 `inactive (dead)`，当前属于正常情况，因为尚未配置最终启动参数。

检查日志：

```bash
journalctl -u minio -n 50 --no-pager
```

---

## 09. 三台安装验收

三台服务器分别执行：

```bash
echo "===== MINIO VERSION ====="
minio --version

echo "===== RPM ====="
rpm -qa | grep '^minio'

echo "===== USER ====="
id minio-user

echo "===== DATA DIRECTORY ====="
ls -ld /data/minio

echo "===== DATA MOUNT ====="
df -hT /data

echo "===== SERVICE ====="
systemctl cat minio

echo "===== PORT ====="
ss -lntp | grep -E ':9000|:9001' || true
```

### 验收标准

- [ ] 三台 MinIO 版本一致。
- [ ] 三台均安装成功。
- [ ] 三台均存在 minio-user 用户。
- [ ] 三台均已创建 `/data/minio`。
- [ ] `/data` 均挂载在独立数据盘。
- [ ] 三台均安装 systemd 服务。
- [ ] 9000、9001 端口没有冲突。

---

## 10. 下一阶段：集群配置与故障测试

三台安装完成后，再进行以下工作：

1. 确认该固定版本的三驱动器拓扑是否能组成有效纠删码集合。
2. 确认实际读写仲裁要求。
3. 确定三台统一的 MINIO_VOLUMES。
4. 配置 `/etc/default/minio`。
5. 启动 MinIO 服务。
6. 创建测试 Bucket。
7. 测试对象上传、下载和删除。
8. 分别停止一台节点，测试读写能力。
9. 恢复节点，检查数据及集群状态。

**重要：在完成第 1、2 项之前，不要启动所谓三节点 HA 集群，也不要将 SeaTunnel Checkpoint 接入该存储。**

