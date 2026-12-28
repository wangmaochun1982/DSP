# Apache ZooKeeper 三节点集群部署实施文档

## 1. 部署目标

在 Rocky Linux 9.x 环境部署 Apache ZooKeeper 三节点集群，实现分布式协调服务、高可用和节点故障自动切换。

### 1.1 软件环境

| 项目 | 规划 |
|---|---|
| 操作系统 | Rocky Linux 9.x |
| Java | OpenJDK 17 |
| ZooKeeper | Apache ZooKeeper（沿用现有版本） |
| 部署模式 | 3 节点集群 |
| 运行账户 | root |
| 服务管理 | systemd |
| 安装目录 | `/opt/zookeeper` |
| 数据目录 | `/data/zookeeper/data` |
| 日志目录 | `/data/zookeeper/logs` |
| 客户端端口 | 2181 |
| 集群同步端口 | 2888 |
| Leader 选举端口 | 3888 |

## 2. 集群服务器规划

以下 IP 作为部署示例，正式实施前确认实际服务器地址。

| 节点 | 主机名 | IP 地址 | myid |
|---|---|---|---|
| 节点1 | zk01 | 10.2.1.141 | 1 |
| 节点2 | zk02 | 10.2.1.142 | 2 |
| 节点3 | zk03 | 10.2.1.143 | 3 |

### 2.1 集群架构

- 3 个 ZooKeeper 节点组成一个集群。
- 集群通过选举产生 1 个 Leader。
- 其余 2 个节点作为 Follower。
- Leader 负责处理写请求，Follower 接收写请求并转发给 Leader。
- 任意一台节点故障，剩余两台仍可维持集群正常工作。

## 3. 部署前检查

以下操作在三台服务器分别执行。

### 3.1 检查操作系统

```bash
cat /etc/rocky-release
uname -r
hostnamectl
```

### 3.2 检查 Java

```bash
java -version

echo $JAVA_HOME

ls -ld /usr/lib/jvm/java-17-openjdk
```

确认 Java 17 已安装。

### 3.3 检查 ZooKeeper

```bash
ls -ld /opt/zookeeper

/opt/zookeeper/bin/zkServer.sh version
```

### 3.4 检查磁盘目录

```bash
df -h

ls -ld /opt/zookeeper
```

## 4. 创建数据及日志目录

三台服务器分别执行：

```bash
mkdir -p /data/zookeeper/data
mkdir -p /data/zookeeper/logs

chmod 755 /data/zookeeper
chmod 755 /data/zookeeper/data
chmod 755 /data/zookeeper/logs
```

本方案使用 root 运行，因此目录归属 root。

检查：

```bash
ls -ld /data/zookeeper
ls -ld /data/zookeeper/data
ls -ld /data/zookeeper/logs
```

## 5. 配置 ZooKeeper 集群

三台服务器统一修改：

```bash
vi /opt/zookeeper/conf/zoo.cfg
```

配置内容：

```properties
# ==============================
# ZooKeeper Cluster Configuration
# ==============================

# 基础参数
tickTime=2000

# 集群初始化超时时间
initLimit=10

# Leader 与 Follower 同步超时时间
syncLimit=5

# 数据目录
dataDir=/data/zookeeper/data

# 客户端连接端口
clientPort=2181

# 单个客户端最大连接数
maxClientCnxns=100

# 管理控制台
admin.enableServer=true

# ==============================
# Cluster Nodes
# ==============================

server.1=10.2.1.141:2888:3888
server.2=10.2.1.142:2888:3888
server.3=10.2.1.143:2888:3888
```

说明：

三台服务器的 `zoo.cfg` 保持一致。

其中：
- 2181：客户端连接端口。
- 2888：集群节点数据同步端口。
- 3888：集群 Leader 选举端口。

## 6. 配置 myid 节点编号

每台服务器必须配置独立的 myid。

### 6.1 节点1（10.2.1.141）

```bash
echo 1 > /data/zookeeper/data/myid
```

### 6.2 节点2（10.2.1.142）

```bash
echo 2 > /data/zookeeper/data/myid
```

### 6.3 节点3（10.2.1.143）

```bash
echo 3 > /data/zookeeper/data/myid
```

检查：

```bash
cat /data/zookeeper/data/myid
```

注意：myid 必须与 zoo.cfg 中 server.N 的编号对应。

## 7. 配置 systemd 服务

三台服务器统一配置。

创建服务文件：

```bash
vi /etc/systemd/system/zookeeper.service
```

配置内容：

```ini
[Unit]
Description=Apache ZooKeeper Server
Documentation=https://zookeeper.apache.org/
After=network.target

[Service]
Type=simple

User=root
Group=root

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
```

重新加载 systemd：

```bash
systemctl daemon-reload
```

设置开机启动：

```bash
systemctl enable zookeeper
```

## 8. 防火墙配置

三台服务器需要开放以下端口。

| 端口 | 协议 | 用途 |
|---|---|---|
| 2181 | TCP | 客户端访问 |
| 2888 | TCP | 集群数据同步 |
| 3888 | TCP | 集群选举 |

如果使用 firewalld，建议仅允许可信客户端网段访问 2181，并允许三台 ZooKeeper 节点之间互通 2888、3888。

