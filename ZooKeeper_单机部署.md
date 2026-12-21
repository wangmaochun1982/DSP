# Apache ZooKeeper 3.9.7 单机部署文档

## 1. 部署规划

### 1.1 服务器环境

| 项目 | 配置 |
|---|---|
| 主机名 | dw-etl01 |
| 操作系统 | Rocky Linux 9.9 |
| Java 版本 | OpenJDK 17 |
| ZooKeeper 版本 | 3.9.7 |
| 部署模式 | Standalone 单机模式 |
| 安装目录 | `/opt/zookeeper` |
| 数据目录 | `/data/zookeeper/data` |
| 事务日志目录 | `/data/zookeeper/txnlog` |
| 服务日志目录 | `/data/zookeeper/logs` |
| 客户端端口 | 2181 |
| 服务运行用户 | zookeeper |

### 1.2 部署架构

本次 ZooKeeper 与 DolphinScheduler 部署在同一台服务器：

```text
dw-etl01
│
├── PostgreSQL
│   └── 127.0.0.1:5432
│
├── ZooKeeper 3.9.7
│   ├── Client Port: 2181
│   ├── Install: /opt/zookeeper
│   ├── Data: /data/zookeeper/data
│   ├── TxnLog: /data/zookeeper/txnlog
│   └── Logs: /data/zookeeper/logs
│
└── DolphinScheduler
    ├── Master
    ├── Worker
    ├── API
    └── Alert
```

注意：当前为单节点 ZooKeeper，不具备节点级高可用能力。后续如果需要生产级高可用，应规划至少 3 个 ZooKeeper 节点组成集群。

---

## 2. 检查部署环境

### 2.1 检查操作系统

```bash
cat /etc/redhat-release
```

预期：

```text
Rocky Linux release 9.9 (Blue Onyx)
```

### 2.2 检查 Java

```bash
java -version

echo $JAVA_HOME

which java
```

确认 Java 17 已经安装。

预期 JAVA_HOME：

```text
/usr/lib/jvm/java-17-openjdk
```

### 2.3 检查端口

```bash
ss -lntp | grep ':2181'
```

如果没有输出，表示当前 2181 端口没有被占用。

---

## 3. 创建 ZooKeeper 运行账号

不建议直接使用 root 启动 ZooKeeper，创建独立服务账号。

```bash
id zookeeper >/dev/null 2>&1 || \
useradd --system \
  --home-dir /opt/zookeeper \
  --shell /sbin/nologin \
  zookeeper
```

检查：

```bash
id zookeeper
```

---

## 4. 创建目录

```bash
mkdir -p /opt/zookeeper
mkdir -p /data/zookeeper/data
mkdir -p /data/zookeeper/txnlog
mkdir -p /data/zookeeper/logs
```

设置目录权限：

```bash
chown -R zookeeper:zookeeper /opt/zookeeper
chown -R zookeeper:zookeeper /data/zookeeper

chmod 750 /data/zookeeper
chmod 750 /data/zookeeper/data
chmod 750 /data/zookeeper/txnlog
chmod 750 /data/zookeeper/logs
```

---

## 5. 下载 ZooKeeper

### 5.1 下载官方二进制包

版本：3.9.7

```bash
cd /opt

wget https://downloads.apache.org/zookeeper/stable/apache-zookeeper-3.9.7-bin.tar.gz

wget https://downloads.apache.org/zookeeper/stable/apache-zookeeper-3.9.7-bin.tar.gz.sha512
```

注意：必须下载 `-bin.tar.gz` 二进制发行包，不要下载源码包。

### 5.2 校验 SHA512

```bash
sha512sum -c apache-zookeeper-3.9.7-bin.tar.gz.sha512
```

预期：

```text
apache-zookeeper-3.9.7-bin.tar.gz: OK
```

如果校验失败，不要继续解压和安装，应重新下载并检查文件。

### 5.3 解压

```bash
tar -xzf apache-zookeeper-3.9.7-bin.tar.gz \
  -C /opt/zookeeper \
  --strip-components=1
```

检查目录：

```bash
ls -lah /opt/zookeeper
```

预期包含：

```text
bin
conf
docs
lib
```

### 5.4 设置权限

```bash
chown -R zookeeper:zookeeper /opt/zookeeper

chmod -R u+rwX,go-rwx /opt/zookeeper
```

