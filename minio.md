# MinIO 三节点分布式对象存储部署手册

## 1. 部署目标

在现有 Rocky Linux 9.9 三台服务器上部署 MinIO 分布式对象存储集群，供 SeaTunnel Checkpoint 及后续数据平台使用。

本次定位为测试环境，后续可根据使用情况扩展为正式对象存储集群。

### 1.1 服务器规划

| IP 地址 | 主机名 | 现有服务 | MinIO 角色 |
|---|---|---|---|
| 10.2.1.137 | dw-doris01 | Doris、SeaTunnel Master01 | MinIO Node01 |
| 10.2.1.138 | dw-etl01 | SeaTunnel Master02、Worker01、DolphinScheduler | MinIO Node02 |
| 10.2.1.139 | dw-etl02 | SeaTunnel Worker02 | MinIO Node03 |

三台服务器均部署 MinIO Server，组成一个分布式对象存储集群。

### 1.2 部署架构

```text
                    MinIO Client
                         |
                    S3 API :9000
                         |
             MinIO Distributed Cluster
                         |
          +--------------+--------------+
          |              |              |
       Node01          Node02          Node03
     10.2.1.137      10.2.1.138      10.2.1.139
          |              |              |
       disk1           disk1           disk1
       disk2           disk2           disk2
          |              |              |
          +--------------+--------------+
                 Erasure Coding
```

### 1.3 磁盘规划

本手册采用每台服务器两个数据目录，共六个数据目录。

| 节点 | 数据目录1 | 数据目录2 |
|---|---|---|
| 137 | /data/minio/disk1 | /data/minio/disk2 |
| 138 | /data/minio/disk1 | /data/minio/disk2 |
| 139 | /data/minio/disk1 | /data/minio/disk2 |

重要说明：

1. 两个数据目录优先分别使用两块独立物理数据盘。
2. 如果只有一块数据盘，可以在测试环境中创建两个目录，但不具备独立磁盘故障冗余能力。
3. 不要使用 NFS 作为 MinIO 后端数据盘。
4. 数据目录必须是 MinIO 专用目录，首次启动时应为空。
5. 不要将 MinIO 数据放在 SeaTunnel 安装目录或系统根目录中。

**生产架构提醒：** MinIO 当前生产部署架构建议至少 4 台主机，并要求节点资源和磁盘布局具有一致性。本次三节点方案仅用于测试验证，不作为生产高可用架构验收依据。

---

## 2. 部署前参数清单

正式安装前填写：

| 参数 | 规划值 |
|---|---|
| MinIO 安装目录 | /opt/minio |
| MinIO 数据目录 | /data/minio |
| MinIO 服务端口 | 9000 |
| MinIO Console 端口 | 9001 |
| MinIO 用户 | minioadmin（部署专用账号建议另建） |
| MinIO Root User | minioadmin |
| MinIO Root Password | 自行设置强密码 |
| Bucket | seatunnel-checkpoint |
| 时区 | Asia/Shanghai |
| 系统 | Rocky Linux 9.9 |
| JDK | 不依赖 JDK |

MinIO Root 密码请自行生成强随机密码，三个节点必须完全一致。不要使用示例密码作为生产密码。

---

## 3. 系统基础准备

以下操作三台服务器都执行。

### 3.1 检查操作系统

```bash
cat /etc/os-release
uname -r
hostname
```

### 3.2 检查时间同步

```bash
timedatectl
```

确认三台服务器时区一致：

```bash
timedatectl set-timezone Asia/Shanghai
```

确认 NTP 正常：

```bash
chronyc tracking
chronyc sources -v
```

三台服务器必须保持时间同步。

### 3.3 检查网络

```bash
ping -c 4 10.2.1.137
ping -c 4 10.2.1.138
ping -c 4 10.2.1.139
```

确认主机之间可以互相通信。

### 3.4 检查磁盘

```bash
lsblk -f
df -hT
```

确认用于 MinIO 的磁盘已经挂载。

推荐使用 XFS 文件系统，并优先使用本地直连磁盘。

---

## 4. 创建 MinIO 用户及目录

三台服务器分别执行。

### 4.1 创建 MinIO 系统用户

```bash
groupadd -r minio 2>/dev/null || true

useradd -M -r -g minio \
-s /sbin/nologin minio 2>/dev/null || true
```

### 4.2 创建安装目录

```bash
mkdir -p /opt/minio
mkdir -p /etc/minio
```

### 4.3 创建数据目录

```bash
mkdir -p /data/minio/disk1
mkdir -p /data/minio/disk2
```

