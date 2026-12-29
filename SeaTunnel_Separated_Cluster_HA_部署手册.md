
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


## 1. 部署目标

在 Rocky Linux 9.9 环境中，使用两台 ETL 服务器部署 SeaTunnel Separated Cluster，实现 Master 与 Worker 角色分离、双 Master 高可用。

本方案遵循以下原则：

1. Doris 独立部署，不与 SeaTunnel Worker 混合部署。
2. Master 和 Worker 采用独立进程、独立配置、独立 systemd 服务。
3. 两台 ETL 服务器均部署 Master 和 Worker。
4. Checkpoint 使用两台 ETL 服务器都能访问的持久化存储。
5. DolphinScheduler 负责任务调度，SeaTunnel 负责数据同步执行。
6. 尽量降低单台服务器故障对 ETL 服务的影响。

## 2. 服务器规划

### 2.1 服务器角色

| IP | 服务器角色 | SeaTunnel 部署 | 其他服务 |
|---|---|---|---|
| 10.2.1.137 | Doris 节点 | 不部署 | Doris FE / BE |
| 10.2.1.138 | ETL 节点 01 | Master01 + Worker01 | DolphinScheduler（如按现有规划部署） |
| 10.2.1.139 | ETL 节点 02 | Master02 + Worker02 | SeaTunnel Worker |

所有服务器配置：

- 操作系统：Rocky Linux 9.9
- 内存：32GB
- Java：JDK 17
- 时区：Asia/Shanghai

主机名建议：

| IP | 示例主机名 |
|---|---|
| 10.2.1.137 | dw-doris01 |
| 10.2.1.138 | dw-etl01 |
| 10.2.1.139 | dw-etl02 |

如果服务器已经设置了主机名，不需要为了本手册重新修改，只需要保证主机名解析一致。

### 2.2 SeaTunnel 集群角色

| 服务器 | Master | Worker |
|---|---|---|
| 10.2.1.138 | Master01 | Worker01 |
| 10.2.1.139 | Master02 | Worker02 |

这是 Separated Cluster 模式。

Master 负责集群控制、任务管理和调度协调；Worker 负责实际的数据读取、转换和写入。

Master 与 Worker 虽然部署在同一台物理服务器，但仍然是独立角色，分别启动、停止和管理。

### 2.3 架构图

```text
                 DolphinScheduler
                    任务调度
                        |
                        |
                SeaTunnel Client
                        |
              Master 集群访问入口
                        |
             +----------+----------+
             |                     |
             v                     v
       10.2.1.138             10.2.1.139
       ETL Node 01            ETL Node 02
       +-------------+       +-------------+
       | Master01    |       | Master02    |
       | Worker01    |       | Worker02    |
       +-------------+       +-------------+
             |                     |
             +----------+----------+
                        |
                 数据同步任务
                        |
             +----------+----------+
             |                     |
             v                     v
          数据源                 Doris
                               10.2.1.137
```

注意：实际任务提交入口、Master 发现和客户端连接方式，需要以所选 SeaTunnel 版本的启动脚本和配置为准。

## 3. 部署目录规划

统一使用 `/opt/seatunnel` 作为安装目录。

建议目录结构：

```text
/opt/seatunnel/
├── bin/
├── config/
├── connectors/
├── lib/
├── logs/
├── master/
│   ├── config/
│   └── logs/
├── worker/
│   ├── config/
│   └── logs/
└── conf/
```

说明：

- `bin`：SeaTunnel 启动和管理脚本。
- `config`：基础配置。
- `connectors`：连接器相关文件，具体以发行包结构为准。
- `lib`：运行依赖。
- `master`：Master 独立配置及日志。
- `worker`：Worker 独立配置及日志。
- `logs`：公共日志目录。

实际发行包目录可能不同，不要为了套用上述目录结构而移动或删除发行包自带文件。

## 4. 部署前检查

以下操作在 138、139 两台服务器分别执行。