---

## 6. 配置 ZooKeeper

### 6.1 备份默认配置

```bash
cd /opt/zookeeper/conf

cp zoo_sample.cfg zoo_sample.cfg.bak
```

### 6.2 创建正式配置文件

```bash
cat > /opt/zookeeper/conf/zoo.cfg <<'EOF'
# ==========================================
# Apache ZooKeeper 3.9.7
# Standalone Configuration
# ==========================================

# 基础时间单位，单位毫秒
tickTime=2000

# 初始化同步时间
initLimit=10

# 同步超时时间
syncLimit=5

# 数据快照目录
dataDir=/data/zookeeper/data

# 事务日志目录
dataLogDir=/data/zookeeper/txnlog

# 客户端连接端口
clientPort=2181

# 客户端连接数限制
maxClientCnxns=60

# 快照保留数量
autopurge.snapRetainCount=10

# 自动清理周期，单位小时
autopurge.purgeInterval=24

# 开放健康检查命令
4lw.commands.whitelist=ruok,srvr,mntr

EOF
```

### 6.3 配置参数说明

| 参数 | 说明 |
|---|---|
| tickTime | ZooKeeper 基础时间单位 |
| initLimit | 初始化同步超时倍数 |
| syncLimit | 集群同步超时倍数 |
| dataDir | 数据快照存储位置 |
| dataLogDir | 事务日志存储位置 |
| clientPort | 客户端连接端口 |
| maxClientCnxns | 单 IP 最大连接数 |
| autopurge.snapRetainCount | 保留快照数量 |
| autopurge.purgeInterval | 自动清理周期 |

### 6.4 检查配置文件

```bash
cat /opt/zookeeper/conf/zoo.cfg
```

确认目录均正确。

### 6.5 设置权限

```bash
chown zookeeper:zookeeper /opt/zookeeper/conf/zoo.cfg
```

---

## 7. 配置 systemd 服务

使用 systemd 管理 ZooKeeper，方便开机启动、停止、重启及查看日志。

### 7.1 创建服务文件

```bash
cat > /etc/systemd/system/zookeeper.service <<'EOF'
[Unit]
Description=Apache ZooKeeper Server
Documentation=https://zookeeper.apache.org/
After=network.target

[Service]
Type=simple

User=zookeeper
Group=zookeeper

Environment="JAVA_HOME=/usr/lib/jvm/java-17-openjdk"
Environment="ZOO_LOG_DIR=/data/zookeeper/logs"

WorkingDirectory=/opt/zookeeper

ExecStart=/opt/zookeeper/bin/zkServer.sh start-foreground

ExecStop=/bin/kill -s TERM $MAINPID

Restart=on-failure
RestartSec=10

LimitNOFILE=65536

[Install]
WantedBy=multi-user.target
EOF
```

### 7.2 重新加载 systemd

```bash
systemctl daemon-reload
```

检查服务文件：

```bash
systemctl cat zookeeper
```

---

## 8. 启动 ZooKeeper

### 8.1 启动服务

```bash
systemctl start zookeeper
```

### 8.2 设置开机启动

```bash
systemctl enable zookeeper
```

### 8.3 检查服务状态

```bash
systemctl status zookeeper --no-pager
```

预期：

```text
Active: active (running)
```

### 8.4 查看启动日志

```bash
journalctl -u zookeeper -n 100 --no-pager
```

实时查看：

```bash
journalctl -u zookeeper -f
```

---

## 9. 验证 ZooKeeper

### 9.1 检查监听端口

```bash
ss -lntp | grep ':2181'
```

预期：

```text
LISTEN ... *:2181 ...
```

### 9.2 检查 ZooKeeper 进程

```bash
ps -ef | grep -v grep | grep QuorumPeerMain
```

预期能够看到 ZooKeeper Java 进程。

### 9.3 健康检查

```bash
echo ruok | nc 127.0.0.1 2181
```

预期：

```text
imok
```

### 9.4 查看服务状态

```bash
/opt/zookeeper/bin/zkServer.sh status
```

单机模式下应显示：

```text
Mode: standalone
```

### 9.5 使用客户端连接

```bash
/opt/zookeeper/bin/zkCli.sh -server 127.0.0.1:2181
```