示例：

```bash
firewall-cmd --permanent --add-port=2181/tcp
firewall-cmd --permanent --add-port=2888/tcp
firewall-cmd --permanent --add-port=3888/tcp

firewall-cmd --reload
```

生产环境建议进一步限制来源 IP，不要将集群通信端口暴露给整个业务网段。

## 9. 启动 ZooKeeper 集群

确认三台服务器的：
- zoo.cfg 配置一致。
- myid 配置正确。
- 数据和日志目录存在。
- 网络端口互通。

### 9.1 启动节点1

```bash
systemctl start zookeeper
```

### 9.2 启动节点2

```bash
systemctl start zookeeper
```

### 9.3 启动节点3

```bash
systemctl start zookeeper
```

### 9.4 设置开机自启动

```bash
systemctl enable zookeeper
```

## 10. 集群状态检查

三台服务器分别执行：

```bash
/opt/zookeeper/bin/zkServer.sh status
```

预期结果：

| 节点 | 预期角色 |
|---|---|
| zk01 | Leader 或 Follower |
| zk02 | Leader 或 Follower |
| zk03 | Leader 或 Follower |

三台服务器中：
- 1 台为 Leader。
- 2 台为 Follower。

Leader 角色不固定，重启或故障恢复后可能发生变化。

### 10.1 检查进程

```bash
ps -ef | grep QuorumPeerMain
```

### 10.2 检查监听端口

```bash
ss -lntp | grep -E '2181|2888|3888'
```

### 10.3 查看服务日志

```bash
journalctl -u zookeeper -f
```

## 11. 集群功能测试

### 11.1 测试客户端连接

在任意一台服务器执行：

```bash
/opt/zookeeper/bin/zkCli.sh -server 127.0.0.1:2181
```

进入客户端后执行：

```bash
ls /
```

### 11.2 创建测试节点

```bash
create /cluster_test "ZooKeeper Cluster Test"
```

### 11.3 查询测试节点

```bash
get /cluster_test
```

### 11.4 在其他节点查询

分别连接其他节点：

```bash
/opt/zookeeper/bin/zkCli.sh -server 10.2.1.142:2181
```

执行：

```bash
get /cluster_test
```

应能查询到相同的数据。

### 11.5 清理测试数据

```bash
delete /cluster_test
```

## 12. 高可用故障测试

### 12.1 测试单节点故障

例如停止 zk01：

```bash
systemctl stop zookeeper
```

检查 zk02 和 zk03：

```bash
/opt/zookeeper/bin/zkServer.sh status
```

预期：
- 剩余两台节点继续组成有效集群。
- 集群仍可正常读写。
- 不影响正常客户端连接其他存活节点。

### 12.2 恢复节点

在 zk01 执行：

```bash
systemctl start zookeeper
```

检查：

```bash
/opt/zookeeper/bin/zkServer.sh status
```

预期：
- zk01 自动加入集群。
- 数据完成同步。
- 恢复为 Leader 或 Follower。

## 13. 常用运维命令

| 操作 | 命令 |
|---|---|
| 启动 | `systemctl start zookeeper` |
| 停止 | `systemctl stop zookeeper` |
| 重启 | `systemctl restart zookeeper` |
| 状态 | `systemctl status zookeeper` |
| 开机启动 | `systemctl enable zookeeper` |
| 取消开机启动 | `systemctl disable zookeeper` |
| 查看日志 | `journalctl -u zookeeper -f` |
| 集群角色 | `/opt/zookeeper/bin/zkServer.sh status` |
| 查看端口 | `ss -lntp` |

## 14. 生产环境安全及维护建议

1. ZooKeeper 客户端端口 2181 不应直接暴露到非可信网络。
2. 2888、3888 仅允许集群节点之间通信。
3. 生产环境建议配置 ZooKeeper ACL，控制客户端对节点的读写权限。
4. 建议配置认证机制，必要时启用 TLS。
5. 定期备份 ZooKeeper 数据目录，备份前应考虑一致性和恢复方案。
6. 监控 Leader 状态、节点连接数、请求延迟、磁盘空间和 JVM 内存。
7. 避免同时停止两台节点，否则三节点集群将失去多数派，无法正常提供服务。
8. 不要直接删除生产环境中的 `version-2` 数据目录或事务日志。

## 15. 部署验收标准

| 验收项目 | 验收标准 |
|---|---|
| 节点部署 | 3 台服务器均正常运行 |
| 集群配置 | 三台 zoo.cfg 一致 |
| 节点编号 | myid 各不相同且正确 |
| Leader 选举 | 1 Leader + 2 Follower |
| 客户端连接 | 三个节点均可连接 |
| 数据同步 | 创建节点后其他节点可查询 |
| 故障测试 | 停止任意一个节点，剩余节点正常工作 |
| 故障恢复 | 恢复节点自动重新加入集群 |
| 服务管理 | 支持 systemd 启停 |
| 开机启动 | 三台服务器均配置开机启动 |

---

**文档状态：待确认**

**部署架构：** Rocky Linux 9.x + Java 17 + Apache ZooKeeper 三节点集群。

**运行方式：** systemd + root。

**部署路径：** `/opt/zookeeper`。

**数据路径：** `/data/zookeeper`。