### 4.1 检查操作系统

```bash
cat /etc/rocky-release
uname -r
hostnamectl
```

确认操作系统为 Rocky Linux 9.9。

### 4.2 检查 Java

```bash
java -version
echo $JAVA_HOME
```

确认使用 JDK 17。

建议统一 Java 环境变量：

```bash
cat >> /etc/profile.d/java.sh <<'EOF'
export JAVA_HOME=/usr/lib/jvm/java-17-openjdk
export PATH=$JAVA_HOME/bin:$PATH
EOF

source /etc/profile.d/java.sh
```

如果实际 JDK 安装目录不同，使用当前服务器的实际路径，不要直接覆盖错误的 JAVA_HOME。

### 4.3 检查时间同步

```bash
timedatectl
chronyc sources -v
```

确认：

- 时区为 Asia/Shanghai。
- 两台服务器时间同步正常。
- 使用企业内部 NTP 时间源。

设置时区：

```bash
timedatectl set-timezone Asia/Shanghai
```

### 4.4 配置主机名解析

检查：

```bash
cat /etc/hosts
```

如企业 DNS 尚未配置对应解析，可以在两台 ETL 服务器的 `/etc/hosts` 中增加：

```text
10.2.1.138 dw-etl01
10.2.1.139 dw-etl02
10.2.1.137 dw-doris01
```

要求：

- 两台 ETL 服务器解析结果一致。
- 不要将同一个 IP 配置成不同的主机名。
- 如果实际主机名不同，使用实际主机名替换示例名称。

### 4.5 检查网络连通性

在 138 上：

```bash
ping -c 4 10.2.1.139
```

在 139 上：

```bash
ping -c 4 10.2.1.138
```

检查 Doris：

```bash
ping -c 4 10.2.1.137
```

检查端口连通性时，使用实际配置的端口进行测试。

## 5. 安装 SeaTunnel

### 5.1 上传安装包

分别将 SeaTunnel 安装包上传到：

```text
10.2.1.138
10.2.1.139
```

建议统一放在：

```text
/opt/packages/
```

检查文件：

```bash
ls -lh /opt/packages/
```

### 5.2 解压安装包

根据实际下载的发行包文件名执行：

```bash
mkdir -p /opt/seatunnel
```

将安装包解压到 `/opt/seatunnel`。

如果解压后出现多层目录，应根据实际目录结构整理，避免形成：

```text
/opt/seatunnel/apache-seatunnel-版本号/apache-seatunnel-版本号/
```

确认安装目录：

```bash
ls -lah /opt/seatunnel
```

### 5.3 检查安装包

```bash
find /opt/seatunnel -maxdepth 2 -type f | head -50
```

检查启动脚本：

```bash
find /opt/seatunnel -type f \
  \( -name '*master*.sh' -o -name '*worker*.sh' -o -name '*seatunnel*.sh' \)
```

不要直接套用其他版本的启动参数。不同发行版本的 Separated Cluster 启动入口、参数格式及配置项可能不同。

部署前应先核对当前安装包自带的配置模板、启动脚本和对应版本官方文档。

## 6. Separated Cluster 配置设计

### 6.1 配置原则

两台 ETL 服务器分别配置：

- Master01
- Worker01
- Master02
- Worker02

Master 与 Worker 使用不同的配置文件。

建议逻辑配置位置：

```text
/opt/seatunnel/master/config/
/opt/seatunnel/worker/config/
```

如果所选版本要求使用固定配置文件路径，应遵循该版本要求，不要自行更改启动脚本无法识别的目录。

### 6.2 Master 集群配置

两台服务器的 Master 配置必须保持集群参数一致。

核心配置原则：

| 配置项 | 要求 |
|---|---|
| 集群名称 | 两台 Master 必须一致 |
| 成员发现 | 能发现两台服务器上的 Master 和 Worker |
| Master 地址 | 包含 138、139 |
| 网络绑定 | 使用正确的业务网卡地址 |
| 端口 | 两台服务器保持一致的端口规划 |
| 集群通信 | 138、139 双向可达 |