如果 disk1、disk2 分别对应独立磁盘，应先完成磁盘格式化及挂载，再创建目录。

### 4.4 设置权限

```bash
chown -R minio:minio /data/minio
chmod -R 750 /data/minio

chown -R minio:minio /opt/minio
```

确认：

```bash
ls -ld /data/minio
ls -ld /data/minio/disk1
ls -ld /data/minio/disk2
```

---

## 5. 安装 MinIO Server

三台服务器执行相同操作。

### 5.1 获取 MinIO Server

从官方发布渠道下载与测试环境匹配的 MinIO Server 二进制文件。

官方项目：

https://github.com/minio/minio

下载后，将文件放入：

```text
/opt/minio/minio
```

安装：

```bash
chmod +x /opt/minio/minio

ln -sf /opt/minio/minio /usr/local/bin/minio
```

检查版本：

```bash
minio --version
```

三台服务器必须使用相同版本的 MinIO Server。

注意：正式部署时应固定经过验证的版本，不要让三台服务器下载不同版本。

---

## 6. 配置 MinIO 环境变量

三台服务器都配置相同的 Root 用户和密码。

编辑：

```bash
vi /etc/minio/minio.conf
```

配置：

```bash
MINIO_ROOT_USER=minioadmin
MINIO_ROOT_PASSWORD=请替换为你自己的强随机密码

MINIO_OPTS="--address :9000 --console-address :9001"
```

设置权限：

```bash
chown minio:minio /etc/minio/minio.conf
chmod 600 /etc/minio/minio.conf
```

注意：

1. 三台服务器的 Root 用户必须相同。
2. 三台服务器的 Root 密码必须相同。
3. 不要将密码提交到 Git。
4. 不要将密码写入普通运维文档或对外共享。

---

## 7. 配置 MinIO 分布式集群

### 7.1 集群数据节点

本次使用六个数据目录：

```text
10.2.1.137:/data/minio/disk1
10.2.1.137:/data/minio/disk2

10.2.1.138:/data/minio/disk1
10.2.1.138:/data/minio/disk2

10.2.1.139:/data/minio/disk1
10.2.1.139:/data/minio/disk2
```

### 7.2 MinIO 启动参数

三台服务器使用完全相同的 MinIO 启动参数：

```bash
minio server \
  http://10.2.1.137/data/minio/disk1 \
  http://10.2.1.137/data/minio/disk2 \
  http://10.2.1.138/data/minio/disk1 \
  http://10.2.1.138/data/minio/disk2 \
  http://10.2.1.139/data/minio/disk1 \
  http://10.2.1.139/data/minio/disk2 \
  --address ":9000" \
  --console-address ":9001"
```

注意：

- 这是一套完整的分布式启动参数。
- 三台机器都必须使用相同的参数。
- 不能只写本机两个数据目录。
- 三台机器必须使用相同的 Root 凭证。
- 所有目录必须提前创建并具有正确权限。
- 首次初始化后，不要随意修改数据目录数量、路径或集群拓扑。

---

## 8. 配置 systemd 服务

三台服务器分别执行。

### 8.1 创建服务文件

```bash
vi /etc/systemd/system/minio.service
```

内容：

```ini
[Unit]
Description=MinIO Distributed Object Storage
Documentation=https://min.io/docs/
Wants=network-online.target
After=network-online.target

[Service]
Type=notify
User=minio
Group=minio

EnvironmentFile=/etc/minio/minio.conf

ExecStart=/usr/local/bin/minio server \
  http://10.2.1.137/data/minio/disk1 \
  http://10.2.1.137/data/minio/disk2 \
  http://10.2.1.138/data/minio/disk1 \
  http://10.2.1.138/data/minio/disk2 \
  http://10.2.1.139/data/minio/disk1 \
  http://10.2.1.139/data/minio/disk2 \
  --address ":9000" \
  --console-address ":9001"

Restart=always
RestartSec=10

LimitNOFILE=1048576
TasksMax=infinity

TimeoutStartSec=0
KillSignal=SIGTERM

[Install]
WantedBy=multi-user.target
```

### 8.2 检查服务配置

```bash
systemd-analyze verify /etc/systemd/system/minio.service
```

### 8.3 加载服务

```bash
systemctl daemon-reload
```

### 8.4 设置开机启动

```bash
systemctl enable minio
```

注意：此时先不要同时启动三台，按照后面的启动顺序操作。

---

## 9. 配置防火墙

三台服务器执行。

### 9.1 开放 MinIO API 端口

