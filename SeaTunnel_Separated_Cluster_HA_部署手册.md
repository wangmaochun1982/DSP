
# SeaTunnel Separated Cluster 双 Master HA 部署手册

这里要先明确：SeaTunnel Cluster 和 DolphinScheduler 是两个不同层面的东西。
- DolphinScheduler：负责任务编排、定时调度、依赖关系。
- SeaTunnel：负责数据采集、转换和数据写入。
- SeaTunnel Cluster：负责 SeaTunnel 执行节点的集群管理与任务运行。
它们之间可以协同，但不是同一个集群。
一、SeaTunnel Cluster 的整体架构
SeaTunnel 主要有三种执行模式：
模式	说明	适用场景
Local Mode	每次任务独立启动执行进程	开发、测试
Hybrid Cluster	Master 和 Worker 混合部署在同一进程	小规模集群
Separated Cluster	Master 和 Worker 分离部署	企业生产环境


# SeaTunnel Separated Cluster 双 Master HA 部署手册

## 1. 项目部署目标

在 Rocky Linux 9.9 环境中部署 Apache SeaTunnel Separated Cluster，实现双 Master 高可用和双 Worker 数据处理能力。

本次采用以下架构：

- 10.2.1.137：主 Master（初始优先节点）
- 10.2.1.138：备用 Master + Worker01
- 10.2.1.139：Worker02

Doris 部署在 10.2.1.137，因此该节点同时运行 Doris 和 SeaTunnel Master，需要做好资源隔离和性能监控。

本方案目标：

1. 两个 Master 组成高可用集群。
2. 主 Master 故障后，备用 Master 接管集群控制。
3. 两个 Worker 同时承担 ETL 数据处理任务。
4. Worker 故障后，剩余 Worker 可以继续工作。
5. 使用共享持久化存储保存 Checkpoint。
6. DolphinScheduler 负责任务调度，SeaTunnel 负责数据同步执行。

注意：Master 故障切换与 Worker 任务恢复是两个不同机制。不能仅凭两个 Master 正常运行，就认为正在执行的任务一定可以无损切换。

---

# 2. 服务器规划

## 2.1 服务器角色

| IP 地址 | 主机名 | SeaTunnel 角色 | 其他服务 |
|---|---|---|---|
| 10.2.1.137 | dw-doris01 | Master01（初始优先） | Doris FE / BE |
| 10.2.1.138 | dw-etl01 | Master02（备用）+ Worker01 | DolphinScheduler（按现有规划） |
| 10.2.1.139 | dw-etl02 | Worker02 | 无 |

服务器基础配置：

| 项目 | 配置 |
|---|---|
| 操作系统 | Rocky Linux 9.9 |
| 内存 | 每台 32GB |
| Java | JDK 17 |
| 时区 | Asia/Shanghai |
| 安装目录 | /opt/seatunnel |

## 2.2 集群角色分布

| 节点 | Master | Worker | 角色说明 |
|---|---|---|---|
| 137 | Master01 | 不部署 | 主 Master，兼任 Doris 节点 |
| 138 | Master02 | Worker01 | 备用 Master，同时执行 ETL |
| 139 | 不部署 | Worker02 | ETL 执行节点 |

## 2.3 架构图

```text
                   DolphinScheduler
                       任务调度
                           |
                           v
                    SeaTunnel Client
                           |
                    Master 集群入口
                           |
              +------------+------------+
              |                         |
              v                         v
       10.2.1.137                10.2.1.138
       dw-doris01                dw-etl01
       Rocky Linux 9.9           Rocky Linux 9.9
       32GB                      32GB
       +----------------+        +----------------+
       | Master01       |        | Master02       |
       | 初始优先节点   |        | 备用 Master    |
       |                |        |                |
       | Doris FE/BE    |        | Worker01       |
       +----------------+        +----------------+
                                          |
                                          |
                                  10.2.1.139
                                  dw-etl02
                                  Rocky Linux 9.9
                                  32GB
                                  +----------------+
                                  | Worker02       |
                                  +----------------+

                           |
                           v
                     Checkpoint
                      共享存储
```

说明：