成员地址示例：

```text
10.2.1.138
10.2.1.139
```

注意：

上述内容只是集群成员规划，不是可以直接复制的完整 YAML 配置。具体的 `cluster-name`、成员发现、网络配置字段，需要使用当前发行版本的配置模板填写。

不要将其他版本的 Hazelcast 配置直接复制过来。

### 6.3 Worker 配置

Worker01：

```text
节点：10.2.1.138
角色：Worker
```

Worker02：

```text
节点：10.2.1.139
角色：Worker
```

两台 Worker 应当：

1. 加入同一个 SeaTunnel 集群。
2. 使用一致的集群名称。
3. 使用一致的网络发现配置。
4. 使用不同的本机绑定地址。
5. 使用各自独立的工作目录和日志目录。
6. 根据内存情况配置 JVM。

### 6.4 Master 与 Worker 端口

端口必须以当前版本的实际配置为准。

常见规划参考：

| 组件 | 常见端口 | 用途 |
|---|---:|---|
| Master 集群通信 | 5801 | 集群成员通信参考 |
| Worker 集群通信 | 5802 | Worker 集群通信参考 |
| SeaTunnel REST API | 按版本配置 | 管理和客户端访问 |
| DolphinScheduler | 按现有部署配置 | 调度服务 |
| Doris FE HTTP | 8030 | Doris Web/API |
| Doris FE Query | 9030 | Doris MySQL 协议 |

注意：

5801、5802 是常见 Hazelcast 端口参考，并不代表所有 SeaTunnel 版本均使用相同端口。

部署前需要检查实际监听端口：

```bash
ss -lntp
```

## 7. JVM 内存规划

两台服务器均为 32GB 内存。

考虑到 138 还可能运行 DolphinScheduler，建议初始采用以下分配：

| 节点 | 进程 | 初始 Heap 建议 |
|---|---|---:|
| 138 | Master01 | 2GB |
| 138 | Worker01 | 8GB |
| 139 | Master02 | 2GB |
| 139 | Worker02 | 12GB |

以上为初始规划，不是固定上限。

138 需要额外给 DolphinScheduler、操作系统、文件缓存和其他服务预留内存。

139 可承担更多 ETL 计算任务。

### 7.1 JVM 参数参考

Master：

```bash
-Xms2g
-Xmx2g
```

Worker01：

```bash
-Xms4g
-Xmx8g
```

Worker02：

```bash
-Xms6g
-Xmx12g
```

如果当前版本支持独立 JVM 环境变量或启动参数，应分别设置 Master 和 Worker 的 Heap。

### 7.2 内存监控

```bash
free -h
```

查看 Java 进程：

```bash
ps -ef | grep java
```

查看进程实际内存：

```bash
ps -eo pid,comm,rss,%mem --sort=-rss | head
```

注意：

Java 进程实际 RSS 不只包含 Heap，还包括 Metaspace、Direct Memory、线程栈和本地内存。

不能将 32GB 物理内存全部分配给 Java Heap。

## 8. Checkpoint 与状态持久化

### 8.1 为什么需要 Checkpoint

Checkpoint 用于保存任务运行状态。

当 Worker 异常退出、任务需要恢复时，系统可以根据持久化的 Checkpoint 恢复任务状态。

但需要注意：

开启 Checkpoint 不等于所有连接器都能做到 Exactly Once。

最终恢复能力还取决于：

- Source 是否支持状态恢复。
- Sink 是否支持事务或幂等写入。
- Checkpoint 是否成功持久化。
- 任务是否使用了正确的恢复配置。
- 目标端是否能够处理重复提交。

### 8.2 Checkpoint 存储规划

Checkpoint 必须使用 138、139 都可以访问的持久化存储。

优先考虑企业现有：