连接成功后执行：

```text
ls /
```

预期：

```text
[zookeeper]
```

创建测试节点：

```text
create /test "hello-zookeeper"
```

读取测试节点：

```text
get /test
```

预期：

```text
hello-zookeeper
```

删除测试节点：

```text
delete /test
```

退出：

```text
quit
```

---

## 10. 常用管理命令

### 启动

```bash
systemctl start zookeeper
```

### 停止

```bash
systemctl stop zookeeper
```

### 重启

```bash
systemctl restart zookeeper
```

### 查看状态

```bash
systemctl status zookeeper --no-pager
```

### 设置开机启动

```bash
systemctl enable zookeeper
```

### 取消开机启动

```bash
systemctl disable zookeeper
```

### 查看日志

```bash
journalctl -u zookeeper -n 100 --no-pager
```

### 实时日志

```bash
journalctl -u zookeeper -f
```

---

## 11. 防火墙配置

当前 ZooKeeper 与 DolphinScheduler 部署在同一台服务器，如果只供本机 DolphinScheduler 使用，不需要开放 2181 给外部网络。

如果后续其他服务器需要访问 ZooKeeper，应先明确访问来源，再配置防火墙白名单。

查看防火墙：

```bash
systemctl status firewalld --no-pager
```

查看当前规则：

```bash
firewall-cmd --list-all
```

不要直接对所有网络开放 2181 端口。

---

## 12. 最终部署检查

执行以下命令进行汇总检查：

```bash
echo "========== ZooKeeper Version =========="
/opt/zookeeper/bin/zkServer.sh version

echo "========== ZooKeeper Service =========="
systemctl status zookeeper --no-pager

echo "========== ZooKeeper Port =========="
ss -lntp | grep ':2181'

echo "========== ZooKeeper Health =========="
echo ruok | nc 127.0.0.1 2181

echo "========== ZooKeeper Mode =========="
/opt/zookeeper/bin/zkServer.sh status

echo "========== ZooKeeper Directories =========="
ls -ld /opt/zookeeper
ls -ld /data/zookeeper/data
ls -ld /data/zookeeper/txnlog
ls -ld /data/zookeeper/logs
```

### 验收标准

| 检查项目 | 验收要求 |
|---|---|
| ZooKeeper 版本 | 3.9.7 |
| Java 版本 | 17 |
| systemd 服务 | active (running) |
| 开机启动 | enabled |
| 监听端口 | 2181 |
| 健康检查 | 返回 imok |
| 服务模式 | standalone |
| 数据目录 | `/data/zookeeper/data` |
| 事务日志 | `/data/zookeeper/txnlog` |
| 服务用户 | zookeeper |

---

## 13. 下一阶段：DolphinScheduler 部署

ZooKeeper 安装完成后，下一阶段部署 Apache DolphinScheduler。

计划组件：

| 组件 | 部署位置 |
|---|---|
| PostgreSQL | dw-etl01 |
| ZooKeeper | dw-etl01 |
| DolphinScheduler Master | dw-etl01 |
| DolphinScheduler Worker | dw-etl01 |
| DolphinScheduler API | dw-etl01 |
| DolphinScheduler Alert | dw-etl01 |

DolphinScheduler 后续连接配置：

```properties
# ZooKeeper 地址
127.0.0.1:2181

# PostgreSQL 地址
127.0.0.1:5432

# PostgreSQL 数据库
dolphinscheduler

# PostgreSQL 用户
dolphinscheduler
```

以上是规划参数，最终以 DolphinScheduler 版本对应的配置文件为准。

**本阶段完成后，先不要安装或启动 DolphinScheduler，待 ZooKeeper 验收通过再进入下一阶段。**

---

## 14. 官方参考资料

- Apache ZooKeeper 官网：https://zookeeper.apache.org/
- Apache ZooKeeper 版本发布：https://zookeeper.apache.org/releases/
- Apache ZooKeeper 3.9.7 稳定版下载：https://downloads.apache.org/zookeeper/stable/
- Apache ZooKeeper 管理配置文档：https://zookeeper.apache.org/doc/r3.9.7/zookeeperAdmin.html
- Apache ZooKeeper 快速入门：https://zookeeper.apache.org/doc/r3.9.7/zookeeperStarted.html