- 137 和 138 共同组成 Master 集群。
- 138 和 139 共同组成 Worker 集群。
- 138 同时运行 Master 和 Worker，但两个角色是独立进程。
- 137 不运行 Worker，避免 Doris 与 ETL Worker 争用资源。
- Master 的 Active/Standby 状态由集群选举机制决定。

---

# 3. 部署前置参数

部署前先填写以下参数，确认后再开始安装。

## 3.1 服务器参数

| 参数 | 137 | 138 | 139 |
|---|---|---|---|
| IP | 10.2.1.137 | 10.2.1.138 | 10.2.1.139 |
| 主机名 | dw-doris01 | dw-etl01 | dw-etl02 |
| 操作系统 | Rocky 9.9 | Rocky 9.9 | Rocky 9.9 |
| 内存 | 32GB | 32GB | 32GB |
| CPU 核数 | 待填写 | 待填写 | 待填写 |
| 数据盘 | 待填写 | 待填写 | 待填写 |
| 时区 | Asia/Shanghai | Asia/Shanghai | Asia/Shanghai |
| NTP | 企业 NTP | 企业 NTP | 企业 NTP |

## 3.2 SeaTunnel 软件参数

| 参数 | 规划 |
|---|---|
| SeaTunnel 版本 | 自行确认 |
| 部署模式 | Separated Cluster |
| Master 数量 | 2 |
| Worker 数量 | 2 |
| Java | JDK 17 |
| 安装目录 | /opt/seatunnel |
| Master 配置 | hazelcast-master.yaml |
| Worker 配置 | hazelcast-worker.yaml |
| 公共配置 | seatunnel.yaml |
| 客户端配置 | hazelcast-client.yaml |
| Master JVM 配置 | jvm_master_options |
| Worker JVM 配置 | jvm_worker_options |

注意：不同 SeaTunnel 版本的配置文件字段、启动参数、Hazelcast 配置结构可能存在差异。配置应以所选版本自带模板为准。

## 3.3 集群参数

| 参数 | 填写值 |
|---|---|
| Cluster Name | seatunnel |
| Master01 | 10.2.1.137 |
| Master02 | 10.2.1.138 |
| Worker01 | 10.2.1.138 |
| Worker02 | 10.2.1.139 |
| Master 发现方式 | 按版本确认 |
| Worker 发现方式 | 按版本确认 |
| 集群绑定网卡 | 业务网卡 |
| 是否使用固定 IP | 是 |
| Checkpoint 存储 | 共享持久化存储 |

## 3.4 端口参数

以下为规划项，实际端口以当前版本配置为准。

| 组件 | 端口参考 | 用途 |
|---|---:|---|
| Master 集群通信 | 5801 | Master 通信 |
| Worker 集群通信 | 5802 | Worker 通信 |
| REST API | 按版本确认 | 集群管理 |
| Client 提交入口 | 按版本确认 | 任务提交 |
| Doris FE HTTP | 8030 | Doris API |
| Doris FE Query | 9030 | MySQL 协议 |
| Doris BE HTTP | 8040 | BE HTTP |
| Doris BE Stream Load | 9060 | 数据写入 |

---

# 4. SeaTunnel 安装

## 4.1 安装节点

三台服务器的 SeaTunnel 安装情况：

| 节点 | 是否安装 SeaTunnel | 安装角色 |
|---|---|---|
| 137 | 是 | Master |
| 138 | 是 | Master + Worker |
| 139 | 是 | Worker |

三台服务器使用相同版本、相同安装包。

Master 和 Worker 不需要分别安装两套软件包，而是通过不同的配置文件和启动角色运行。

## 4.2 检查 Java

三台服务器分别执行：

```bash
java -version
echo $JAVA_HOME
```

确认 JDK 17。

检查 Java 安装路径：

```bash
readlink -f $(which java)
```

根据实际安装目录设置 JAVA_HOME。

## 4.3 创建安装目录

三台服务器分别执行：

```bash
mkdir -p /opt/seatunnel
mkdir -p /opt/seatunnel/logs
```

将 SeaTunnel 安装包上传至服务器。

建议临时存放目录：