- MinIO
- HDFS
- 其他支持当前 SeaTunnel 版本的共享存储

不建议：

```text
/tmp
```

不建议将单台服务器的本地目录作为整个集群的唯一 Checkpoint 存储。

原因：

如果 Checkpoint 仅存在 138 本地磁盘，138 整机故障后，139 无法直接访问该状态。

### 8.3 Checkpoint 配置原则

根据当前版本支持的配置方式，配置：

1. Checkpoint 开启。
2. Checkpoint 周期。
3. Checkpoint 持久化地址。
4. Checkpoint 超时时间。
5. 任务恢复策略。
6. Checkpoint 清理策略。

示例参数规划：

| 项目 | 建议初始值 |
|---|---|
| Checkpoint 周期 | 60 秒 |
| Checkpoint 超时 | 5 分钟 |
| 存储方式 | 共享持久化存储 |
| 恢复策略 | 从最近成功 Checkpoint 恢复 |
| 状态清理 | 按保留策略清理 |

具体配置字段必须以所选版本的配置模板为准。

### 8.4 IMap 持久化与备份

如果当前版本使用 Hazelcast IMap 管理集群状态，需要区分：

- IMap backup-count：内存副本数量。
- IMap persistence：状态持久化能力。
- Checkpoint：任务运行状态保存机制。

这三者不是同一个功能。

例如：

```text
backup-count = 1
```

通常表示为数据保留一个备份副本，但不代表所有 Master 同时宕机后，内存中的状态一定不会丢失。

如果当前版本支持 IMap persistence，应单独配置并进行故障恢复测试。

## 9. systemd 服务管理

建议将 Master 和 Worker 分别注册为 systemd 服务。

这样可以实现：

- 开机自动启动。
- 进程异常自动重启。
- 独立启停。
- 日志查看。
- 服务状态管理。

### 9.1 服务规划

138：

```text
seatunnel-master.service
seatunnel-worker.service
```

139：

```text
seatunnel-master.service
seatunnel-worker.service
```

服务名称可以在两台服务器保持一致，因为它们分别运行在不同主机。

### 9.2 Master systemd 模板

创建：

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

# 根据当前发行版本的官方启动脚本填写
ExecStart=/实际版本对应的Master启动命令

Restart=on-failure
RestartSec=10
LimitNOFILE=65536

[Install]
WantedBy=multi-user.target
```

### 9.3 Worker systemd 模板

创建：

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

# 根据当前发行版本的官方启动脚本填写
ExecStart=/实际版本对应的Worker启动命令

Restart=on-failure
RestartSec=10
LimitNOFILE=65536

[Install]
WantedBy=multi-user.target
```

注意：

以上 `ExecStart` 是待填写项，不可直接执行。

必须先核对当前版本自带启动脚本的参数和前台运行方式，再写入 systemd。

不要直接将一个会后台 Fork 的脚本与 `Type=simple` 混用。

### 9.4 加载服务

完成启动命令配置后：

```bash
systemctl daemon-reload
```

检查：

```bash
systemctl cat seatunnel-master
systemctl cat seatunnel-worker
```

### 9.5 启动服务

先启动两台服务器的 Master，再启动两台服务器的 Worker。

```bash
systemctl start seatunnel-master
systemctl start seatunnel-worker
```

设置开机启动：

```bash
systemctl enable seatunnel-master
systemctl enable seatunnel-worker
```

查看状态：

```bash
systemctl status seatunnel-master
systemctl status seatunnel-worker
```

查看日志：

```bash
journalctl -u seatunnel-master -f
journalctl -u seatunnel-worker -f
```

如果当前版本日志输出到文件，也应同时检查对应日志文件。

## 10. 防火墙规划

只开放实际需要的集群通信端口。

建议原则：

1. 138 与 139 之间允许 Master、Worker 集群通信。
2. DolphinScheduler 只访问必要的 SeaTunnel 提交入口。
3. ETL 节点访问 Doris 必需端口。
4. 不向办公网或互联网直接开放 Hazelcast 集群端口。
5. REST API 应按访问来源限制。