```bash
firewall-cmd --permanent --add-port=9000/tcp
```

### 9.2 开放 MinIO Console 端口

```bash
firewall-cmd --permanent --add-port=9001/tcp
```

### 9.3 重新加载

```bash
firewall-cmd --reload
```

### 9.4 查看端口

```bash
firewall-cmd --list-ports
```

端口用途：

| 端口 | 用途 |
|---|---|
| 9000 | S3 API、节点间集群通信 |
| 9001 | MinIO Web Console |

建议通过防火墙策略限制 9000、9001 的访问来源，不要向不需要的网络开放。

---

## 10. 启动 MinIO 集群

### 10.1 启动顺序

先启动 137：

```bash
systemctl start minio
```

检查：

```bash
systemctl status minio
```

再启动 138：

```bash
systemctl start minio
```

再启动 139：

```bash
systemctl start minio
```

注意：三台节点需要共同组成集群。第一台启动后，可能暂时等待其他节点加入，这是正常的初始化过程。不要因为单台暂时未就绪而反复初始化或清理数据目录。

### 10.2 查看服务状态

三台分别执行：

```bash
systemctl status minio
```

查看日志：

```bash
journalctl -u minio -f
```

### 10.3 检查监听端口

```bash
ss -lntp | grep -E '9000|9001'
```

预期：

```text
:9000
:9001
```

---

## 11. 检查 MinIO 集群

### 11.1 健康检查

从任意一台服务器执行：

```bash
curl -I http://10.2.1.137:9000/minio/health/live
curl -I http://10.2.1.138:9000/minio/health/live
curl -I http://10.2.1.139:9000/minio/health/live
```

检查集群读写健康：

```bash
curl -I http://10.2.1.137:9000/minio/health/cluster
curl -I http://10.2.1.137:9000/minio/health/cluster/read
curl -I http://10.2.1.137:9000/minio/health/cluster/write
```

健康检查接口返回 HTTP 状态码应符合官方健康检查说明。

### 11.2 Web Console

浏览器访问：

```text
http://10.2.1.137:9001
```

也可以访问：

```text
http://10.2.1.138:9001
http://10.2.1.139:9001
```

使用配置的 Root 用户和密码登录。

注意：生产环境应配置 HTTPS，不建议长期使用 HTTP 明文传输凭证。

---

## 12. 安装 MinIO Client（mc）

MinIO Client 用于创建 Bucket、管理对象和检查集群。

在管理服务器上安装官方 mc 客户端。

官方项目：

https://github.com/minio/mc

安装后：

```bash
mc --version
```

### 12.1 配置 MinIO 连接

```bash
mc alias set minio \
http://10.2.1.137:9000 \
minioadmin \
'替换为你的Root密码'
```

这里的 `minio` 是客户端连接别名，不是服务器名称。

### 12.2 检查连接

```bash
mc admin info minio
```

查看节点及磁盘信息：

```bash
mc admin info minio
```

检查集群状态和磁盘健康情况。

---

## 13. 创建 SeaTunnel Checkpoint Bucket

### 13.1 创建 Bucket

```bash
mc mb minio/seatunnel-checkpoint
```

### 13.2 查看 Bucket

```bash
mc ls minio
```

预期看到：

```text
seatunnel-checkpoint/
```

### 13.3 测试文件上传

创建测试文件：

```bash
echo "MinIO Test" > /tmp/minio-test.txt
```

上传：

```bash
mc cp /tmp/minio-test.txt \
minio/seatunnel-checkpoint/minio-test.txt
```

查看：

```bash
mc ls minio/seatunnel-checkpoint
```

下载测试：

```bash
mc cp \
minio/seatunnel-checkpoint/minio-test.txt \
/tmp/minio-test-download.txt
```

验证：

```bash
cat /tmp/minio-test-download.txt
```

### 13.4 创建专用访问账号

不要长期让 SeaTunnel 使用 MinIO Root 账号。

建议创建独立的服务账号：

```text
seatunnel-checkpoint
```

为其配置只允许访问 `seatunnel-checkpoint` Bucket 的权限。

建议使用独立 Policy，至少包含该 Bucket 所需的对象读取、写入、列举及 multipart 操作权限。具体权限根据 SeaTunnel S3 插件的实际操作确定。

账号创建和授权可以通过 MinIO Console 或 mc 管理命令完成。

---

## 14. SeaTunnel 对接准备

MinIO 部署完成，并不意味着 SeaTunnel 可以直接使用该 Bucket。

还需要确认：