```text
/opt/packages/
```

解压到：

```text
/opt/seatunnel/
```

检查：

```bash
ls -lah /opt/seatunnel
ls -lah /opt/seatunnel/bin
ls -lah /opt/seatunnel/config
```

## 4.4 检查安装脚本

```bash
find /opt/seatunnel/bin -maxdepth 1 -type f
```

确认当前版本是否提供：

```text
seatunnel-cluster.sh
```

查看帮助：

```bash
cd /opt/seatunnel

./bin/seatunnel-cluster.sh --help
```

具体启动参数以当前安装版本为准。

---

# 5. Master 配置

Master 负责集群控制、任务协调和状态管理。

本次部署两个 Master：

| 节点 | 角色 |
|---|---|
| 137 | Master01 |
| 138 | Master02 |

## 5.1 Master 配置文件

文件路径：

```text
/opt/seatunnel/config/hazelcast-master.yaml
```

137 和 138 都需要该文件。

两台服务器的集群配置原则上保持一致：

- Cluster Name 一致。
- 成员发现配置一致。
- Master 成员地址一致。
- 网络端口一致。
- 心跳和故障检测配置一致。

示例成员地址：

```text
10.2.1.137
10.2.1.138
10.2.1.139
```

```yaml
hazelcast:
  cluster-name: seatunnel

  network:
    rest-api:
      enabled: true
      endpoint-groups:
        CLUSTER_WRITE:
          enabled: true
        DATA:
          enabled: true

    join:
      multicast:
        enabled: false
      tcp-ip:
        enabled: true
        member-list:
          # Master 节点
          - 10.2.1.137:5801
          - 10.2.1.138:5801

          # Worker 节点
          - 10.2.1.138:5802
          - 10.2.1.139:5802

    port:
      auto-increment: false
      port: 5801

  properties:
    hazelcast.heartbeat.failuredetector.type: phi-accrual
    hazelcast.heartbeat.interval.seconds: 2
    hazelcast.max.no.heartbeat.seconds: 180
    hazelcast.heartbeat.phiaccrual.failuredetector.threshold: 10
    hazelcast.heartbeat.phiaccrual.failuredetector.sample.size: 200
    hazelcast.heartbeat.phiaccrual.failuredetector.min.std.dev.millis: 100
```
实际成员地址和端口应按当前版本的 Hazelcast 配置格式填写。

## 5.2 Master 配置职责

| 配置项目 | 作用 |
|---|---|
| cluster-name | 集群名称 |
| member-list | 集群成员发现 |
| port | Master 通信端口 |
| network | 网络绑定及发现方式 |
| heartbeat | 节点心跳 |
| failure detector | 节点故障检测 |
| REST API | 管理接口 |

注意：

Master01 和 Master02 是同一个集群的成员，并不是分别配置两个互不相关的集群。

不要将两台 Master 配置成不同的 Cluster Name。

## 5.3 Master 主备说明

本次规划：

```text
137：初始优先 Master
138：备用 Master
```

但必须区分：

- 137 是部署规划中的优先节点。
- Active Master 是运行期间实际承担控制角色的节点。
- 138 是另一个参与选举的 Master。
- 137 故障后，138 应能按当前版本的 HA 机制接管。

如果当前版本没有提供 Master 优先级或固定 Leader 配置，则无法保证 137 每次重启后一定重新成为 Active Master。

---

# 6. Worker 配置

Worker 负责执行实际的数据读取、转换、写入任务。

本次部署两个 Worker：

| 节点 | Worker |
|---|---|
| 138 | Worker01 |
| 139 | Worker02 |

## 6.1 Worker 配置文件

文件路径：

```text
/opt/seatunnel/config/hazelcast-worker.yaml
```

138 和 139 都需要该文件。

配置原则：

- Cluster Name 与 Master 一致。
- Worker 成员发现配置一致。
- 使用各自正确的网络绑定地址。
- Worker 通信端口按版本配置。
- 不配置成独立集群。
- 不使用 Master 的启动配置替代 Worker 配置。