示例：如果最终确认集群通信端口为 5801、5802，可在两台 ETL 服务器配置来源限制。

```bash
firewall-cmd --permanent \
  --add-rich-rule='rule family="ipv4" source address="10.2.1.138" port port="5801" protocol="tcp" accept'

firewall-cmd --permanent \
  --add-rich-rule='rule family="ipv4" source address="10.2.1.139" port port="5801" protocol="tcp" accept'
```

Worker 端口也按实际配置增加规则。

重新加载：

```bash
firewall-cmd --reload
```

查看规则：

```bash
firewall-cmd --list-all
```

注意：

以上只是防火墙规则示例。实际部署时应先确认当前版本使用的端口、通信方向及访问来源，避免遗漏必要端口或错误开放端口。

## 11. Doris 数据源连通性

SeaTunnel Worker 部署在：

```text
10.2.1.138
10.2.1.139
```

Doris 部署在：

```text
10.2.1.137
```

Worker 必须能够访问 Doris 的 FE 和 BE 相关服务端口。

常见端口：

| 端口 | 用途 |
|---:|---|
| 8030 | FE HTTP |
| 9030 | FE MySQL Query |
| 8040 | BE HTTP |
| 9060 | BE Stream Load |

实际端口以 Doris 配置为准。

测试 FE Query：

```bash
nc -vz 10.2.1.137 9030
```

测试 FE HTTP：

```bash
nc -vz 10.2.1.137 8030
```

测试 BE：

```bash
nc -vz 10.2.1.137 8040
nc -vz 10.2.1.137 9060
```

如果 Doris 存在多个 BE，必须检查两个 Worker 是否都能访问实际承担写入任务的 BE 节点。

## 12. DolphinScheduler 集成

### 12.1 职责划分

| 组件 | 职责 |
|---|---|
| DolphinScheduler | 工作流编排、定时调度、依赖管理 |
| SeaTunnel Client | 提交数据同步任务 |
| SeaTunnel Master | 集群控制、任务协调 |
| SeaTunnel Worker | 实际数据读取和写入 |
| Doris | 数据存储与分析 |

DolphinScheduler 不负责替代 SeaTunnel 的数据执行引擎。

### 12.2 任务提交设计

DolphinScheduler 中通过 Shell 任务或对应版本支持的 SeaTunnel 任务插件提交任务。

建议将任务配置文件纳入统一目录管理。

例如：

```text
/opt/etl/jobs/
├── ods/
├── dwd/
├── dim/
└── ads/
```

任务配置文件示例：

```text
/opt/etl/jobs/ods/ods_user_sync.conf
```

任务提交命令应使用当前 SeaTunnel 版本支持的 Client 提交方式。

不要将普通本地模式启动命令直接当成 Separated Cluster 提交命令。

### 12.3 HA 提交入口

DolphinScheduler 的提交端需要具备 Master 故障后的连接能力。

需要核实当前版本是否支持：

- 多 Master 地址配置。
- 集群自动发现。
- 固定 REST API 入口。
- 负载均衡或代理入口。

如果使用 Nginx 或其他代理，应确认代理转发的 API 和会话机制符合 SeaTunnel 当前版本要求。

不能只将一个固定 Master IP 写入 DolphinScheduler，然后宣称已经实现提交入口 HA。

### 12.4 DolphinScheduler 自身 HA

SeaTunnel 双 Master 不代表 DolphinScheduler 自身也具备 HA。

如果 DolphinScheduler 只部署在 138，那么 138 整机故障时：

- SeaTunnel 139 仍可能保留一个 Master 和一个 Worker。
- DolphinScheduler 调度服务可能不可用。
- 自动调度和任务编排会受到影响。

如需要完整调度层 HA，应另行规划 DolphinScheduler 的 Master、Worker、数据库及注册中心高可用。