1. 当前 SeaTunnel 版本的 Checkpoint Storage 是否支持 S3 兼容存储。
2. 对应插件是否已经安装。
3. S3 Endpoint、Bucket、Access Key、Secret Key 的配置格式。
4. Checkpoint 保存和恢复是否支持跨 Worker。
5. Connector 的 Source、Sink 是否支持相应的恢复语义。

MinIO API Endpoint：

```text
http://10.2.1.137:9000
```

Bucket：

```text
seatunnel-checkpoint
```

MinIO 内部访问建议先使用节点 IP 测试，正式使用再规划统一域名和 HTTPS。

**不要在未确认 SeaTunnel Checkpoint 插件及配置格式之前，直接把普通 S3 Sink 配置当作 Checkpoint 配置。**

---

## 15. 故障测试

测试环境需要验证节点、磁盘和服务故障时的实际表现。

### 15.1 测试单节点停止

先确认集群健康。

在 139 执行：

```bash
systemctl stop minio
```

然后从 137 检查：

```bash
mc admin info minio
```

检查集群健康：

```bash
curl -I http://10.2.1.137:9000/minio/health/cluster
```

记录：

- 是否能够读取已有对象。
- 是否能够上传新对象。
- 是否出现降级状态。
- 是否出现写入 Quorum 不足。

测试完成后，在 139 恢复：

```bash
systemctl start minio
```

再次检查：

```bash
mc admin info minio
```

### 15.2 测试文件上传下载

```bash
echo "MinIO Recovery Test" > /tmp/recovery.txt

mc cp /tmp/recovery.txt \
minio/seatunnel-checkpoint/recovery.txt

mc cp \
minio/seatunnel-checkpoint/recovery.txt \
/tmp/recovery-download.txt

cat /tmp/recovery-download.txt
```

### 15.3 测试注意事项

- 不要在首次部署时同时停止多台服务器。
- 不要在故障测试时删除数据目录。
- 不要手动清理 MinIO 内部元数据。
- 不要随意更改纠删码拓扑。
- 测试前应确认对象有可用备份。

---

## 16. 日常运维命令

查看服务：

```bash
systemctl status minio
```

启动：

```bash
systemctl start minio
```

停止：

```bash
systemctl stop minio
```

重启：

```bash
systemctl restart minio
```

查看日志：

```bash
journalctl -u minio -f
```

查看最近日志：

```bash
journalctl -u minio -n 200
```

查看端口：

```bash
ss -lntp | grep -E '9000|9001'
```

查看集群：

```bash
mc admin info minio
```

查看 Bucket：

```bash
mc ls minio
```

---

## 17. 最终验收清单

### 系统准备

- [ ] 三台服务器时间同步正常
- [ ] 三台服务器网络互通
- [ ] MinIO 版本一致
- [ ] 数据盘挂载正常
- [ ] 数据目录权限正常

### MinIO 部署

- [ ] 三台 MinIO Server 均已启动
- [ ] 三台 9000 端口正常
- [ ] 三台 9001 端口正常
- [ ] 集群成员状态正常
- [ ] 磁盘健康状态正常
- [ ] Web Console 可以登录

### Bucket 验证

- [ ] seatunnel-checkpoint Bucket 已创建
- [ ] 测试文件上传成功
- [ ] 测试文件下载成功
- [ ] 专用账号已创建
- [ ] 专用账号权限已验证

### 故障验证

- [ ] 单节点停止测试
- [ ] 节点恢复测试
- [ ] 对象读取测试
- [ ] 对象写入测试
- [ ] 集群恢复状态正常

### SeaTunnel 对接

- [ ] 已确认 Checkpoint Storage 插件
- [ ] 已确认 S3 配置格式
- [ ] 已配置专用账号
- [ ] 已完成任务 Checkpoint 测试
- [ ] 已完成任务故障恢复测试

---

## 18. 官方参考资料

1. MinIO Distributed Quickstart  
   https://github.com/minio/minio/blob/master/docs/distributed/README.md

2. MinIO Erasure Code Sizing  
   https://github.com/minio/minio/blob/master/docs/distributed/SIZING.md

3. MinIO Erasure Coding  
   https://github.com/minio/minio/blob/master/docs/erasure/README.md

4. MinIO 官方项目  
   https://github.com/minio/minio

5. MinIO Client 官方项目  
   https://github.com/minio/mc

**部署原则：先完成三节点 MinIO 测试集群，再对接 SeaTunnel Checkpoint。测试通过后，再评估是否扩展为至少四节点的生产架构。**