```yaml

hazelcast:
  cluster-name: seatunnel

  network:
    join:
      multicast:
        enabled: false

      tcp-ip:
        enabled: true
        member-list:
          # Master 节点
          - 10.2.1.137:5801
          - 10.2.1.138:5801

          # Worker 节点
          - 10.2.1.138:5802
          - 10.2.1.139:5802

    port:
      auto-increment: false
      port: 5802

  properties:
    hazelcast.heartbeat.failuredetector.type: phi-accrual
    hazelcast.heartbeat.interval.seconds: 2
    hazelcast.max.no.heartbeat.seconds: 180
    hazelcast.heartbeat.phiaccrual.failuredetector.threshold: 10
    hazelcast.heartbeat.phiaccrual.failuredetector.sample.size: 200
    hazelcast.heartbeat.phiaccrual.failuredetector.min.std.dev.millis: 100
```

## 6.2 Worker 与 Master 配置区别

| 配置项目 | Master | Worker |
|---|---|---|
| 配置文件 | hazelcast-master.yaml | hazelcast-worker.yaml |
| 集群名称 | 一致 | 一致 |
| 角色端口 | Master 端口 | Worker 端口 |
| 参与 Master 选举 | 是 | 否 |
| 管理集群状态 | 是 | 否 |
| 执行 ETL | 否 | 是 |
| 运行 JVM | 独立 | 独立 |

138 同时运行 Master02 和 Worker01，因此必须分别启动两个进程。

---

# 7. 公共配置 seatunnel.yaml

SeaTunnel 公共配置文件：

```text
/opt/seatunnel/config/seatunnel.yaml
```

所有部署 SeaTunnel 的服务器都需要该文件。

公共配置原则：

1. 集群相关公共参数保持一致。
2. Worker 执行参数按版本支持的方式设置。
3. Checkpoint 参数按任务恢复要求设置。
4. Master 状态备份参数按 HA 需要设置。
5. 不要混淆 IMap 备份与 Checkpoint 持久化。

如果当前版本支持 `backup-count`，应根据 Master 数量和状态恢复要求配置。

Checkpoint 的共享存储后端需要另行确认，不能仅凭开启 Checkpoint 就认为状态已经具备跨节点恢复能力。

---

# 8. Client 配置

客户端负责向 SeaTunnel 集群提交任务。

配置文件：

```text
/opt/seatunnel/config/hazelcast-client.yaml
```

客户端需要连接 Master 集群，而不是直接绑定某一个 Worker。

Master 地址规划：

```text
10.2.1.137
10.2.1.138
```

客户端配置必须与服务端的 Cluster Name 一致。

```yaml
hazelcast-client:
  cluster-name: seatunnel

  network:
    cluster-members:
      - 10.2.1.137:5801
      - 10.2.1.138:5801

    smart-routing: true

    connection-timeout: 10000

    redo-operation: true

  properties:
    hazelcast.client.heartbeat.interval: 5000
    hazelcast.client.heartbeat.timeout: 60000
```

如果 DolphinScheduler 在 138 上运行，应特别确认其提交任务时能够在 137 故障后连接备用 Master。

不能将客户端只配置成单一的 137 地址，然后宣称已经实现客户端入口 HA。

具体多地址发现和连接方式以所选版本为准。

---

# 9. JVM 内存规划

三台服务器内存均为 32GB。

由于 137 同时运行 Doris 和 Master，需要控制 Master 的资源使用。

## 9.1 JVM 初始规划

| 节点 | 服务 | 初始 Heap |
|---|---|---:|
| 137 | Doris | 按 Doris 原规划 |
| 137 | Master01 | 2GB |
| 138 | Master02 | 2GB |
| 138 | Worker01 | 8GB |
| 139 | Worker02 | 12GB |

以上是初始规划，应根据实际内存、Doris 使用情况和 DolphinScheduler 负载调整。

## 9.2 Master JVM

文件：

```text
/opt/seatunnel/config/jvm_master_options
```

初始参考：

```text
-Xms2g
-Xmx2g
-XX:+UseG1GC
-XX:+HeapDumpOnOutOfMemoryError
-XX:HeapDumpPath=/opt/seatunnel/logs
```

137、138 均使用 Master JVM 配置。