## 13. 集群启动顺序

建议首次部署按以下顺序执行。

### 第一步：检查 138

```bash
hostname
java -version
free -h
df -h
```

### 第二步：检查 139

```bash
hostname
java -version
free -h
df -h
```

### 第三步：启动 Master01

在 138：

```bash
systemctl start seatunnel-master
```

检查：

```bash
systemctl status seatunnel-master
```

### 第四步：启动 Master02

在 139：

```bash
systemctl start seatunnel-master
```

检查：

```bash
systemctl status seatunnel-master
```

### 第五步：启动 Worker01

在 138：

```bash
systemctl start seatunnel-worker
```

### 第六步：启动 Worker02

在 139：

```bash
systemctl start seatunnel-worker
```

### 第七步：检查进程

两台服务器分别执行：

```bash
ps -ef | grep -i seatunnel
```

检查监听端口：

```bash
ss -lntp
```

检查日志：

```bash
journalctl -u seatunnel-master -n 100 --no-pager
journalctl -u seatunnel-worker -n 100 --no-pager
```

## 14. HA 故障测试

不能仅凭两个 Master 进程正常就认定 HA 部署成功。

需要通过真实故障演练验证。

### 14.1 Master01 故障

在 138：

```bash
systemctl stop seatunnel-master
```

观察：

1. Master02 是否保持运行。
2. 集群是否仍然可用。
3. 新任务能否正常提交。
4. 已运行任务是否继续执行。
5. Master01 恢复后能否重新加入集群。

恢复：

```bash
systemctl start seatunnel-master
```

### 14.2 Master02 故障

在 139：

```bash
systemctl stop seatunnel-master
```

检查 Master01 是否正常工作。

恢复：

```bash
systemctl start seatunnel-master
```

### 14.3 Worker01 故障

在 138：

```bash
systemctl stop seatunnel-worker
```

观察：

- Worker02 是否继续工作。
- 已运行任务是否发生重新调度。
- Checkpoint 是否能够恢复。
- Doris 是否出现重复写入。
- Worker01 恢复后是否重新加入集群。

恢复：

```bash
systemctl start seatunnel-worker
```

### 14.4 Worker02 故障

在 139：

```bash
systemctl stop seatunnel-worker
```

重复执行 Worker 故障测试。

恢复：

```bash
systemctl start seatunnel-worker
```

### 14.5 ETL 节点整机故障

模拟 138 不可用。

观察：

- 139 是否保留 Master02。
- 139 是否保留 Worker02。
- 是否能够提交新任务。
- 已运行任务是否可以恢复。
- Checkpoint 是否能从共享存储读取。

随后恢复 138，确认 Master01 和 Worker01 能重新加入。

### 14.6 Doris 写入恢复测试

建议建立独立测试表，不要直接使用生产表测试。

测试：

1. SeaTunnel 从测试数据源读取数据。
2. 写入 Doris 测试表。
3. 在任务运行期间模拟 Worker 故障。
4. 观察任务恢复情况。
5. 检查是否存在重复数据。
6. 检查数据条数和业务主键唯一性。

特别注意：

Checkpoint 恢复不等于 Doris Sink 自动具备 Exactly Once。

必须根据 Doris Sink 的写入方式、事务能力、主键模型和重试机制验证最终数据一致性。

## 15. 运维检查命令

### 15.1 服务状态

```bash
systemctl status seatunnel-master
systemctl status seatunnel-worker
```

### 15.2 进程

```bash
ps -ef | grep -i seatunnel
```

### 15.3 端口

```bash
ss -lntp
```

### 15.4 内存

```bash
free -h
```

```bash
ps -eo pid,comm,rss,%mem --sort=-rss | head -20
```

### 15.5 磁盘

```bash
df -h
```

```bash
du -sh /opt/seatunnel/logs
```

### 15.6 文件句柄

```bash
cat /proc/$(pgrep -f 'seatunnel' | head -1)/limits | grep 'open files'
```