## 9.3 Worker JVM

文件：

```text
/opt/seatunnel/config/jvm_worker_options
```

138 初始参考：

```text
-Xms4g
-Xmx8g
-XX:+UseG1GC
-XX:+HeapDumpOnOutOfMemoryError
-XX:HeapDumpPath=/opt/seatunnel/logs
```

139 初始参考：

```text
-Xms6g
-Xmx12g
-XX:+UseG1GC
-XX:+HeapDumpOnOutOfMemoryError
-XX:HeapDumpPath=/opt/seatunnel/logs
```

注意：

138 还需要预留 DolphinScheduler 及 Master 的内存。

137 还需要预留 Doris 的内存，不能因为 Master 使用 2GB Heap 就忽略其 Direct Memory 和其他本地内存。

---

# 10. Checkpoint 共享存储

Checkpoint 用于保存任务执行状态。

本次必须使用 137、138、139 所在集群能够访问的共享持久化存储。

优先考虑企业现有：

- MinIO
- HDFS
- 当前版本支持的其他分布式存储

不建议将单机本地目录作为唯一 Checkpoint 存储。

## 10.1 参数规划

| 参数 | 填写值 |
|---|---|
| 存储类型 | 待确认 |
| 存储地址 | 待填写 |
| Bucket / Namespace | 待填写 |
| 访问账号 | 待填写 |
| 认证方式 | 待填写 |
| Checkpoint 周期 | 初始 60 秒 |
| Checkpoint 超时 | 初始 5 分钟 |
| 保留策略 | 按业务要求 |

## 10.2 验证要求

- 137 能访问共享存储。
- 138 能访问共享存储。
- 139 能访问共享存储。
- Checkpoint 可以写入。
- Checkpoint 可以读取。
- Worker 故障后能够按设计恢复任务状态。

注意：Checkpoint 恢复不等于 Doris Sink 自动具备 Exactly Once。必须验证重复写入和幂等处理。

---

# 11. 启动 Master 和 Worker

## 11.1 启动顺序

| 顺序 | 节点 | 角色 |
|---|---|---|
| 1 | 137 | Master01 |
| 2 | 138 | Master02 |
| 3 | 138 | Worker01 |
| 4 | 139 | Worker02 |

## 11.2 启动 Master01

在 137 执行：

```bash
cd /opt/seatunnel

./bin/seatunnel-cluster.sh -d -r master
```

## 11.3 启动 Master02

在 138 执行：

```bash
cd /opt/seatunnel

./bin/seatunnel-cluster.sh -d -r master
```

## 11.4 启动 Worker01

在 138 执行：

```bash
cd /opt/seatunnel

./bin/seatunnel-cluster.sh -d -r worker
```

## 11.5 启动 Worker02

在 139 执行：

```bash
cd /opt/seatunnel

./bin/seatunnel-cluster.sh -d -r worker
```

以上命令是对应发行版本提供该脚本和参数时的示例，正式执行前必须通过当前版本的 `--help` 确认。

如果当前版本使用不同启动入口或参数，应按该版本官方文档替换。

---

# 12. systemd 服务配置

建议 Master 和 Worker 使用独立 systemd 服务。

## 12.1 服务规划

| 节点 | 服务 |
|---|---|
| 137 | seatunnel-master.service |
| 138 | seatunnel-master.service、seatunnel-worker.service |
| 139 | seatunnel-worker.service |

## 12.2 Master 服务

在 137 和 138 创建：

```bash
vi /etc/systemd/system/seatunnel-master.service
```

模板：

```ini
[Unit]
Description=SeaTunnel Master
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=root
WorkingDirectory=/opt/seatunnel

# 根据当前版本确认前台启动命令
ExecStart=/opt/seatunnel/bin/seatunnel-cluster.sh -r master

Restart=on-failure
RestartSec=10
LimitNOFILE=65536

[Install]
WantedBy=multi-user.target
```

注意：如果启动脚本默认后台运行，应先确认如何以前台方式运行。不能将后台 Fork 脚本直接作为 `Type=simple` 的启动进程。

## 12.3 Worker 服务

在 138 和 139 创建：

```bash
vi /etc/systemd/system/seatunnel-worker.service
```

模板：

```ini
[Unit]
Description=SeaTunnel Worker
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=root
WorkingDirectory=/opt/seatunnel

# 根据当前版本确认前台启动命令
ExecStart=/opt/seatunnel/bin/seatunnel-cluster.sh -r worker

Restart=on-failure
RestartSec=10
LimitNOFILE=65536

[Install]
WantedBy=multi-user.target
```

## 12.4 加载服务

```bash
systemctl daemon-reload
```

## 12.5 启动服务

137：

```bash
systemctl enable --now seatunnel-master
```

138：

```bash
systemctl enable --now seatunnel-master
systemctl enable --now seatunnel-worker
```

139：

```bash
systemctl enable --now seatunnel-worker
```

检查：

```bash
systemctl status seatunnel-master
systemctl status seatunnel-worker
```

---

# 13. 防火墙规划

只开放必要的内部通信端口。

| 源地址 | 目标地址 | 用途 |
|---|---|---|
| 137 | 138 | Master 集群通信 |
| 138 | 137 | Master 集群通信 |
| 138 | 139 | Worker 集群通信 |
| 139 | 138 | Worker 集群通信 |
| 138 | 137 | Doris 数据访问 |
| 139 | 137 | Doris 数据访问 |
| DolphinScheduler | Master 入口 | 任务提交 |

端口以实际版本配置为准。

检查监听：

```bash
ss -lntp
```

检查防火墙：

```bash
firewall-cmd --list-all
```

不要在未核对真实监听端口前批量开放规则。

---

# 14. Doris 数据访问

Doris 部署在 137。

Worker 在 138、139。

两个 Worker 都需要访问 Doris FE 和实际承担写入任务的 BE 节点。

常见端口：

| 端口 | 用途 |
|---:|---|
| 8030 | FE HTTP |
| 9030 | FE Query |
| 8040 | BE HTTP |
| 9060 | BE Stream Load |

在 138 和 139 分别测试：

```bash
nc -vz 10.2.1.137 9030
nc -vz 10.2.1.137 8030
nc -vz 10.2.1.137 8040
nc -vz 10.2.1.137 9060
```

如果 Doris 有多个 BE，应检查两个 Worker 是否能访问实际参与写入的 BE。

---

# 15. DolphinScheduler 集成

DolphinScheduler 负责工作流调度，SeaTunnel 负责数据同步。

建议：

```text
DolphinScheduler
       |
       v
SeaTunnel Client
       |
       v
Master 集群
       |
       v
Worker 集群
       |
       v
Doris
```

## 15.1 任务提交入口

客户端应能够访问：

```text
10.2.1.137
10.2.1.138
```

如果当前版本支持多 Master 自动发现，应配置多个 Master 地址。

如果使用代理或统一入口，应验证：

- Master 切换后入口仍可用。
- 新任务可以正常提交。
- 任务状态可以正常查询。
- 任务日志可以正常获取。

## 15.2 DolphinScheduler HA

如果 DolphinScheduler 只部署在 138，则 138 整机故障仍可能导致调度服务不可用。

SeaTunnel Master HA 不会自动解决 DolphinScheduler 自身的单点问题。

---

# 16. HA 故障切换测试

部署完成后必须进行故障演练。

## 16.1 主 Master 故障

模拟 137 Master01 故障：

```bash
systemctl stop seatunnel-master
```

检查：

1. 138 Master02 是否正常接管。
2. 集群是否保持可用。
3. 是否可以提交新任务。
4. Worker 是否继续运行。
5. 已运行任务是否按 Checkpoint 恢复。

恢复：

```bash
systemctl start seatunnel-master
```

注意：137 同时运行 Doris，不要通过关闭整台 137 来模拟 Master 进程故障，以免影响 Doris 生产服务。

## 16.2 备用 Master 故障

在 138：

```bash
systemctl stop seatunnel-master
```

观察：

- 137 是否保持 Active。
- Worker01 是否继续运行。
- Worker02 是否继续运行。
- 是否能提交新任务。

恢复：