### 15.7 日志

```bash
journalctl -u seatunnel-master --since "30 minutes ago"
journalctl -u seatunnel-worker --since "30 minutes ago"
```

## 16. 安全与生产建议

### 16.1 账号权限

生产环境建议创建独立运行账号，例如：

```text
seatunnel
```

目录权限：

```bash
chown -R seatunnel:seatunnel /opt/seatunnel
```

如果使用独立账号，systemd 中的 `User` 和 `Group` 应相应调整。

不要在生产环境长期使用 root 运行 SeaTunnel。

### 16.2 敏感信息

数据库账号、密码、Token 等敏感信息不要直接提交到 Git。

建议采用：

- 独立凭据配置。
- 环境变量。
- 密钥管理服务。
- 权限受控的配置文件。

### 16.3 日志管理

建议配置日志滚动：

- 按日期或文件大小切分。
- 设置保留周期。
- 防止日志占满系统盘。
- 定期检查异常日志。

### 16.4 资源隔离

138 还可能承载 DolphinScheduler，应特别关注：

- CPU 使用率。
- 内存使用率。
- Java Heap。
- Direct Memory。
- 磁盘 IO。
- 网络吞吐量。

如果 ETL 任务影响调度服务，应优先调整 Worker 并发、Heap 和任务资源分配。

## 17. 部署验收标准

| 验收项目 | 验收要求 |
|---|---|
| 服务器规划 | Doris 与 ETL 节点职责分离 |
| Master | 两台 Master 正常运行 |
| Worker | 两台 Worker 正常运行 |
| 集群发现 | 四个角色能按预期加入集群 |
| 网络 | 集群通信端口双向连通 |
| 资源 | JVM 内存及系统资源无明显异常 |
| Checkpoint | 能成功持久化并读取 |
| 任务提交 | 能正常提交数据同步任务 |
| 任务执行 | Worker 能正常执行任务 |
| Master 故障 | 单个 Master 故障后集群仍可用 |
| Worker 故障 | 单个 Worker 故障后能按设计恢复 |
| 整机故障 | 单台 ETL 节点故障后剩余节点可工作 |
| Doris 写入 | 数据正确，无不可接受的重复写入 |
| 日志 | 能定位 Master、Worker 运行异常 |
| 开机启动 | 服务器重启后服务按顺序恢复 |

## 18. 最终部署架构

```text
                    企业数据平台
                         |
                  DolphinScheduler
                         |
                  SeaTunnel Client
                         |
              +----------+----------+
              |                     |
              v                     v
        10.2.1.138             10.2.1.139
        Rocky Linux 9.9        Rocky Linux 9.9
        32GB                   32GB
              |                     |
        +-----------+         +-----------+
        | Master01  |         | Master02  |
        | Worker01  |         | Worker02  |
        +-----------+         +-----------+
              |                     |
              +----------+----------+
                         |
                    数据同步任务
                         |
                         v
                    10.2.1.137
                    Doris 节点
                    Rocky Linux
                    32GB
```

最终规划：

- 10.2.1.137：Doris 专用节点，不部署 SeaTunnel。
- 10.2.1.138：SeaTunnel Master01 + Worker01。
- 10.2.1.139：SeaTunnel Master02 + Worker02。
- SeaTunnel：Separated Cluster。
- Master：双节点。
- Worker：双节点。
- Checkpoint：使用共享持久化存储。
- DolphinScheduler：负责工作流调度。
- Doris：作为数据仓库目标端。

**重要说明：** 本手册中的服务器规划、部署职责、资源分配和 HA 验收流程可以作为实施基线。SeaTunnel 不同版本在 Master/Worker 启动参数、配置字段、Hazelcast 成员发现、REST API 和状态持久化方面可能存在差异。正式启动前，应以实际安装包自带的配置模板和对应版本官方文档核对配置，尤其不能直接复制其他版本的启动参数。