```bash
systemctl start seatunnel-master
```

## 16.3 Worker01 故障

在 138：

```bash
systemctl stop seatunnel-worker
```

观察：

- Worker02 是否继续工作。
- 已运行任务是否恢复。
- Checkpoint 是否正常读取。
- Doris 是否出现重复写入。

恢复：

```bash
systemctl start seatunnel-worker
```

## 16.4 Worker02 故障

在 139：

```bash
systemctl stop seatunnel-worker
```

观察 Worker01 是否正常承担后续任务。

恢复：

```bash
systemctl start seatunnel-worker
```

## 16.5 137 整机故障

模拟 137 不可用时：

- 138 是否能够接管 Master。
- Worker01 和 Worker02 是否继续运行。
- Checkpoint 是否仍然可以访问。
- DolphinScheduler 是否还能提交任务。
- Doris 是否不可用。

特别注意：由于 Doris 也在 137，整机故障时 Doris 会同时不可用。即使 SeaTunnel Master 成功切换，数据写入目标也不可用。因此本次架构并不代表 Doris 也实现了 HA。

---

# 17. 运维检查

## 17.1 Master 进程

```bash
ps -ef | grep -i seatunnel
```

## 17.2 Worker 进程

```bash
ps -ef | grep -i seatunnel
```

## 17.3 服务状态

```bash
systemctl status seatunnel-master
systemctl status seatunnel-worker
```

## 17.4 监听端口

```bash
ss -lntp
```

## 17.5 内存

```bash
free -h
```

## 17.6 CPU

```bash
top
```

## 17.7 磁盘

```bash
df -h
```

## 17.8 日志

```bash
journalctl -u seatunnel-master -n 100 --no-pager
journalctl -u seatunnel-worker -n 100 --no-pager
```

---

# 18. 部署验收清单

| 序号 | 验收项目 | 验收标准 |
|---:|---|---|
| 1 | 137 Master01 | 正常加入集群 |
| 2 | 138 Master02 | 正常加入集群 |
| 3 | 138 Worker01 | 正常加入集群 |
| 4 | 139 Worker02 | 正常加入集群 |
| 5 | Master 选举 | 能正常完成 Active/Standby 切换 |
| 6 | Master01 故障 | Master02 能按机制接管 |
| 7 | Master02 故障 | Master01 能保持服务 |
| 8 | Worker01 故障 | Worker02 能继续运行 |
| 9 | Worker02 故障 | Worker01 能继续运行 |
| 10 | Checkpoint | 能持久化和恢复 |
| 11 | DolphinScheduler | 能正常提交和查询任务 |
| 12 | Doris | 两个 Worker 都能正常写入 |
| 13 | 重复数据 | 已验证任务重试后的幂等性 |
| 14 | 资源监控 | Doris、Master、Worker 无明显资源争抢 |

---

# 19. 最终架构确认

本次 SeaTunnel 部署最终确定为：

| IP | Master | Worker | 其他服务 |
|---|---|---|---|
| 10.2.1.137 | Master01（初始优先） | 无 | Doris |
| 10.2.1.138 | Master02（备用） | Worker01 | DolphinScheduler（按现有规划） |
| 10.2.1.139 | 无 | Worker02 | 无 |

核心部署原则：

1. 三台服务器安装相同版本的 SeaTunnel。
2. 137、138 分别启动 Master。
3. 138、139 分别启动 Worker。
4. 138 同时运行 Master 和 Worker，使用不同配置文件和独立进程。
5. Master 与 Worker 使用不同的 Hazelcast 配置。
6. 所有节点使用一致的 Cluster Name。
7. Checkpoint 使用共享持久化存储。
8. Client 必须具备连接备用 Master 的能力。
9. 137 同时运行 Doris 和 Master，必须做好资源监控。
10. 正式上线前必须完成 Master、Worker 和整机故障演练。

**特别说明：** 本手册的服务器角色和部署结构已经确定。Master/Worker 的启动参数、Hazelcast 配置字段、Checkpoint 后端及 systemd 前台运行方式，应按最终选定的 SeaTunnel 版本核对。不要把其他版本的配置直接复制到生产环境。
