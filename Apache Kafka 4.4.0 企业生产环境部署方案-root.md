# Apache Kafka 4.4.0 企业生产环境部署方案

**文档版本：** V1.0  
**编写日期：** 2026-12-28  
**操作系统：** Rocky Linux 9.9  
**Kafka 版本：** 4.4.0（二进制包 `kafka_2.13-4.4.0.tgz`）  
**部署模式：** KRaft 动态仲裁（Dynamic Quorum）  
**部署架构：** 3 节点，每节点 1 个 Controller 进程 + 1 个 Broker 进程（分离进程、同机部署，共 6 个进程）  
**Java 版本：** OpenJDK 17  
**部署方式：** Apache 官方二进制包 + systemd  
**安装目录：** `/opt/kafka`  
**数据目录：** `/data/kafka`  
**节点地址：** 10.2.1.137、10.2.1.138、10.2.1.139  

> **基线范围说明**
>
> 本方案第 2～8 章给出的安装基线为**内网可信区 PLAINTEXT** 模式：安装简单、便于先打通集群，但**没有认证、没有 ACL、没有传输加密**。Apache Kafka 4.4 官方安全模型明确指出：新安装的集群默认接受未认证的 PLAINTEXT 连接且不进行授权，只适用于封闭的可信环境。
>
> 如果 9092/9093 端口所在网络并非严格隔离，或集群需要承载多租户/办公网/合作方流量，必须在业务接入前按第 10 章完成 SASL/SSL、StandardAuthorizer 与 ACL 加固，否则任何能访问 Broker 的主机都可以读写数据甚至管理集群。

---

## 4.4.0 关键注意事项（先读）

1. **Kafka 4.4 仅支持 KRaft 模式**，ZooKeeper 模式已经移除，不存在 `zookeeper.connect` 配置。
2. **动态仲裁不使用 `controller.quorum.voters`**。所有 Controller 和 Broker 都必须配置 `controller.quorum.bootstrap.servers`；只要配置了 `controller.quorum.voters`，集群就是静态仲裁，无法在运行时增删 Controller。
3. **`kraft.version` 必须为 1** 才支持动态 Controller 成员变更。全新集群按本文使用 `--standalone` 引导第一个 Controller，会直接以动态仲裁方式格式化；初始化完成后必须用 `kafka-features.sh --bootstrap-controller ... describe` 验证 `kraft.version` 的 `FinalizedVersionLevel` 为 `1`。
4. **`node.id` 全局唯一**。本方案 Controller 使用 101/102/103，Broker 使用 1/2/3；6 个进程的 `node.id` 不能重复。`broker.id` 在 4.4 已弃用，统一使用 `node.id`。
5. **格式化必须使用同一个 Cluster ID，且每个目录只格式化一次**。不要把 `meta.properties`、`__cluster_metadata` 在节点之间复制；不要在已有数据的目录上重新 format。
6. **4.4 的存储目录版本约束（KIP-1170）**：由 `kafka-storage.sh` 格式化的存储目录不再向前兼容，Broker 版本必须大于等于格式化该目录时所用工具的版本。本方案用 4.4.0 工具格式化后，后续不能把二进制直接降级到 4.3 或更早。
7. **不要在本机裸跑不带参数的 `kafka-server-stop.sh`**。该脚本不带参数时会杀掉本机所有 `kafka.Kafka` 进程，导致同机的 Controller 和 Broker 一起停止；本方案统一使用 `systemctl stop kafka-broker` / `systemctl stop kafka-controller`，systemd 单元也不配置 `ExecStop`，直接向 Java 主进程发送 SIGTERM。
8. **4.4 工具变化**：`kafka-broker-api-versions.sh` 已弃用，改用 `kafka-cluster.sh api-versions`；命令行工具属性参数优先用 `--command-property`、`--command-config`、`--formatter-property`，旧的 `--producer-property`、`--consumer-property`、`--property` 已标记弃用。
9. **同机双进程的故障域是“整台主机”**：一台主机故障会同时失去 1 个 Broker 和 1 个 Controller。3 节点部署只能容忍 **1 台主机**故障，不能容忍 2 台。
10. **Controller 元数据目录与 Broker 数据目录必须分开**：本方案分别为 `/data/kafka/controller` 和 `/data/kafka/broker`，绝不能共用同一个目录。

---

## 1. 项目总体规划

### 1.1 部署架构

```
                    KRaft Controller Quorum（动态仲裁，TCP 9093）
              ┌──────────────────────┬──────────────────────┐
              │                      │                      │
        ┌─────▼──────────┐    ┌──────▼─────────┐    ┌───────▼────────┐
        │ kafka01        │    │ kafka02        │    │ kafka03        │
        │ 10.2.1.137     │    │ 10.2.1.138     │    │ 10.2.1.139     │
        │                │    │                │    │                │
        │ Controller 101 │◄──►│ Controller 102 │◄──►│ Controller 103 │
        │ Broker     1   │    │ Broker     2   │    │ Broker     3   │
        └─────┬──────────┘    └──────┬─────────┘    └───────┬────────┘
              │                      │                      │
              └──────────────────────┼──────────────────────┘
                                     │
                        Broker 复制与客户端流量（TCP 9092）
                        PLAINTEXT://10.2.1.137:9092
                        PLAINTEXT://10.2.1.138:9092
                        PLAINTEXT://10.2.1.139:9092
```

- 每个节点运行两个独立的 Kafka 进程：`process.roles=controller` 与 `process.roles=broker`。
- 两个进程共用同一份 `/opt/kafka` 二进制，但使用不同的配置文件、不同的数据目录、不同的 systemd 服务单元。
- Controller 之间、Broker 与 Controller 之间使用 9093 端口进行仲裁与元数据通信。
- Broker 之间以及客户端与 Broker 之间使用 9092 端口。
- 3 个 Controller 组成 Raft 仲裁，3 个 Broker 存放分区副本；每个节点都是“控制面 + 数据面”合设，但进程隔离。

### 1.2 节点与进程规划

| 主机名  | IP 地址    | Controller `node.id` | Controller 监听                | Broker `node.id` | Broker 监听 / 对外通告        |
| ------- | ---------- | -------------------- | ------------------------------ | ---------------- | ----------------------------- |
| kafka01 | 10.2.1.137 | 101                  | `CONTROLLER://10.2.1.137:9093` | 1                | `PLAINTEXT://10.2.1.137:9092` |
| kafka02 | 10.2.1.138 | 102                  | `CONTROLLER://10.2.1.138:9093` | 2                | `PLAINTEXT://10.2.1.138:9092` |
| kafka03 | 10.2.1.139 | 103                  | `CONTROLLER://10.2.1.139:9093` | 3                | `PLAINTEXT://10.2.1.139:9092` |

说明：

- 主机名 `kafka01/kafka02/kafka03` 为本方案约定，可按企业命名规范替换，但必须同步修改 `/etc/hosts`、配置文件和证书 SAN（将来启用 TLS 时）。
- 所有节点的 `controller.quorum.bootstrap.servers` 都配置为：
  `10.2.1.137:9093,10.2.1.138:9093,10.2.1.139:9093`。
- 本方案直接绑定各节点的业务 IP，避免使用 `0.0.0.0` 导致 Controller 对外通告地址不明确。

### 1.3 版本与目录规划

| 组件                | 版本 / 路径                                              | 说明                                                         |
| ------------------- | -------------------------------------------------------- | ------------------------------------------------------------ |
| 操作系统            | Rocky Linux 9.9                                          | 最小化安装或按企业基线加固                                   |
| OpenJDK             | 17（`java-17-openjdk-devel`）                            | 运行用户为 `root`（本方案全程使用 root 部署与运行），`JAVA_HOME=/usr/lib/jvm/java-17-openjdk` |
| Apache Kafka        | 4.4.0                                                    | 官方二进制包 `kafka_2.13-4.4.0.tgz`                          |
| 安装目录            | `/opt/kafka-4.4.0`，软链 `/opt/kafka`                    | 版本目录保留，便于同版本补丁升级与回滚                       |
| 配置目录            | `/opt/kafka/config`                                      | `controller.properties`、`broker.properties`，放在安装目录的 `config` 下，仅 root 可写 |
| Controller 数据目录 | `/data/kafka/controller`                                 | 存放 KRaft 元数据日志、`meta.properties`                     |
| Broker 数据目录     | `/data/kafka/broker`                                     | 存放分区日志、`meta.properties`                              |
| 日志目录            | `/data/kafka/logs/controller`、`/data/kafka/logs/broker` | 由 systemd 环境变量 `LOG_DIR` 指定，与数据同盘、独立子目录，并通过滚动策略限制总大小 |
| systemd 单元        | `kafka-controller.service`、`kafka-broker.service`       | 安装在 `/etc/systemd/system/`                                |
| 运维记录            | `/root/kafka-cluster-id`                                 | 记录 Cluster ID，需纳入配置备份与 CMDB                       |

> 说明：`/opt/kafka` 是指向版本目录的软链，`/opt/kafka/config` 实际位于 `/opt/kafka-4.4.0/config` 内。同版本补丁升级切换软链前，必须先把 `controller.properties`、`broker.properties` 复制到新版本目录的 `config` 下（详见 12.2 节）；否则切换后 `/opt/kafka/config` 指向新版本目录，其中只有官方默认模板，服务会因找不到自定义配置而启动失败。

### 1.4 端口规划

| 端口 | 协议 | 所属进程   | 用途                                               | 建议开放范围                           |
| ---- | ---- | ---------- | -------------------------------------------------- | -------------------------------------- |
| 9092 | TCP  | Broker     | 客户端读写、Broker 间复制（`PLAINTEXT`）           | 仅 Kafka 节点及已登记的客户端网段      |
| 9093 | TCP  | Controller | Controller 仲裁、Broker 获取元数据（`CONTROLLER`） | 仅 3 台 Kafka 节点（及受控运维跳板机） |
| 22   | TCP  | sshd       | 运维管理                                           | 仅堡垒机 / 管理网段                    |

本方案不涉及 ZooKeeper，无需 2181/2888/3888 端口；也不开放 JMX 端口，监控接入见 8.6 节。

### 1.5 故障域与可用性边界

| 场景                                         | 剩余 Controller                           | 剩余 Broker              | 集群行为                                                     |
| -------------------------------------------- | ----------------------------------------- | ------------------------ | ------------------------------------------------------------ |
| 1 台主机故障（Controller + Broker 同时丢失） | 2 / 3，仍有多数派                         | 2 / 3，分区仍有 2 个副本 | 控制面可选举新 Leader；`min.insync.replicas=2` 且 `acks=all` 时可继续写入；第二台主机再故障则写入不可用 |
| 仅 1 个 Broker 进程故障                      | 3 / 3                                     | 2 / 3                    | 同上，分区 Leader 切换，ISR 缩至 2                           |
| 仅 1 个 Controller 进程故障                  | 2 / 3                                     | 3 / 3                    | 仲裁选举新 Leader，元数据可用，Broker 不受影响               |
| 2 台主机故障                                 | 1 / 3，失去多数派                         | 1 / 3                    | 控制面不可用，无法创建 Topic/选主；数据面也不满足 `min.insync.replicas=2`，生产不可用 |
| 单节点数据盘损坏                             | 2 / 3（若同盘则本地 Controller 同时丢失） | 2 / 3                    | 剩余副本继续服务；按 9.3 节恢复本地 Controller 与 Broker     |

关键结论：

- **Controller 3 节点容忍 1 个 Controller 故障；2 个投票者不具备容错能力**，因此初始化时必须完成 3 个 Controller 入仲裁后再接入业务。
- **Broker 3 节点、副本因子 3、`min.insync.replicas=2` 容忍 1 个 Broker 故障**；如果 `min.insync.replicas` 被降为 1，则可能发生已确认消息丢失，不推荐。
- 由于 Controller 与 Broker 同机部署，**主机级维护必须逐台进行**：等待上一台恢复健康（ISR 3、Voter 3、URP 0）后再操作下一台。
- 该架构解决的是单机/单盘故障下的连续性，不等同于备份；误删 Topic、误删数据、机房级灾难仍需第 9 章的备份与跨集群容灾。

### 1.6 部署原则

- 目录职责清晰：配置在 `/opt/kafka/config`（属主 root:root，目录 0700、配置文件 0600），二进制在 `/opt/kafka` 下只读使用，数据在 `/data/kafka/{controller,broker}`，日志在 `/data/kafka/logs/{controller,broker}`。
- 所有进程以 `root` 运行（按要求不创建 `kafka` 用户）；systemd 开启 `ProtectSystem=strict` 等基础沙箱，并按第 10 章收紧 root 运行边界。
- 所有格式化、扩容、缩容、滚动重启操作必须有检查点，禁止跳过健康检查直接操作下一台。
- 任何清理数据目录的操作都必须先确认目录、确认进程已停止、确认备份与集群 ID；生产环境禁止使用通配符批量删除数据目录。
- 变更前备份 `/opt/kafka/config`、systemd 单元、`/root/kafka-cluster-id`、当前 Controller 的 `directory.id` 列表。

---

## 2. 部署前准备（三台节点均执行，另有说明除外）

以下命令均以 `root` 执行。

### 2.1 资源与容量建议

用户未提供硬件规格，以下为 3 节点生产基线建议，按实际吞吐与保留期核算，不作为强制配置：

| 资源     | 建议基线                        | 说明                                                         |
| -------- | ------------------------------- | ------------------------------------------------------------ |
| CPU      | 16 vCPU / 节点                  | Controller 与 Broker 共享；高吞吐按压测结果增加              |
| 内存     | 64 GB / 节点                    | Controller 堆 2 GB + Broker 堆 8 GB，其余留给操作系统 Page Cache |
| 数据盘   | NVMe SSD，单节点可用容量 ≥ 4 TB | 独立挂载 `/data`；容量按本节下方公式核算                     |
| 网络     | 10 GbE，节点间 RTT < 1 ms       | 1 GbE 仅适用于低吞吐场景；Controller 元数据对延迟敏感        |
| 系统盘   | 200 GB                          | 存放 OS、`/opt/kafka`、`/var/log/journal`（journald 上限内），与数据盘分离 |
| 文件系统 | XFS                             | 挂载选项建议 `noatime`；禁止使用 NFS/CIFS 存放 Kafka 数据    |
| 日志空间 | 约 5 GB / 节点                  | `/data/kafka/logs` 存放运行日志与 GC 日志，已通过滚动策略封顶（见 8.6 节），在数据容量外预留即可 |

**磁盘容量核算公式：**

```
单副本日增量 = 原始日写入量 × (1 - 压缩率)
集群逻辑保留量 = Σ(各 Topic 单副本日增量 × 该 Topic 保留天数)
集群物理占用 = 集群逻辑保留量 × 副本因子 × 1.25（段、索引、元数据与清理滞后开销）
单节点数据量 = 集群物理占用 ÷ 3
单节点裸盘容量 ≥ 单节点数据量 ÷ 0.70（预留 30% 给副本重建、清理滞后和增长）
```

示例：压缩后单副本日增 300 GB、保留 7 天、副本因子 3：

```
300 GB/天 × 7 天 × 3 × 1.25 = 7.875 TB（集群物理占用）
7.875 TB ÷ 3 = 2.625 TB（单节点数据量）
2.625 TB ÷ 0.70 ≈ 3.75 TB（单节点裸盘容量下限，建议 ≥ 4 TB）
```

> 副本因子 3 意味着每写入 1 字节原始数据，集群磁盘要承受约 3 份副本写入（外加消费者读取、副本追赶与清理）。容量和 IOPS 都要按 3 倍写入放大评估。

### 2.2 部署前检查清单

| 检查项    | 命令                                     | 期望结果                            |
| --------- | ---------------------------------------- | ----------------------------------- |
| 系统版本  | `cat /etc/rocky-release`                 | Rocky Linux 9.9                     |
| 内核/架构 | `uname -r; uname -m`                     | x86_64，内核为 Rocky 9.9 自带版本   |
| CPU       | `lscpu`                                  | 核数、型号符合规划                  |
| 内存      | `free -h`                                | 满足规划，留有 Page Cache 空间      |
| 数据盘    | `lsblk -f; df -hT`                       | `/data` 为独立 XFS 挂载点，容量充足 |
| IP        | `ip -br addr`                            | 分别为 10.2.1.137 / 138 / 139       |
| 主机名    | `hostnamectl`                            | kafka01 / kafka02 / kafka03         |
| 时间      | `timedatectl; chronyc tracking`          | NTP 已同步，三节点时间差在毫秒级    |
| 防火墙    | `systemctl status firewalld`             | active                              |
| SELinux   | `getenforce`                             | Enforcing（不要关闭）               |
| 端口占用  | `ss -lntp \| grep -E ':(9092\|9093)\\b'` | 安装前无输出                        |

### 2.3 数据盘准备

如果企业云平台/虚拟化平台已经挂载并格式化 `/data`，直接检查即可：

```bash
findmnt /data
df -hT /data
```

如果 `/data` 尚未挂载，需要对**确认无数据的新盘**进行分区/文件系统创建。以下以 `/dev/sdb` 为例，**执行前必须用 `lsblk -f` 核对实际设备名，禁止照抄设备名**：

```bash
# 警告：以下 mkfs 会格式化 /dev/sdb。只有在确认该盘无数据、且 /data 尚未挂载时才能执行。
lsblk -f /dev/sdb

# 整盘创建 XFS 文件系统；如使用 LVM/RAID，请按企业存储规范调整
mkfs.xfs -L kafkadata /dev/sdb

mkdir -p /data
UUID=$(blkid -s UUID -o value /dev/sdb)
echo "UUID=${UUID} /data xfs defaults,noatime 0 0" >> /etc/fstab
mount -a
findmnt /data
df -hT /data
```

说明：

- `/etc/fstab` 使用 `defaults,noatime`，**不要加 `nofail`**。数据盘缺失时宁可启动失败，也不要让 Kafka 把数据写到根分区。
- 如果数据盘已经分区（如 `/dev/sdb1`）或使用 LVM，请将设备替换为实际分区/LV。
- 不建议使用带 `discard` 的在线 TRIM 选项，除非存储团队确认其对延迟无影响。
- 建议将 Controller 元数据目录与 Broker 数据目录放在同一块独立数据盘上（本方案默认）；如果对可用性要求更高，可将 Controller 元数据放到独立的小容量 NVMe/逻辑卷，避免 Broker 日志 I/O 影响元数据写入，同时让两者不共享同一块盘的故障域。

### 2.4 主机名与 hosts 解析

每台主机只设置自己的主机名：

```bash
# kafka01 执行
hostnamectl set-hostname kafka01
# kafka02 执行
hostnamectl set-hostname kafka02
# kafka03 执行
hostnamectl set-hostname kafka03
```

三台主机的 `/etc/hosts` 均追加：

```bash
cat >> /etc/hosts <<'EOF'
10.2.1.137 kafka01
10.2.1.138 kafka02
10.2.1.139 kafka03
EOF

getent hosts kafka01 kafka02 kafka03
hostname -f
```

> 若企业已有内部 DNS，可在 DNS 中为三台主机建立 A 记录并保持 `/etc/hosts` 一致；无论使用 DNS 还是 hosts，三节点必须解析到相同地址。

### 2.5 时区与时间同步

```bash
timedatectl set-timezone Asia/Shanghai
timedatectl set-ntp true

dnf install -y chrony
systemctl enable --now chronyd
chronyc tracking
chronyc sources -v
```

正式环境建议将 `chrony.conf` 指向企业内部 NTP Server；三节点时间偏差会影响日志排查、证书校验和基于时间的指标。

### 2.6 基础软件与 OpenJDK 17

```bash
dnf install -y java-17-openjdk-devel chrony firewalld curl tar gzip gnupg2 nmap-ncat

java -version
readlink -f /usr/bin/java
ls -ld /usr/lib/jvm/java-17-openjdk
```

期望 `java -version` 输出 `openjdk version "17.x.x"`。如果主机安装了多个 JDK，使用 `alternatives --config java` 选择 17，并确认 `/usr/lib/jvm/java-17-openjdk` 存在。

> Kafka 4.4 的 Broker、Connect 和命令行工具要求 Java 17 及以上；本方案按用户要求固定使用 OpenJDK 17。不要混用 Java 11 或 Java 8 运行 Kafka 服务端。

### 2.7 内核参数与资源限制

```bash
cat >/etc/sysctl.d/99-kafka.conf <<'EOF'
vm.swappiness = 1
net.core.somaxconn = 4096
net.ipv4.tcp_max_syn_backlog = 4096
net.core.netdev_max_backlog = 16384
EOF
sysctl --system

cat >/etc/security/limits.d/99-kafka.conf <<'EOF'
kafka soft nofile 100000
kafka hard nofile 100000
kafka soft nproc 65536
kafka hard nproc 65536
EOF
```

说明：

- `vm.swappiness=1` 降低换出倾向；如果企业规范要求完全禁用 swap，请确保内存余量充足后再执行，避免 OOM 时无缓冲。
- systemd 单元中还会显式设置 `LimitNOFILE=100000` 与 `LimitNPROC=65536`，不依赖交互式登录的 PAM limits。
- 不建议修改 THP（透明大页）等参数除非有明确压测结论；如要做延迟优化，另行评估并记录变更。

### 2.8 防火墙与 SELinux

```bash
systemctl enable --now firewalld

# Broker 客户端/复制端口：先只放行 Kafka 所在网段，按需追加应用网段
firewall-cmd --permanent --add-rich-rule='rule family="ipv4" source address="10.2.1.0/24" port port="9092" protocol="tcp" accept'

# Controller 端口：仅允许三台 Kafka 节点
for ip in 10.2.1.137 10.2.1.138 10.2.1.139; do
  firewall-cmd --permanent --add-rich-rule="rule family=\"ipv4\" source address=\"${ip}/32\" port port=\"9093\" protocol=\"tcp\" accept"
done

firewall-cmd --reload
firewall-cmd --list-rich-rules
```

- 9092 的 `10.2.1.0/24` 只是示例，**上线前必须收紧为实际应用服务器网段**；若应用不在 10.2.1.0/24，请追加对应网段，不要直接放开 `0.0.0.0/0`。
- 9093 不应暴露给应用网段；`kafka-metadata-quorum.sh`、`kafka-features.sh` 等管理命令在 Kafka 节点本机执行即可。
- SELinux 保持 `Enforcing`。本方案的 systemd 单元通常运行在 `unconfined_service_t` 域，不需要为自定义端口额外打策略标签；如遇启动失败，使用 `ausearch -m avc -ts recent` 查看拒绝记录并制定本地策略，不要执行 `setenforce 0`。
- 如果企业使用非 firewalld 的统一安全设备/云安全组，请按同样端口范围配置并保留本机防火墙作为第二道防线。

---

## 3. 安装 Kafka 4.4.0

### 3.1 运行身份确认（root 部署）

本方案按要求**直接以 `root` 部署并运行 Kafka，不创建 `kafka` 用户和用户组**；后续所有安装、格式化、启停与运维命令均以 `root` 执行。全部 Kafka 目录属主为 `root:root`，配置与证书等敏感文件按最小权限收紧（目录 0700、文件 0600）。

```bash
# 确认当前为 root；期望输出 0
id -u
whoami

# umask 保持默认 0022 即可，避免安装后目录/文件出现组或其他人可写
umask

# 若历史环境已存在 kafka 用户/组，本方案不再使用，保持闲置即可
getent passwd kafka || echo "OK: 无 kafka 用户，按 root 方案部署"
```

### 3.2 下载、校验与解压

三台节点均执行。建议使用内网制品库或跳板机预先下载后分发；以下为从 Apache 官方归档站下载的命令：

```bash
install -d -o root -g root -m 0755 /opt/packages
cd /opt/packages

curl -fLO https://archive.apache.org/dist/kafka/4.4.0/kafka_2.13-4.4.0.tgz
curl -fLO https://archive.apache.org/dist/kafka/4.4.0/kafka_2.13-4.4.0.tgz.sha512
curl -fLO https://archive.apache.org/dist/kafka/4.4.0/kafka_2.13-4.4.0.tgz.asc
curl -fLO https://downloads.apache.org/kafka/KEYS

# 校验 SHA-512（Apache 发布的 .sha512 是“文件名: 大写分组哈希”格式，这里转换为 sha512sum 输出格式比较）
EXPECTED=$(awk -F': ' '/kafka_2.13-4.4.0.tgz/{print $2}' kafka_2.13-4.4.0.tgz.sha512 | tr -d ' \r\n' | tr 'A-F' 'a-f')
ACTUAL=$(sha512sum kafka_2.13-4.4.0.tgz | awk '{print $1}')
[ -n "$EXPECTED" ] && [ "$EXPECTED" = "$ACTUAL" ] && echo "SHA-512 OK" || { echo "SHA-512 FAILED"; false; }

# 校验 GPG 签名（发布者签名，KEYS 来自 Apache Kafka 官方）
gpg --import KEYS
gpg --verify kafka_2.13-4.4.0.tgz.asc kafka_2.13-4.4.0.tgz

ls -lh kafka_2.13-4.4.0.tgz
```

只有 **SHA-512 OK** 且 GPG 输出 **Good signature** 才继续。若企业网络无法直连 archive.apache.org，可由制品库同步相同文件后在本地执行同样的校验。

解压并建立 `/opt/kafka` 软链：

```bash
# 仅首次安装：只有 /opt/kafka-4.4.0 不存在时才解压，避免重复执行把目录嵌套
if [ ! -e /opt/kafka-4.4.0 ]; then
  tar -xzf /opt/packages/kafka_2.13-4.4.0.tgz -C /opt
  mv /opt/kafka_2.13-4.4.0 /opt/kafka-4.4.0
else
  echo "INFO: /opt/kafka-4.4.0 已存在，跳过解压，请人工确认该目录为受控的 4.4.0 安装目录"
fi

ln -sfn /opt/kafka-4.4.0 /opt/kafka

chown -R root:root /opt/kafka-4.4.0
chmod -R u+rwX,go+rX,go-w /opt/kafka-4.4.0

ls -l /opt/kafka
/opt/kafka/bin/kafka-topics.sh --version
```

期望版本输出为 `4.4.0`（具体输出格式以命令实际为准）。`/opt/kafka` 归 `root:root` 所有，所有配置修改都在 `/opt/kafka/config` 下由 root 进行。

### 3.3 创建配置、数据与日志目录

```bash
# 配置目录：仅 root 可访问（目录 0700，后续配置文件设为 0600）
install -d -o root -g root -m 0700 /opt/kafka/config

# 数据目录：位于独立数据盘 /data 下
install -d -o root -g root -m 0755 /data/kafka
install -d -o root -g root -m 0750 /data/kafka/controller /data/kafka/broker

# 日志目录：与数据同盘，独立 logs 子目录，避免写入版本安装目录
install -d -o root -g root -m 0750 /data/kafka/logs /data/kafka/logs/controller /data/kafka/logs/broker

ls -ld /opt/kafka /opt/kafka/config /data/kafka /data/kafka/controller /data/kafka/broker /data/kafka/logs /data/kafka/logs/controller /data/kafka/logs/broker
df -hT /data
```

目录与进程对应关系：

| 目录                              | 属主              | 内容                                             | 写入进程           |
| --------------------------------- | ----------------- | ------------------------------------------------ | ------------------ |
| `/opt/kafka` → `/opt/kafka-4.4.0` | root:root         | 二进制、libs、默认脚本                           | 无（只读）         |
| `/opt/kafka/config`               | root:root（0700） | `controller.properties`、`broker.properties`     | 仅 root 运维修改   |
| `/data/kafka/controller`          | root:root（0750） | KRaft 元数据日志、`meta.properties`              | Controller（root） |
| `/data/kafka/broker`              | root:root（0750） | 分区日志、`meta.properties`                      | Broker（root）     |
| `/data/kafka/logs/controller`     | root:root（0750） | Controller 运行日志、GC 日志（滚动封顶，见 8.6） | Controller（root） |
| `/data/kafka/logs/broker`         | root:root（0750） | Broker 运行日志、GC 日志（滚动封顶，见 8.6）     | Broker（root）     |

---

## 4. 配置文件

### 4.1 配置文件总览

每台节点需要两个文件：

- `/opt/kafka/config/controller.properties`：本机 Controller 进程配置。
- `/opt/kafka/config/broker.properties`：本机 Broker 进程配置。

三台主机的差异仅在 `node.id` 和本机监听 IP；`controller.quorum.bootstrap.servers` 三台完全一致，且必须包含全部 3 个 Controller 地址。**任何配置文件中都不要出现 `controller.quorum.voters`。**

| 主机    | `controller.properties` 差异                       | `broker.properties` 差异                             |
| ------- | -------------------------------------------------- | ---------------------------------------------------- |
| kafka01 | `node.id=101`，监听 `CONTROLLER://10.2.1.137:9093` | `node.id=1`，监听/通告 `PLAINTEXT://10.2.1.137:9092` |
| kafka02 | `node.id=102`，监听 `CONTROLLER://10.2.1.138:9093` | `node.id=2`，监听/通告 `PLAINTEXT://10.2.1.138:9092` |
| kafka03 | `node.id=103`，监听 `CONTROLLER://10.2.1.139:9093` | `node.id=3`，监听/通告 `PLAINTEXT://10.2.1.139:9092` |

### 4.2 Controller 配置

在 **kafka01** 上创建 `/opt/kafka/config/controller.properties`：

```bash
cat >/opt/kafka/config/controller.properties <<'EOF'
# ============================================================
# Kafka 4.4.0 KRaft Controller - kafka01 (10.2.1.137)
# 动态仲裁：只使用 controller.quorum.bootstrap.servers
# 不设置静态 voter 列表
# ============================================================

process.roles=controller
node.id=101

# Controller 监听：绑定本机业务 IP，避免 0.0.0.0 作为通告地址
controller.listener.names=CONTROLLER
listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT
listeners=CONTROLLER://10.2.1.137:9093

# 动态仲裁引导地址：全部 Controller，三台节点保持一致
controller.quorum.bootstrap.servers=10.2.1.137:9093,10.2.1.138:9093,10.2.1.139:9093

# 元数据日志目录（与 Broker 数据目录严格分离）
log.dirs=/data/kafka/controller
metadata.log.dir=/data/kafka/controller
EOF
```

在 **kafka02** 上创建 `/opt/kafka/config/controller.properties`，在 kafka01 模板基础上只需把以下两处改为：

```
node.id=102
listeners=CONTROLLER://10.2.1.138:9093
```

在 **kafka03** 上创建 `/opt/kafka/config/controller.properties`，在 kafka01 模板基础上只需把以下两处改为：

```
node.id=103
listeners=CONTROLLER://10.2.1.139:9093
```

> `controller.quorum.bootstrap.servers` 在 kafka02/kafka03 上**不要改成本机地址**，仍然是三个 Controller 的完整列表。不要把整个文件中所有 `10.2.1.137` 全局替换，否则会破坏引导列表。

Controller 配置要点：

| 配置项                                | 值                           | 说明                                                         |
| ------------------------------------- | ---------------------------- | ------------------------------------------------------------ |
| `process.roles`                       | `controller`                 | 仅控制面，不承载业务分区                                     |
| `node.id`                             | 101 / 102 / 103              | 全局唯一                                                     |
| `controller.listener.names`           | `CONTROLLER`                 | 必须与 `listeners` 前缀和 `add-controller` 时使用的 listener 名一致 |
| `listeners`                           | `CONTROLLER://<本机IP>:9093` | 仅 Controller 端口                                           |
| `controller.quorum.bootstrap.servers` | 三个 Controller 地址         | 动态仲裁发现入口，不是 voter 列表                            |
| `log.dirs` / `metadata.log.dir`       | `/data/kafka/controller`     | 两者可相同；Controller 只会写入元数据日志                    |
| `controller.quorum.voters`            | **禁止配置**                 | 配置后会变成静态仲裁，`add-controller/remove-controller` 不可用 |

### 4.3 Broker 配置

在 **kafka01** 上创建 `/opt/kafka/config/broker.properties`：

```bash
cat >/opt/kafka/config/broker.properties <<'EOF'
# ============================================================
# Kafka 4.4.0 Broker - kafka01 (10.2.1.137)
# ============================================================

process.roles=broker
node.id=1

# 客户端与 Broker 间复制共用 PLAINTEXT 监听
listeners=PLAINTEXT://10.2.1.137:9092
advertised.listeners=PLAINTEXT://10.2.1.137:9092
listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT
inter.broker.listener.name=PLAINTEXT

# 与 Controller 通信：动态仲裁引导地址，所有节点一致
controller.listener.names=CONTROLLER
controller.quorum.bootstrap.servers=10.2.1.137:9093,10.2.1.138:9093,10.2.1.139:9093

# 分区日志目录
log.dirs=/data/kafka/broker

# 线程基线（16 vCPU 建议起始值，压测后调整）
num.network.threads=8
num.io.threads=8
num.replica.fetchers=4
num.recovery.threads.per.data.dir=2

# Topic 与复制默认值（生产必须 RF=3、minISR=2、acks=all）
num.partitions=3
default.replication.factor=3
min.insync.replicas=2
unclean.leader.election.enable=false
auto.create.topics.enable=false

# 内部主题副本与 ISR
offsets.topic.replication.factor=3
transaction.state.log.replication.factor=3
transaction.state.log.min.isr=2
share.coordinator.state.topic.replication.factor=3
share.coordinator.state.topic.min.isr=2

# 默认保留 7 天；实际保留期按 Topic 单独设置
log.retention.hours=168
EOF
```

在 **kafka02** 上创建 `/opt/kafka/config/broker.properties`，把以下三处改为：

```
node.id=2
listeners=PLAINTEXT://10.2.1.138:9092
advertised.listeners=PLAINTEXT://10.2.1.138:9092
```

在 **kafka03** 上创建 `/opt/kafka/config/broker.properties`，把以下三处改为：

```
node.id=3
listeners=PLAINTEXT://10.2.1.139:9092
advertised.listeners=PLAINTEXT://10.2.1.139:9092
```

Broker 配置要点：

| 配置项                                               | 值                          | 说明                                                         |
| ---------------------------------------------------- | --------------------------- | ------------------------------------------------------------ |
| `process.roles`                                      | `broker`                    | 仅数据面；按 4.4 官方建议不与 Controller 合并为同一进程      |
| `node.id`                                            | 1 / 2 / 3                   | 与 Controller 的 101/102/103 不冲突                          |
| `listeners`                                          | `PLAINTEXT://<本机IP>:9092` | 绑定本机业务 IP                                              |
| `advertised.listeners`                               | 与 `listeners` 相同         | 客户端和 Broker 通过该地址访问；后续换 DNS 名或加 TLS 时同步修改 |
| `inter.broker.listener.name`                         | `PLAINTEXT`                 | Broker 间复制使用 9092 监听                                  |
| `controller.listener.names`                          | `CONTROLLER`                | 必须与 Controller 的 listener 名一致                         |
| `controller.quorum.bootstrap.servers`                | 三个 Controller 地址        | 所有 Broker 都必须配置                                       |
| `log.dirs`                                           | `/data/kafka/broker`        | 与 Controller 数据目录分离                                   |
| `auto.create.topics.enable`                          | `false`                     | 生产关闭自动建 Topic，防止拼写错误产生垃圾 Topic；业务需先建 Topic |
| `default.replication.factor` / `min.insync.replicas` | 3 / 2                       | 配合客户端 `acks=all` 才能保证单 Broker 故障不丢已确认消息   |
| `unclean.leader.election.enable`                     | `false`                     | 禁止非同步副本当选 Leader，优先一致性                        |
| `offsets.topic.replication.factor` 等内部主题        | 3 / 2                       | 避免内部主题副本不足导致消费组/事务不可用                    |
| `share.coordinator.state.topic.*`                    | 3 / 2                       | 4.2+ 引入的 Share Groups 内部主题默认值，三 Broker 集群应显式设为 3/2 |
| `log.retention.hours`                                | 168                         | 仅作为 Broker 默认值；每个业务 Topic 必须显式设置保留期      |

> 不要设置 `log.flush.interval.messages=1` 之类的强制刷盘参数。Kafka 的持久性依靠多副本 + `acks=all` + `min.insync.replicas=2` 保证；每条消息 fsync 会严重降低吞吐，且不能替代副本。

### 4.4 配置权限与静态检查

在三台节点上分别执行：

```bash
chown root:root /opt/kafka/config/controller.properties /opt/kafka/config/broker.properties
chmod 0600 /opt/kafka/config/controller.properties /opt/kafka/config/broker.properties
chmod 0700 /opt/kafka/config

# 检查 node.id：kafka01 应看到 controller=101、broker=1
grep -H '^node.id=' /opt/kafka/config/*.properties

# 检查没有静态 voter 配置；期望输出“OK”
grep -RE '^[[:space:]]*controller\.quorum\.voters[[:space:]]*=' /opt/kafka/config/*.properties \
  && echo "ERROR: 发现静态 voters 配置" || echo "OK: 未配置静态 voters"

# 检查 bootstrap 列表完整且一致
grep -H '^controller.quorum.bootstrap.servers=' /opt/kafka/config/*.properties

# 检查数据目录当前为空（全新安装）
ls -la /data/kafka/controller /data/kafka/broker
```

`node.id` 对照检查：

| 主机    | `grep '^node.id=' /opt/kafka/config/*.properties` 期望输出   |
| ------- | ------------------------------------------------------------ |
| kafka01 | `/opt/kafka/config/broker.properties:node.id=1`；`/opt/kafka/config/controller.properties:node.id=101` |
| kafka02 | `/opt/kafka/config/broker.properties:node.id=2`；`/opt/kafka/config/controller.properties:node.id=102` |
| kafka03 | `/opt/kafka/config/broker.properties:node.id=3`；`/opt/kafka/config/controller.properties:node.id=103` |

---

## 5. systemd 服务配置

### 5.1 设计说明

- 两个独立服务：`kafka-controller.service`（Controller 进程）与 `kafka-broker.service`（Broker 进程）。
- `ExecStart` 直接执行官方启动脚本；该脚本最终 `exec java`，因此 Java 进程就是 systemd 的主进程，SIGTERM 会直接送达 Kafka。
- **不配置 `ExecStop`**：不使用 `kafka-server-stop.sh`，避免同机两个进程被一起误杀。systemd 默认向主 PID 发送 SIGTERM，Kafka 会执行优雅关闭。
- `LOG_DIR` 分别指向 `/data/kafka/logs/controller` 和 `/data/kafka/logs/broker`，使 `server.log`、GC 日志等按进程隔离；不放在 `/opt/kafka` 下，避免升级切换软链后日志分散在不同版本目录，也避免向只读的二进制/配置目录写入。
- 显式设置 `KAFKA_GC_LOG_OPTS`：Kafka 启动脚本默认 `-loggc` 会生成 `filecount=10 × filesize=100M`（单进程约 1 GB）的 GC 日志，这里收紧为 `filecount=5 × filesize=50M`（单进程约 250 MB）；Kafka 自身日志由 `config/log4j2.yaml` 按小时滚动并默认保留有限个文件，容量说明见 8.6 节。
- `KAFKA_HEAP_OPTS` 固定堆大小，避免运行期扩缩堆造成停顿：Controller 2 GB，Broker 8 GB（按主机内存调整）。
- `ProtectSystem=strict` + `ReadWritePaths`：`/opt/kafka`（含 `/opt/kafka/config`）、`/usr`、`/etc` 等系统路径对进程只读；仅开放各自的数据与日志目录写权限。
- `RequiresMountsFor=/data/kafka`：数据盘未挂载时服务不启动，避免数据落到根分区。
- Broker 单元通过 `Wants=kafka-controller.service` 与 `After=kafka-controller.service` 保证开机时先启动本机 Controller、停止时先停 Broker。
- 单元显式声明 `User=root`、`Group=root`：按要求不使用独立运行用户；依靠 `ProtectSystem=strict`、`ProtectHome=true`、`PrivateTmp=true`、`NoNewPrivileges=true`、`ReadWritePaths` 等沙箱项限制进程可写范围（仅本机数据与日志目录），无需额外 capability。
- `LimitNOFILE=100000`、`LimitNPROC=65536` 满足 Kafka 文件描述符与线程需求。

### 5.2 Controller 单元文件

在三台节点上创建 `/etc/systemd/system/kafka-controller.service`：

```bash
cat >/etc/systemd/system/kafka-controller.service <<'EOF'
[Unit]
Description=Apache Kafka 4.4.0 KRaft Controller
Documentation=https://kafka.apache.org/44/operations/kraft/
Wants=network-online.target
After=network-online.target
RequiresMountsFor=/data/kafka
StartLimitIntervalSec=300
StartLimitBurst=5

[Service]
Type=simple
User=root
Group=root
Environment="JAVA_HOME=/usr/lib/jvm/java-17-openjdk"
Environment="LOG_DIR=/data/kafka/logs/controller"
Environment="KAFKA_HEAP_OPTS=-Xms2G -Xmx2G"
Environment="KAFKA_GC_LOG_OPTS=-Xlog:gc*:file=/data/kafka/logs/controller/gc.log:time,tags:filecount=5,filesize=50M"

ExecStart=/opt/kafka/bin/kafka-server-start.sh /opt/kafka/config/controller.properties

# 不配置 ExecStop：由 systemd 直接向 Java 主进程发送 SIGTERM，执行 Kafka 优雅关闭
KillMode=mixed
KillSignal=SIGTERM
TimeoutStopSec=180
Restart=on-failure
RestartSec=10
SuccessExitStatus=143

LimitNOFILE=100000
LimitNPROC=65536

StandardOutput=journal
StandardError=journal
SyslogIdentifier=kafka-controller

NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
RestrictSUIDSGID=true
LockPersonality=true
ReadWritePaths=/data/kafka/controller /data/kafka/logs/controller

[Install]
WantedBy=multi-user.target
EOF
```

### 5.3 Broker 单元文件

在三台节点上创建 `/etc/systemd/system/kafka-broker.service`：

```bash
cat >/etc/systemd/system/kafka-broker.service <<'EOF'
[Unit]
Description=Apache Kafka 4.4.0 Broker
Documentation=https://kafka.apache.org/44/operations/kraft/
Wants=network-online.target kafka-controller.service
After=network-online.target kafka-controller.service
RequiresMountsFor=/data/kafka
StartLimitIntervalSec=300
StartLimitBurst=5

[Service]
Type=simple
User=root
Group=root
Environment="JAVA_HOME=/usr/lib/jvm/java-17-openjdk"
Environment="LOG_DIR=/data/kafka/logs/broker"
Environment="KAFKA_HEAP_OPTS=-Xms8G -Xmx8G"
Environment="KAFKA_GC_LOG_OPTS=-Xlog:gc*:file=/data/kafka/logs/broker/gc.log:time,tags:filecount=5,filesize=50M"

ExecStart=/opt/kafka/bin/kafka-server-start.sh /opt/kafka/config/broker.properties

# 不配置 ExecStop：由 systemd 直接向 Java 主进程发送 SIGTERM，执行 Kafka 优雅关闭
KillMode=mixed
KillSignal=SIGTERM
TimeoutStopSec=180
Restart=on-failure
RestartSec=10
SuccessExitStatus=143

LimitNOFILE=100000
LimitNPROC=65536

StandardOutput=journal
StandardError=journal
SyslogIdentifier=kafka-broker

NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
RestrictSUIDSGID=true
LockPersonality=true
ReadWritePaths=/data/kafka/broker /data/kafka/logs/broker

[Install]
WantedBy=multi-user.target
EOF
```

> Broker 的 `Wants/After=kafka-controller.service` 表示“启动 Broker 时拉起本机 Controller，并保证 Controller 先启动”；Controller 不依赖 Broker，即使本机 Broker 停机或故障，Controller 仍可参与三节点仲裁。

### 5.4 重载与单元校验

```bash
systemctl daemon-reload
systemd-analyze verify /etc/systemd/system/kafka-controller.service /etc/systemd/system/kafka-broker.service
systemctl cat kafka-controller.service kafka-broker.service
```

`systemd-analyze verify` 如仅有关于单元未启用、路径不存在等提示需逐条确认；正常应无语法错误。**此时只安装和校验单元，不要启动服务；启动顺序在第 6 章按步骤执行。**

### 5.5 启停与日志查看

```bash
systemctl status kafka-controller --no-pager
systemctl status kafka-broker --no-pager
journalctl -u kafka-controller -n 100 --no-pager
journalctl -u kafka-broker -n 100 --no-pager

systemctl stop kafka-broker
systemctl stop kafka-controller

systemctl start kafka-controller
systemctl start kafka-broker
```

**禁止事项：**

- 不要执行不带参数的 `/opt/kafka/bin/kafka-server-stop.sh`，它会停止本机所有 Kafka 进程。
- 不要用 `kill -9` 代替正常停止；仅当服务超过 `TimeoutStopSec` 仍未退出且已确认数据安全风险可控时，才允许人工干预并记录。
- 修改 unit 文件后必须 `systemctl daemon-reload`；仅修改 Kafka 配置文件时不需要 `daemon-reload`，重启对应服务即可。

---

## 6. 动态仲裁集群初始化

本章是整个部署最关键的部分，严格按顺序执行。**在 3 个 Controller 全部加入仲裁且 `kraft.version=1` 之前，不要启动 Broker，更不要导入业务流量。**

### 6.1 生成并保存 Cluster ID（仅 kafka01）

```bash
/opt/kafka/bin/kafka-storage.sh random-uuid | tee /root/kafka-cluster-id
chmod 600 /root/kafka-cluster-id
cat /root/kafka-cluster-id
```

将 `/root/kafka-cluster-id` 分发到 kafka02、kafka03（或由运维人员通过堡垒机/配置管理工具下发，或手工创建内容相同的文件；若禁止 root SSH 登录，则不要直接使用下面的 `scp`）：

```bash
scp /root/kafka-cluster-id root@kafka02:/root/kafka-cluster-id
scp /root/kafka-cluster-id root@kafka03:/root/kafka-cluster-id
```

> 6 个存储目录格式化时必须使用**完全相同**的 Cluster ID。Cluster ID 同时记录到 CMDB 和配置备份中；它也会写入各数据目录的 `meta.properties` 中，但恢复时不能只依赖故障盘上的文件。

### 6.2 引导第一个 Controller（kafka01，单投票者动态仲裁）

在 **kafka01** 执行：

```bash
export CLUSTER_ID="$(cat /root/kafka-cluster-id)"
echo "$CLUSTER_ID"

/opt/kafka/bin/kafka-storage.sh format \
  --cluster-id "$CLUSTER_ID" \
  --standalone \
  --config /opt/kafka/config/controller.properties
```

`--standalone` 的作用（官方 KRaft 文档）：

1. 在 `metadata.log.dir` 生成 `meta.properties`，其中包含随机生成的 `directory.id`；
2. 生成初始元数据快照，写入 `KRaftVersionRecord` 与只包含当前 Controller 的 `VotersRecord`，使该节点成为动态仲裁的唯一初始投票者。

格式化成功输出应包含 Cluster ID、`node.id: 101`、metadata directory 等信息。确认 `/data/kafka/controller/meta.properties` 已生成：

```bash
cat /data/kafka/controller/meta.properties
```

启动并设为开机自启：

```bash
systemctl enable --now kafka-controller
systemctl status kafka-controller --no-pager
```

等待日志出现 Controller 启动完成、监听 9093、成为 Leader 的信息；可用以下命令确认端口与进程：

```bash
ss -lntp | grep ':9093'
journalctl -u kafka-controller -n 100 --no-pager
```

验证仲裁状态与动态仲裁版本：

```bash
/opt/kafka/bin/kafka-metadata-quorum.sh \
  --bootstrap-controller 10.2.1.137:9093 describe --status

/opt/kafka/bin/kafka-features.sh \
  --bootstrap-controller 10.2.1.137:9093 describe
```

**进入下一步前必须满足：**

- `kafka-metadata-quorum.sh describe --status`：`LeaderId` 为 `101`，`CurrentVoters` 中只有 `101`，`MaxFollowerLag` 为 `0`。
- `kafka-features.sh describe`：`Feature: kraft.version` 的 `FinalizedVersionLevel` 为 **`1`**。若为 `0` 或缺失，说明格式化不是动态仲裁，必须停止并检查 `--standalone` 参数、配置中是否残留静态 voter 列表以及数据目录是否为空；不要在错误基础上继续。

> 此时只有 1 个投票者，控制面没有容错能力，且 Broker 尚未启动，属于初始化窗口。应尽快完成 6.3、6.4，把 3 个 Controller 全部加入仲裁。

### 6.3 格式化并加入第二个 Controller（kafka02）

在 **kafka02** 执行：

```bash
export CLUSTER_ID="$(cat /root/kafka-cluster-id)"
echo "$CLUSTER_ID"

/opt/kafka/bin/kafka-storage.sh format \
  --cluster-id "$CLUSTER_ID" \
  --config /opt/kafka/config/controller.properties \
  --no-initial-controllers

systemctl enable --now kafka-controller
systemctl status kafka-controller --no-pager
```

`--no-initial-controllers` 用于**在已有动态仲裁集群中加入新 Controller**：只初始化本地存储和 `meta.properties`，不创建新的投票者集合。启动后，kafka02 作为非投票观察者从现有仲裁复制元数据。

在 **kafka01 或 kafka02** 观察复制进度：

```bash
/opt/kafka/bin/kafka-metadata-quorum.sh \
  --bootstrap-controller 10.2.1.137:9093 describe --replication
```

等待 `102` 出现在复制状态中，且 `Lag` 降为 `0`（日志追平活跃 Leader）。

然后回到 **kafka02** 执行加入操作：

```bash
/opt/kafka/bin/kafka-metadata-quorum.sh \
  --command-config /opt/kafka/config/controller.properties \
  --bootstrap-controller 10.2.1.137:9093 \
  add-controller
```

期望输出类似：

```
Added controller 102 with directory id <DIRECTORY_ID> and endpoints: CONTROLLER://10.2.1.138:9093
```

说明：

- `add-controller` 的 `--command-config` 必须是**待加入 Controller 自己的配置文件**。工具会从该文件读取 `node.id=102`、`metadata.log.dir`，再从本地 `meta.properties` 读取 `directory.id`，并从 `listeners` 推导 Controller 对外端点。
- 该文件中的 `controller.quorum.bootstrap.servers` 必须至少包含一个当前已在仲裁中的 Controller；本方案包含全部 3 个。
- 如果 `Lag` 还很大就执行加入，可能失败或耗时较长；必须等待追平。

在 kafka01 验证投票者变为 2 个：

```bash
/opt/kafka/bin/kafka-metadata-quorum.sh \
  --bootstrap-controller 10.2.1.137:9093 describe --status
```

`CurrentVoters` 应包含 `101`、`102`。

> 2 个投票者需要 2 个都存活才能形成多数派，**不具备容错能力**，不要在此状态停留或接入业务；立即继续 6.4。

### 6.4 格式化并加入第三个 Controller（kafka03）

在 **kafka03** 执行：

```bash
export CLUSTER_ID="$(cat /root/kafka-cluster-id)"
echo "$CLUSTER_ID"

/opt/kafka/bin/kafka-storage.sh format \
  --cluster-id "$CLUSTER_ID" \
  --config /opt/kafka/config/controller.properties \
  --no-initial-controllers

systemctl enable --now kafka-controller
systemctl status kafka-controller --no-pager
```

在 **kafka01/02** 观察复制状态：

```bash
/opt/kafka/bin/kafka-metadata-quorum.sh \
  --bootstrap-controller 10.2.1.137:9093 describe --replication
```

等待 `103` 的 `Lag` 降为 `0` 后，在 **kafka03** 执行：

```bash
/opt/kafka/bin/kafka-metadata-quorum.sh \
  --command-config /opt/kafka/config/controller.properties \
  --bootstrap-controller 10.2.1.137:9093 \
  add-controller
```

期望输出：

```
Added controller 103 with directory id <DIRECTORY_ID> and endpoints: CONTROLLER://10.2.1.139:9093
```

验证 3 个 Controller 已构成动态仲裁：

```bash
/opt/kafka/bin/kafka-metadata-quorum.sh \
  --bootstrap-controller 10.2.1.137:9093 describe --status

/opt/kafka/bin/kafka-features.sh \
  --bootstrap-controller 10.2.1.137:9093 describe
```

**检查点（门禁）：**

- `CurrentVoters` 恰好包含 3 个 Controller：`101`、`102`、`103`，各自带独立的 `directoryId` 与正确端点：
  - `CONTROLLER://10.2.1.137:9093`
  - `CONTROLLER://10.2.1.138:9093`
  - `CONTROLLER://10.2.1.139:9093`
- `LeaderId` 为 101/102/103 之一，`LeaderEpoch` 有值。
- `MaxFollowerLag` 为 `0`，`MaxFollowerLagTimeMs` 为 `-1` 或接近 0 的正常值。
- `kraft.version` 的 `FinalizedVersionLevel` 为 `1`。
- 三台节点 `systemctl is-enabled kafka-controller` 均为 `enabled`，`systemctl is-active kafka-controller` 均为 `active`。

**记录 Controller 目录 ID（用于故障恢复）：**

在 CMDB/运维台账中记录每个 Controller 的 `id` 与 `directoryId`（来自 `describe --status` 的 `CurrentVoters`）。Controller 数据盘损坏后，需要用旧的 `directoryId` 将失效投票者从仲裁中移除，才能用同一 `node.id` 重新加入。建议每次扩容/缩容后更新台账。

### 6.5 格式化并启动三个 Broker

三个 Controller 均已入仲裁且健康后，依次在 **kafka01、kafka02、kafka03** 执行相同的两步。

在 **kafka01**：

```bash
export CLUSTER_ID="$(cat /root/kafka-cluster-id)"
echo "$CLUSTER_ID"

/opt/kafka/bin/kafka-storage.sh format \
  --cluster-id "$CLUSTER_ID" \
  --config /opt/kafka/config/broker.properties

systemctl enable --now kafka-broker
systemctl status kafka-broker --no-pager
```

在 **kafka02**：

```bash
export CLUSTER_ID="$(cat /root/kafka-cluster-id)"
echo "$CLUSTER_ID"

/opt/kafka/bin/kafka-storage.sh format \
  --cluster-id "$CLUSTER_ID" \
  --config /opt/kafka/config/broker.properties

systemctl enable --now kafka-broker
systemctl status kafka-broker --no-pager
```

在 **kafka03**：

```bash
export CLUSTER_ID="$(cat /root/kafka-cluster-id)"
echo "$CLUSTER_ID"

/opt/kafka/bin/kafka-storage.sh format \
  --cluster-id "$CLUSTER_ID" \
  --config /opt/kafka/config/broker.properties

systemctl enable --now kafka-broker
systemctl status kafka-broker --no-pager
```

说明：

- Broker 的格式化**不带** `--standalone`、`--initial-controllers`、`--no-initial-controllers`。Broker 不是投票者，只需用同一 Cluster ID 格式化自己的数据目录。
- Broker 启动后会自动向 Controller 注册，不需要 `add-controller` 之类的命令。
- Broker 单元中的 `Wants/After=kafka-controller.service` 会确保本机 Controller 已启动；但此时三个 Controller 本来就是运行状态。
- 首个 Broker 启动时如果 Controller 仲裁尚未稳定，Broker 会重试注册；先检查 Controller 状态再继续下一台。

### 6.6 初始化后检查

在任意 Kafka 节点（推荐 kafka01）执行：

```bash
export K=/opt/kafka/bin
export BOOTSTRAP=10.2.1.137:9092,10.2.1.138:9092,10.2.1.139:9092
export CONTROLLERS=10.2.1.137:9093,10.2.1.138:9093,10.2.1.139:9093

$K/kafka-metadata-quorum.sh --bootstrap-controller "$CONTROLLERS" describe --status
$K/kafka-cluster.sh cluster-id --bootstrap-server "$BOOTSTRAP"
$K/kafka-cluster.sh list-endpoints --bootstrap-server "$BOOTSTRAP"
```

期望：

- `describe --status`：`CurrentVoters` 为 3 个 Controller（101/102/103），`CurrentObservers` 中可见 3 个 Broker（1/2/3）及各自 `directoryId`；Leader 存在，`MaxFollowerLag=0`。
- `cluster-id` 输出与 `/root/kafka-cluster-id` 一致。
- `list-endpoints` 列出 3 个 Broker，端点均为 `PLAINTEXT://10.2.1.13x:9092`，端口和 IP 无错配。

---

## 7. 集群验收与故障演练

### 7.1 基础验收

在 kafka01 执行：

```bash
export K=/opt/kafka/bin
export BOOTSTRAP=10.2.1.137:9092,10.2.1.138:9092,10.2.1.139:9092

# 1. 三节点进程与监听端口
systemctl is-active kafka-controller kafka-broker
ss -lntp | grep -E ':(9092|9093)\b'

# 2. 动态仲裁类型
$K/kafka-features.sh --bootstrap-controller 10.2.1.137:9093 describe
# 期望：Feature: kraft.version ... FinalizedVersionLevel: 1

# 3. 仲裁状态与复制滞后
$K/kafka-metadata-quorum.sh --bootstrap-controller 10.2.1.137:9093 describe --status
$K/kafka-metadata-quorum.sh --bootstrap-controller 10.2.1.137:9093 describe --replication

# 4. Broker 注册与对外端点
$K/kafka-cluster.sh cluster-id --bootstrap-server "$BOOTSTRAP"
$K/kafka-cluster.sh list-endpoints --bootstrap-server "$BOOTSTRAP"

# 5. Broker / Controller API 版本（4.4 使用 kafka-cluster.sh，不调用已弃用的 kafka-broker-api-versions.sh）
$K/kafka-cluster.sh api-versions --bootstrap-server "$BOOTSTRAP"
$K/kafka-cluster.sh api-versions --bootstrap-controller 10.2.1.137:9093

# 6. 资源限制是否生效
systemctl show kafka-broker -p LimitNOFILE -p MainPID
systemctl show kafka-controller -p LimitNOFILE -p MainPID
```

逐台节点还应检查：

```bash
systemctl is-enabled kafka-controller kafka-broker
grep -H '^node.id=' /opt/kafka/config/*.properties
grep -RE '^[[:space:]]*controller\.quorum\.voters[[:space:]]*=' /opt/kafka/config/*.properties \
  && echo "ERROR" || echo "OK: no static voters"
```

期望：3 个 Broker、3 个 Controller 全部 `active` 且 `enabled`；9092 只监听各节点对应 IP，9093 只监听各节点对应 IP；`LimitNOFILE=100000`。

### 7.2 Topic 读写验收

继续在 kafka01 执行：

```bash
export K=/opt/kafka/bin
export BOOTSTRAP=10.2.1.137:9092,10.2.1.138:9092,10.2.1.139:9092

# 创建 3 分区、3 副本、min.insync.replicas=2 的测试 Topic
$K/kafka-topics.sh --bootstrap-server "$BOOTSTRAP" --create \
  --topic kafka-smoke-test \
  --partitions 3 \
  --replication-factor 3 \
  --config min.insync.replicas=2

$K/kafka-topics.sh --bootstrap-server "$BOOTSTRAP" --describe --topic kafka-smoke-test

# 写入 2 条消息，显式要求 acks=all
printf 'kafka-smoke-1\nkafka-smoke-2\n' | $K/kafka-console-producer.sh \
  --bootstrap-server "$BOOTSTRAP" \
  --topic kafka-smoke-test \
  --command-property acks=all

# 从头消费 2 条消息
$K/kafka-console-consumer.sh --bootstrap-server "$BOOTSTRAP" \
  --topic kafka-smoke-test \
  --from-beginning \
  --max-messages 2
```

验收标准：

- `--describe` 输出 `PartitionCount: 3`、`ReplicationFactor: 3`；3 个分区的 `Replicas` 和 `Isr` 均包含 Broker `1,2,3`（顺序可能不同）。
- 3 个分区的 Leader 分散在不同 Broker 上（理想情况每个 Broker 各 1 个）。
- 消费者输出两行 `kafka-smoke-1`、`kafka-smoke-2`。
- 检查无未复制/离线分区：

```bash
$K/kafka-topics.sh --bootstrap-server "$BOOTSTRAP" --describe --under-replicated-partitions
$K/kafka-topics.sh --bootstrap-server "$BOOTSTRAP" --describe --unavailable-partitions
```

两条命令均应无输出。**此时不要删除 `kafka-smoke-test`，后续故障演练继续使用；全部演练通过后再清理。**

### 7.3 故障演练一：Broker 进程故障

目标：验证单 Broker 故障时，在 `min.insync.replicas=2` 与 `acks=all` 下集群仍可读写，并验证恢复后副本追平。

1. 在 **kafka02** 停止 Broker：

   ```bash
   systemctl stop kafka-broker
   ```

   Controller 不要停，继续运行。

2. 在 kafka01 观察 Topic 状态：

   ```bash
   $K/kafka-topics.sh --bootstrap-server "$BOOTSTRAP" --describe --topic kafka-smoke-test
   ```

   停止后的短时间内，Broker 2 可能仍在 ISR 中；等待故障检测窗口（与 `replica.lag.time.max.ms`、Broker 会话超时相关，默认通常在数十秒级），直到各分区 ISR 变为 2 个副本且不含 Broker 2。在此期间 `acks=all` 的生产请求可能因等待原 ISR 而超时，这是正常现象；生产客户端的 `delivery.timeout.ms` 应覆盖该窗口（例如 120000 ms）。

3. ISR 收缩到 2 后，再写入并消费：

   ```bash
   printf 'after-broker-down-1\nafter-broker-down-2\n' | $K/kafka-console-producer.sh \
     --bootstrap-server "$BOOTSTRAP" \
     --topic kafka-smoke-test \
     --command-property acks=all
   
   $K/kafka-console-consumer.sh --bootstrap-server "$BOOTSTRAP" \
     --topic kafka-smoke-test \
     --from-beginning \
     --max-messages 4
   ```

   期望写入成功（2 个在同步副本仍满足 `min.insync.replicas=2`），消费可读到全部 4 条消息（前 2 条加新写入的 2 条）。若此时再停第二个 Broker，ISR 只剩 1，写入会因低于 `min.insync.replicas` 而失败——这是设计预期，不要通过调低 `min.insync.replicas` 来“修复”。

4. 在 kafka02 启动 Broker：

   ```bash
   systemctl start kafka-broker
   ```

   等待 Broker 注册并完成副本同步，直到：

   ```bash
   $K/kafka-topics.sh --bootstrap-server "$BOOTSTRAP" --describe --topic kafka-smoke-test
   $K/kafka-topics.sh --bootstrap-server "$BOOTSTRAP" --describe --under-replicated-partitions
   ```

   3 个分区 ISR 均恢复为 3 个副本，`--under-replicated-partitions` 无输出。

### 7.4 故障演练二：Controller 进程故障

目标：验证 3 投票者仲裁容忍 1 个 Controller 故障，并验证动态仲裁的 Leader 切换与重新加入。

1. 在 kafka01 查看当前仲裁 Leader：

   ```bash
   $K/kafka-metadata-quorum.sh --bootstrap-controller 10.2.1.137:9093 describe --status
   ```

2. 在 **kafka01** 停止 Controller（保持本机 Broker 运行）：

   ```bash
   systemctl stop kafka-controller
   ```

3. 从另外两个 Controller 查询仲裁状态：

   ```bash
   $K/kafka-metadata-quorum.sh --bootstrap-controller 10.2.1.138:9093 describe --status
   ```

   期望：`CurrentVoters` 为 `102`、`103`；`LeaderId` 为 102 或 103 之一；仍有 Leader，仲裁可读写。Broker 1 虽然与本机 Controller 同机，但会通过 `controller.quorum.bootstrap.servers` 找到新的活跃 Controller，集群整体仍可创建 Topic、读写消息。可在此时执行一次 `kafka-smoke-test` 的写入/消费确认。

4. 在 kafka01 重新启动 Controller：

   ```bash
   systemctl start kafka-controller
   ```

   等待其重新加入投票者并追平：

   ```bash
   $K/kafka-metadata-quorum.sh --bootstrap-controller 10.2.1.138:9093 describe --status
   $K/kafka-metadata-quorum.sh --bootstrap-controller 10.2.1.138:9093 describe --replication
   ```

   期望 `CurrentVoters` 恢复为 `101`、`102`、`103`；`MaxFollowerLag=0`；`describe --replication` 中所有投票者 Lag 为 0。

### 7.5 故障演练三：整机重启（维护窗口）

目标：验证单台主机完全不可用时集群仍可用，以及主机恢复后两个 systemd 服务按顺序自启。

1. 在维护窗口内，对 kafka03 执行：

   ```bash
   systemctl stop kafka-broker
   # 等待 ISR 缩为 2 后
   systemctl stop kafka-controller
   ```

   此时剩余 2 个 Broker + 2 个 Controller，集群可继续读写（同样需等待 ISR 收缩窗口）。观察 `kafka-metadata-quorum.sh describe --status` 与 Topic ISR。

2. 重新启动 kafka03：

   ```bash
   systemctl start kafka-broker
   # Broker 单元会通过 Wants/After 拉起本机 Controller；也可显式先启 Controller
   # systemctl start kafka-controller
   # systemctl start kafka-broker
   systemctl is-active kafka-controller kafka-broker
   ```

   等待 Controller 回到 3 投票者、Broker 注册、ISR 恢复为 3、未复制分区为空。

3. 完整重启验证（可选）：直接 `systemctl reboot`，主机重启后检查两个服务均自动启动，仲裁与 ISR 恢复健康。

> 以上演练必须在业务低峰/维护窗口进行，并确保任意时刻只有一台主机处于故障/维护状态。

### 7.6 验收通过标准

| 序号 | 验收项          | 通过标准                                                     |
| ---- | --------------- | ------------------------------------------------------------ |
| 1    | 进程与自启      | 三台节点 `kafka-controller`、`kafka-broker` 均 active、enabled |
| 2    | 动态仲裁        | `kraft.version` 的 `FinalizedVersionLevel=1`；三节点配置无静态 voter |
| 3    | 仲裁成员        | `CurrentVoters` 为 101/102/103，Leader 存在，`MaxFollowerLag=0` |
| 4    | Broker 注册     | 3 个 Broker 全部注册，端点均为对应节点 IP:9092               |
| 5    | 端口边界        | 9092/9093 仅绑定本机业务 IP；firewalld 规则符合第 2.8 节     |
| 6    | 资源限制        | `LimitNOFILE=100000`；文件描述符、堆内存配置符合规划         |
| 7    | 副本健康        | `kafka-smoke-test` RF=3、ISR=3、URP=0、离线分区=0            |
| 8    | 读写            | `acks=all` 写入成功，消费端完整读取                          |
| 9    | Broker 故障     | 单 Broker 停止后，ISR 缩为 2 时仍可写；恢复后 ISR=3、URP=0   |
| 10   | Controller 故障 | 单 Controller 停止后，剩余 2 投票者有 Leader，读写不受影响；恢复后 3 投票者、Lag=0 |
| 11   | 整机恢复        | 单主机重启后双服务自启、注册成功、仲裁与 ISR 恢复            |
| 12   | 日志            | 三个节点无持续 ERROR、无 `NOT_ENOUGH_REPLICAS`、无 `InconsistentClusterId`、无频繁 Leader 选举 |

验收通过后清理测试 Topic：

```bash
$K/kafka-topics.sh --bootstrap-server "$BOOTSTRAP" --delete --topic kafka-smoke-test
```

---

## 8. 日常运维

### 8.1 启停顺序

**全集群启动：**

1. 依次或同时启动三台节点的 `kafka-controller`，确认至少 2 个 Controller 形成多数派并选出 Leader（全部 3 个更佳）。
2. 启动三台节点的 `kafka-broker`，确认全部注册。

**全集群停止：**

1. 先停三台节点的 `kafka-broker`（全停场景业务已停止，逐台执行即可，无需等待 ISR 恢复）。
2. 再停三台节点的 `kafka-controller`。

**单台主机维护/重启：**

```bash
# 1) 停本机 Broker，等待剩余副本 ISR 收缩、客户端切换完成
systemctl stop kafka-broker

# 2) 停本机 Controller，剩余 2/3 仲裁继续工作
systemctl stop kafka-controller

# 3) 维护操作（重启主机、更换硬件、升级二进制等）

# 4) 先启 Controller，确认 3 个 Voter、Lag=0
systemctl start kafka-controller
/opt/kafka/bin/kafka-metadata-quorum.sh --bootstrap-controller 10.2.1.138:9093 describe --status

# 5) 再启 Broker，确认注册成功、ISR=3、URP=0
systemctl start kafka-broker

# 6) 确认本机两个服务健康后，才能操作下一台
systemctl is-active kafka-controller kafka-broker
```

### 8.2 单机滚动重启

滚动重启的原则：**每次只操作一台主机；每台恢复并确认健康后，再操作下一台。**

只修改 Broker 配置（不影响 Controller）时，逐台执行：

```bash
systemctl restart kafka-broker
systemctl is-active kafka-broker
```

每台重启后等待 Broker 注册、ISR 恢复为 3、`--under-replicated-partitions` 无输出，再进行下一台。

只修改 Controller 配置时，逐台执行：

```bash
systemctl restart kafka-controller
/opt/kafka/bin/kafka-metadata-quorum.sh \
  --bootstrap-controller 10.2.1.137:9093 describe --status
```

每台重启后确认 `CurrentVoters` 仍为 3 个、`MaxFollowerLag=0`、Leader 存在，再进行下一台；任何时刻只允许 1 个 Controller 离线。

如果需要同时重启同一主机的 Controller 与 Broker（例如整机重启或二进制升级），不要直接并行重启，按 8.1 的顺序执行：先停 Broker、再停 Controller；先启 Controller、确认仲裁恢复，再启 Broker、确认副本恢复。禁止同时重启两台及以上主机。

### 8.3 Controller 动态扩容与替换（动态仲裁核心运维）

#### 8.3.1 新增第 4 个 Controller

动态仲裁允许不停机加入新 Controller，但**生产仍应一台一台操作，并保证任意时刻多数派存活**。

示例：新增 kafka04（10.2.1.140，`node.id=104`）。

1. 准备主机（OS、Java 17、目录、systemd 单元与前三台一致），配置 `controller.properties`：

   - `node.id=104`
   - `listeners=CONTROLLER://10.2.1.140:9093`
   - `controller.quorum.bootstrap.servers=10.2.1.137:9093,10.2.1.138:9093,10.2.1.139:9093`（先指向现有仲裁；加入稳态后再把新地址追加到所有节点）。

2. 在 kafka04 格式化新 Controller 存储（必须是 `--no-initial-controllers`，**不能使用 `--standalone`**，否则会创建一个新的单投票者集群）：

   ```bash
   export CLUSTER_ID="$(cat /root/kafka-cluster-id)"   # 从运维台账/备份获取同一 Cluster ID
   /opt/kafka/bin/kafka-storage.sh format \
     --cluster-id "$CLUSTER_ID" \
     --config /opt/kafka/config/controller.properties \
     --no-initial-controllers
   
   systemctl enable --now kafka-controller
   ```

3. 在现有节点观察 kafka04 作为观察者追平：

   ```bash
   /opt/kafka/bin/kafka-metadata-quorum.sh \
     --bootstrap-controller 10.2.1.137:9093 describe --replication
   ```

   等待 `104` 的 `Lag` 为 `0`。

4. 在 **kafka04** 执行加入：

   ```bash
   /opt/kafka/bin/kafka-metadata-quorum.sh \
     --command-config /opt/kafka/config/controller.properties \
     --bootstrap-controller 10.2.1.137:9093 \
     add-controller
   ```

5. 验证 `CurrentVoters` 包含 4 个 Controller，并记录新 Controller 的 `directoryId`。

6. 将 `10.2.1.140:9093` 追加到**所有 Broker 与 Controller** 的 `controller.quorum.bootstrap.servers`，然后逐台滚动重启使配置生效。滚动重启期间任何时刻只能有 1 个 Controller 离线；Broker 逐台重启。更新配置的目的是让所有节点在部分 Controller 故障时能发现新节点；仲裁成员关系本身已由 Raft 元数据动态维护。

> 4 个投票者的多数派是 3，可容忍 1 个故障；5 个投票者可容忍 2 个。生产常用 3 或 5，4 通常作为替换/扩容的过渡状态，不建议长期保留偶数投票者。

#### 8.3.2 移除/替换一个 Controller

场景：用 kafka04（104）替换 kafka03（103）。

1. 按 8.3.1 先将 kafka04 加入仲裁，确认 4 个 Voter 健康、Lag=0。

2. 在任意存活 Controller 查询待移除 Controller 的 `id` 和 `directoryId`：

   ```bash
   /opt/kafka/bin/kafka-metadata-quorum.sh \
     --bootstrap-controller 10.2.1.137:9093 describe --status
   ```

3. **先移除投票者**。在存活节点执行（将 `103` 和 `OLD_DIR_ID` 替换为实际值）：

   ```bash
   /opt/kafka/bin/kafka-metadata-quorum.sh \
     --bootstrap-controller 10.2.1.137:9093 \
     remove-controller \
     --controller-id 103 \
     --controller-directory-id OLD_DIR_ID
   ```

   `--controller-id` 与 `--controller-directory-id` 必须与 `describe --status` 中的记录完全一致。此处先不带 `--unregister`，因为 kafka03 上的 Controller 仍在运行，运行中的 Controller 被注销后会重新注册自己。

4. 验证 `CurrentVoters` 只剩 3 个（101/102/104）。

5. 在 kafka03 停止并禁用 Controller 服务：

   ```bash
   systemctl disable --now kafka-controller
   ```

6. 将已停止的 Controller 103 从集群元数据中注销并验证：

   ```bash
   /opt/kafka/bin/kafka-cluster.sh unregister-controller \
     --bootstrap-server 10.2.1.137:9092,10.2.1.138:9092,10.2.1.139:9092 \
     --id 103
   ```

   说明：`unregister-controller` 属于 4.4 引入的能力，要求元数据版本至少为 `4.4-IV2`（4.4 新建集群默认格式化到最新元数据版本，通常已满足；若提示不支持，先用 `kafka-features.sh describe` 检查并按官方升级文档处理）。必须在 Controller 已移出 voter 集且进程已停止后执行。

7. 从所有节点的 `controller.quorum.bootstrap.servers` 中移除 `10.2.1.139:9093`（如不再使用该主机），并逐台滚动重启 Broker/Controller 使配置生效。

8. 如果 kafka03 是整机下线而非仅替换 Controller，还必须迁移其 Broker 3 上的分区副本，确认 Broker 3 上无剩余副本后再停用并禁用 `kafka-broker`。

9. **不要将生产集群的 Controller 缩容到少于 3 个**；缩到 2 个会失去容错能力，仅可在紧急故障且明确接受风险时短时存在。

### 8.4 Broker 扩容

1. 准备新主机（kafka04，Broker `node.id=4`），安装同一版本 `/opt/kafka`、相同配置模板，差异为 `node.id=4`、`listeners`/`advertised.listeners` 指向 10.2.1.140:9092。

2. 使用同一 Cluster ID 格式化 Broker 存储（无需 `--standalone` 或 `--no-initial-controllers`）：

   ```bash
   /opt/kafka/bin/kafka-storage.sh format \
     --cluster-id "$CLUSTER_ID" \
     --config /opt/kafka/config/broker.properties
   systemctl enable --now kafka-broker
   ```

3. 验证 Broker 4 已注册，`list-endpoints` 出现 4 个 Broker。

4. 新 Broker 不会自动接管已有分区的副本。使用 `kafka-reassign-partitions.sh` 生成/执行分区重分配计划（先 `--generate`，再 `--execute`，观察 `--verify`），或使用 Cruise Control 等受控工具；同一时间控制迁移带宽与并发，避免影响在线业务。

5. 新 Broker 的 `controller.quorum.bootstrap.servers` 必须仍指向全部 3 个 Controller。

### 8.5 常见故障与定位

| 现象 / 日志关键字                                            | 可能原因                                                     | 处理                                                         |
| ------------------------------------------------------------ | ------------------------------------------------------------ | ------------------------------------------------------------ |
| 启动报 `InconsistentClusterIdException` 或 Cluster ID 不匹配 | 格式化时用了不同 Cluster ID；目录来自其他集群                | 停止进程；确认目标为空目录后，用正确 `$CLUSTER_ID` 重新格式化；**禁止手工改 `meta.properties`** |
| `Node id ... is already in use` / Broker 无法注册            | 两台主机用了相同 `node.id`，或旧进程仍存活                   | 检查三台 `grep '^node.id=' /opt/kafka/config/*.properties`；检查 `ps -ef \| grep kafka.Kafka`；确保同机两个进程 ID 分别为 101-103 与 1-3 |
| Controller 无法选主、`describe --status` 无 Leader           | 9093 被防火墙拦截；`controller.quorum.bootstrap.servers` 不一致；只启动了 1/3 Controller；配置了静态 voter 列表导致误格式化 | 检查 `ss -lntp`、`firewall-cmd --list-rich-rules`、三台 bootstrap 列表；查 `journalctl -u kafka-controller`；必要时第 6 章重新初始化空目录 |
| `kraft.version` 为 0 或缺失                                  | 格式化用了静态方式或旧数据目录                               | 新集群确认 `controller.properties` 无 `controller.quorum.voters` 且使用 `--standalone`/`--no-initial-controllers`；不要在生产数据目录上试错 |
| 启动报 `Address already in use`                              | 9092/9093 被占用，或配置 IP 不属于本机                       | `ss -lntp \| grep -E ':(9092\|9093)\b'`；核对 `ip -br addr` 与 `listeners` |
| Broker 启动但一直不注册                                      | `controller.quorum.bootstrap.servers` 错误；控制器无多数派；9093 不通；`listeners` 绑定地址不存在 | 先确认 Controller 仲裁健康；从 Broker 主机测试 `nc -vz 10.2.1.137 9093`；检查 Broker 日志 `journalctl -u kafka-broker` 与 `/data/kafka/logs/broker/server.log` |
| 生产报 `NOT_ENOUGH_REPLICAS` / `NotEnoughReplicasException`  | ISR 数量低于 `min.insync.replicas=2`（多台 Broker 下线、网络分区、副本同步滞后） | 恢复 Broker/网络；检查 Topic ISR 与 URP；**不要**通过降低 `min.insync.replicas` 绕过 |
| Broker 宕机后最初 10～30 秒内生产超时                        | `acks=all` 等原 ISR 中已宕机副本；故障检测窗口               | 客户端设置合理 `delivery.timeout.ms` 与重试；确认 ISR 收缩到 2 后恢复；不要用 `acks=1` 换取表面低延迟 |
| 磁盘使用率持续升高 / 清理不掉                                | 保留时间过长、单分区写入过大、副本重建、清理线程滞后或外部写入未走 Kafka | `df -h`、检查各 Topic `retention.ms`/`retention.bytes`；不要手工 `rm` 在线 Broker 的日志段；通过扩容或调整 Topic 保留策略处理 |
| 误执行了不带参数的 `kafka-server-stop.sh`                    | 同机两个进程被一起停止                                       | 立即检查 `systemctl status`、仲裁和 ISR；按 8.1 顺序恢复；后续只用 `systemctl` 停止 |
| 数据目录出现损坏/误删                                        | 磁盘故障、误删 `meta.properties` 或日志段                    | 停止对应服务，按第 9 章流程处理；不要复制其他节点的 `meta.properties` 覆盖 |

### 8.6 日志与监控

**日志位置：**

| 路径                                                         | 内容                                                         |
| ------------------------------------------------------------ | ------------------------------------------------------------ |
| `/data/kafka/logs/controller/server.log`                     | Controller 主日志                                            |
| `/data/kafka/logs/controller/gc.log`                         | Controller JVM GC 日志（`KAFKA_GC_LOG_OPTS` 显式指定，单进程上限约 250 MB） |
| `/data/kafka/logs/broker/server.log`                         | Broker 主日志                                                |
| `/data/kafka/logs/broker/gc.log`                             | Broker JVM GC 日志（单进程上限约 250 MB）                    |
| `journalctl -u kafka-controller` / `journalctl -u kafka-broker` | systemd 启动、停止、标准输出/错误                            |
| `ls /data/kafka/logs/controller /data/kafka/logs/broker`     | 查看是否有 controller、state-change、authorizer、request 等附加日志 |

日志目录中具体文件名随 log4j2 配置可能略有差异，以实际 `ls` 为准；重点是确认两个进程日志目录分离，并纳入企业日志采集。日志目录属主为 `root:root`（0750），采集端需以 root 或具备相应读权限的账号运行。

**日志容量与上限：**

- **不会无限增长，但必须知道上限在哪里**：
  - `config/log4j2.yaml`（4.4 默认）对 `server.log`、`controller.log`、`state-change.log`、`log-cleaner.log`、`kafka-request.log`、`kafka-authorizer.log` 按小时滚动（`TimeBasedTriggeringPolicy`），未显式配置 `DefaultRolloverStrategy`，Log4j2 默认每个文件模式保留最多 7 个滚动文件。INFO 级别下正常流量每个进程通常在几十 MB/天量级；如果调成 DEBUG/TRACE 或打开请求日志，单个小时文件就可能达到 GB 级，但受 7 个文件上限约束，不会无限写满磁盘。
  - GC 日志：启动脚本默认 `-loggc` 为 `filecount=10,filesize=100M`，单进程上限约 1 GB；本方案在 systemd 中通过 `KAFKA_GC_LOG_OPTS` 收紧为 `filecount=5,filesize=50M`，单进程约 250 MB，两个进程合计约 500 MB。
  - 标准输出/错误：两个 unit 的 `StandardOutput/StandardError=journal`，Kafka 的 STDOUT appender 也会把 INFO 日志写入 systemd journal，因此还需限制 journal 占用，在 `/etc/systemd/journald.conf` 设置 `SystemMaxUse=2G` 后执行 `systemctl restart systemd-journald`。
- 综合来看，正常运行时 `/data/kafka/logs` 一般远小于 1 GB，异常刷日志时也被滚动策略封顶在数 GB 内；规划容量时按每节点预留约 5 GB 即可。
- 日志放在 `/data/kafka/logs` 与数据共享数据盘，需把该目录纳入磁盘使用率监控与告警（见本章监控表），并确保日志采集端有消费能力；如担心极端情况下日志写满数据盘影响 Broker，可对 `/data/kafka/logs` 单独设置 XFS project quota 或迁移到独立盘。
- 不建议放在 `/opt/kafka` 下：`/opt/kafka` 是指向版本目录的软链，升级切换后日志会落到新版本目录导致历史日志“消失”、采集路径漂移，并且与 `/opt/kafka` 只读（`ProtectSystem=strict`）的设计冲突。

**监控接入：**

- 建议使用 Prometheus JMX Exporter 作为 Java Agent 采集 JMX，仅绑定 `127.0.0.1` 或监控网段，例如通过 systemd drop-in 追加 `KAFKA_OPTS=-javaagent:...`；**不要**设置 `JMX_PORT` 后把未认证的 RMI 端口暴露给业务网。JVM 指标和 Kafka 指标按两个进程分别抓取；JMX 配置以 4.4 实际暴露的 MBean 为准。
- 必须监控的最小指标集：

| 层面        | 指标 / 检查                                                  | 告警建议                                                     |
| ----------- | ------------------------------------------------------------ | ------------------------------------------------------------ |
| 仲裁        | `kafka-metadata-quorum.sh describe --status` 的 Voter 数量、Leader 是否存在、`MaxFollowerLag` | Voter 少于 3、无 Leader 超过 30 秒立即告警；Lag 持续增大告警 |
| 仲裁类型    | `kafka-features.sh describe` 中 `kraft.version=1`            | 变化即告警（配置漂移）                                       |
| Broker 注册 | `kafka-cluster.sh list-endpoints` 中 Broker 数量             | 少于 3 立即告警                                              |
| 副本        | `kafka.server:type=ReplicaManager,name=UnderReplicatedPartitions` | 稳态 >0 持续 5 分钟告警；维护窗口外 >0 持续 15 分钟严重告警  |
| 离线分区    | `kafka.controller:type=KafkaController,name=OfflinePartitionsCount`（Controller 侧） | >0 立即 P1 告警                                              |
| Controller  | `kafka.controller:type=KafkaController,name=ActiveControllerCount` | 全部 Controller 中合计应为 1；为 0 或 >1 立即告警            |
| Broker 负载 | `kafka.server:type=BrokerTopicMetrics,name=BytesInPerSec/BytesOutPerSec/MessagesInPerSec`、`LeaderCount`、`PartitionCount` | 与基线和容量趋势对比；Leader/分区严重倾斜告警                |
| 请求延迟    | `kafka.network:type=RequestMetrics,name=TotalTimeMs,request=Produce/Fetch` 等 | 关注 p99 与错误率，而非仅看平均值                            |
| 线程池      | `kafka.server:type=KafkaRequestHandlerPool,name=RequestHandlerAvgIdlePercent` | 持续低于 20% 考虑扩容或优化                                  |
| JVM         | 堆使用、Old Gen、GC 停顿、GC 频率、CPU                       | Old Gen 持续 >75% 或 Full GC 频繁告警                        |
| 磁盘        | `df -h`、磁盘利用率、iowait、NVMe 延迟                       | 使用率 >70% 预警、>80% 严重告警；容量按 70% 水位规划         |
| 客户端      | 各业务 Consumer Group 的 Lag；Produce/Fetch 错误率           | 按业务定义阈值；Lag 持续增长告警                             |
| 网络        | TCP 重传、丢包、带宽                                         | 节点间丢包或重传升高告警                                     |

**日志关键字：** `ERROR`、`FATAL`、`NOT_ENOUGH_REPLICAS`、`InconsistentClusterId`、`NOT_LEADER_OR_FOLLOWER`、`OFFSET_OUT_OF_RANGE`、`Controller moved`、`Leader election` 频繁出现等，需建立日志告警规则并人工确认。

### 8.7 客户端接入基线

**bootstrap 地址：**

```
10.2.1.137:9092,10.2.1.138:9092,10.2.1.139:9092
```

必须配置全部 3 个地址。Kafka 客户端首次连接 bootstrap 后，会根据 Broker 返回的 `advertised.listeners` 连接各个 Broker；只配置一个 bootstrap 地址不是高可用。

**推荐 Producer 基线：**

```
bootstrap.servers=10.2.1.137:9092,10.2.1.138:9092,10.2.1.139:9092
acks=all
enable.idempotence=true
compression.type=zstd
delivery.timeout.ms=120000
request.timeout.ms=30000
```

- `acks=all` + 幂等 Producer + Broker/Topic 的 `min.insync.replicas=2`，共同保证单 Broker 故障时不丢失已确认消息。
- `zstd` 压缩比高，CPU 开销高于 `lz4`；按业务 CPU 余量选择，压测后确定。
- `delivery.timeout.ms` 应大于 Broker 故障检测窗口（例如 120000 ms），避免短暂 ISR 调整导致过早失败；同时业务端必须能接受重试带来的重复消息，并做幂等/去重处理。
- 需要事务时，确保 `transaction.state.log.replication.factor=3`、`transaction.state.log.min.isr=2` 已生效，消费者按需设置 `isolation.level=read_committed`。

**Topic 规范建议：**

- 生产 Topic 必须显式创建：副本因子 3、`min.insync.replicas=2`、按业务设置 `retention.ms`/`retention.bytes`，不要依赖 Broker 默认值与自动建 Topic。
- 分区数需按目标吞吐、消费者并行度与单分区容量计算；避免在 3 个 Broker 上堆积过多小分区，定期观察 Leader 分布与单 Broker 磁盘倾斜。
- 关键 Topic 开启监控的 URP、ISR、生产延迟和消费 Lag；创建/删除/修改 Topic 纳入变更流程。

---

## 9. 备份、恢复与容灾

### 9.1 必须备份的资产

Kafka 多副本解决的是节点级故障，不解决误删和灾难。以下资产必须纳入配置备份/CMDB：

| 资产                            | 位置 / 获取方式                                              | 频率                   |
| ------------------------------- | ------------------------------------------------------------ | ---------------------- |
| Cluster ID                      | `/root/kafka-cluster-id`、`kafka-cluster.sh cluster-id`      | 初始化时及每次重建后   |
| Controller 成员与 `directoryId` | `kafka-metadata-quorum.sh describe --status` 的 `CurrentVoters` | 每次扩缩容后及每日巡检 |
| Kafka 配置                      | `/opt/kafka/config/controller.properties`、`/opt/kafka/config/broker.properties` | 每次变更后             |
| systemd 单元                    | `/etc/systemd/system/kafka-*.service`                        | 每次变更后             |
| 二进制与校验包                  | `/opt/kafka-4.4.0` 来源包及 SHA-512/GPG 校验记录             | 每次版本变更           |
| Topic 清单与配置                | `kafka-topics.sh --bootstrap-server ... --describe` 输出     | 每日                   |
| ACL（启用后）                   | `kafka-acls.sh --bootstrap-server ... --list` 输出           | 每次变更后及每日       |
| 证书与信任库（启用 TLS 后）     | 企业 PKI / 密钥管理系统，按安全规范备份                      | 按证书规范             |
| 监控与告警配置                  | Prometheus/JMX Exporter/日志采集配置                         | 每次变更后             |

示例（每日备份 Topic 元数据）：

```bash
BACKUP_DIR=/root/kafka-backup
mkdir -p "$BACKUP_DIR"
BOOTSTRAP=10.2.1.137:9092,10.2.1.138:9092,10.2.1.139:9092
/opt/kafka/bin/kafka-topics.sh --bootstrap-server "$BOOTSTRAP" --describe \
  > "${BACKUP_DIR}/topics-$(date +%F).txt"
/opt/kafka/bin/kafka-metadata-quorum.sh --bootstrap-controller 10.2.1.137:9093 describe --status \
  > "${BACKUP_DIR}/quorum-$(date +%F).txt"
```

**备份红线：**

- 不要把 Controller 的 `meta.properties`、元数据日志从一台节点复制到另一台节点；每个 Controller 的 `directory.id` 必须唯一且与仲裁记录一致。
- 不要在运行中的三节点仲裁上单独恢复某一个 Controller 的旧快照，可能导致元数据分叉；全量元数据恢复需要三个 Controller 一致停机并使用同一时间点的一致快照，风险极高，优先采用重建/跨集群容灾方案。

### 9.2 单 Broker 数据盘更换/重装（Controller 数据未丢失）

适用：仅 Broker 数据目录 `/data/kafka/broker` 丢失或损坏，同机 Controller 数据 `/data/kafka/controller` 完好。

1. 确认 kafka02 的 `kafka-broker` 已停止，且本机 `kafka-controller` 仍可正常运行；确认剩余两个 Broker 承载全部分区的 Leader/ISR（等待 ISR 收缩完成）。

2. 更换/挂载新盘到 `/data`，按 2.3 节完成 XFS 挂载；如整盘丢失，重新创建目录并授权：

   ```bash
   install -d -o root -g root -m 0755 /data/kafka
   install -d -o root -g root -m 0750 /data/kafka/broker
   ```

   > 注意：如果 `/data` 整盘丢失，同机的 `/data/kafka/controller` 也同时丢失，这不属于本节场景，必须按 9.3 节处理。

3. 使用**同一个 Cluster ID** 与原 `broker.properties`（`node.id=2` 不变）格式化空的 Broker 数据目录：

   ```bash
   export CLUSTER_ID="$(cat /root/kafka-cluster-id)"
   /opt/kafka/bin/kafka-storage.sh format \
     --cluster-id "$CLUSTER_ID" \
     --config /opt/kafka/config/broker.properties
   ```

4. 启动 Broker 并观察副本同步：

   ```bash
   systemctl start kafka-broker
   /opt/kafka/bin/kafka-topics.sh --bootstrap-server 10.2.1.137:9092,10.2.1.138:9092,10.2.1.139:9092 \
     --describe --under-replicated-partitions
   ```

   等待所有分区 ISR 恢复为 3、URP 为空；Broker 会从其他副本拉取数据。Broker 不参与 Controller 投票，无需 `add-controller`。

### 9.3 单主机数据盘丢失（Controller + Broker 元数据同时丢失）

由于 `/data/kafka/controller` 与 `/data/kafka/broker` 默认位于同一数据盘，整盘损坏/误格式化会同时丢失本机 Controller 元数据与 Broker 数据。这是本架构最需要提前演练的恢复场景。

**前提：** 另外两台主机健康，仲裁仍有多数派（2/3）；3 副本数据在另外两个 Broker 上仍有 2 份。

以 **kafka01（Controller 101 / Broker 1）整盘丢失** 为例：

1. 确认 kafka01 上两个进程已停止，主机不会以旧数据重新启动。此时集群由 kafka02/kafka03 继续服务；控制面 2 个 Voter（102/103）仍可工作，但已无额外容错，必须尽快恢复。

2. 从健康节点（kafka02）查询旧 Controller 101 的 `directoryId` 与当前仲裁状态：

   ```bash
   /opt/kafka/bin/kafka-metadata-quorum.sh \
     --bootstrap-controller 10.2.1.138:9093 describe --status
   ```

   记录 `CurrentVoters` 中 `101` 对应的旧 `directoryId`（记为 `OLD_DIR_ID_101`），并与 CMDB 台账核对。

3. 在健康节点（kafka02）将失效的 Controller 101 从投票者集合移除并注销：

   ```bash
   /opt/kafka/bin/kafka-metadata-quorum.sh \
     --bootstrap-controller 10.2.1.138:9093 \
     remove-controller \
     --controller-id 101 \
     --controller-directory-id OLD_DIR_ID_101 \
     --unregister
   ```

   - 若 `--unregister` 提示元数据版本不支持，先不带该参数执行移除，再执行：
     `/opt/kafka/bin/kafka-cluster.sh unregister-controller --bootstrap-server 10.2.1.138:9092 --id 101`
   - 移除后 `CurrentVoters` 为 102/103；在 kafka01 重新加入前，**不能再发生任何 Controller 故障**。
   - 不要在旧 Controller 仍注册时直接启动一个新的同 `node.id` Controller 并期望它自动成为投票者；它的新 `directory.id` 与旧记录不匹配。

4. 修复 kafka01 的 `/data` 盘（新盘按 2.3 节格式化挂载 XFS），重建目录：

   ```bash
   install -d -o root -g root -m 0755 /data/kafka
   install -d -o root -g root -m 0750 /data/kafka/controller /data/kafka/broker
   ```

5. 使用同一 Cluster ID，将 kafka01 的 Controller 作为**新的非投票 Controller** 格式化（`--no-initial-controllers`）：

   ```bash
   export CLUSTER_ID="$(cat /root/kafka-cluster-id)"
   /opt/kafka/bin/kafka-storage.sh format \
     --cluster-id "$CLUSTER_ID" \
     --config /opt/kafka/config/controller.properties \
     --no-initial-controllers
   
   systemctl start kafka-controller
   ```

6. 在健康节点确认 kafka01 已作为观察者启动并追平：

   ```bash
   /opt/kafka/bin/kafka-metadata-quorum.sh \
     --bootstrap-controller 10.2.1.138:9093 describe --replication
   ```

   等待 `101` 的 `Lag` 为 0。

7. 在 **kafka01** 把自己重新加入仲裁：

   ```bash
   /opt/kafka/bin/kafka-metadata-quorum.sh \
     --command-config /opt/kafka/config/controller.properties \
     --bootstrap-controller 10.2.1.138:9093 \
     add-controller
   ```

   验证 `CurrentVoters` 恢复为 101/102/103，三个 Voter 的 `directoryId` 与当前记录一致（其中 101 为本次新生成的 ID），Lag=0。将该新 `directoryId` 更新到 CMDB 台账。

8. 格式化 kafka01 的空 Broker 数据目录，并启动 Broker：

   ```bash
   export CLUSTER_ID="$(cat /root/kafka-cluster-id)"
   /opt/kafka/bin/kafka-storage.sh format \
     --cluster-id "$CLUSTER_ID" \
     --config /opt/kafka/config/broker.properties
   
   systemctl start kafka-broker
   ```

   Broker 以原 `node.id=1` 重新注册，从其他两个副本拉取分区数据。持续观察：

   ```bash
   /opt/kafka/bin/kafka-topics.sh \
     --bootstrap-server 10.2.1.137:9092,10.2.1.138:9092,10.2.1.139:9092 \
     --describe --under-replicated-partitions
   
   /opt/kafka/bin/kafka-metadata-quorum.sh \
     --bootstrap-controller 10.2.1.138:9093 describe --status
   ```

   直到 Broker 1 注册成功、所有分区 ISR 恢复为 3、URP 为空、仲裁 3 个 Voter Lag=0，恢复完成。

**要点：**

- 整盘丢失时，Broker 侧恢复相对简单（同一 `node.id`、同一 Cluster ID、空目录重新格式化并重同步）；Controller 侧因为关联唯一 `directory.id`，必须先**按旧 ID 移除旧投票者**，再让新目录以新 ID 加入。
- 恢复期间集群只有 2 个 Controller 和 2 个 Broker，处于“无额外容错”状态，应暂停非必要变更并尽快完成恢复。
- 如果三台主机中的两台同时故障，剩余 1 个 Controller 无法形成多数派，无法在线恢复控制面；只能按 9.1 的备份重建，或切换到跨集群容灾。这也是“3 节点只能容忍 1 台故障”的直接体现。

### 9.4 跨机房/跨集群容灾

- Kafka 副本机制只在同一集群内生效，不能防御机房级故障、逻辑误删或集群级误操作。
- 建议使用 **MirrorMaker 2（MM2）** 将关键 Topic 异步复制到异机房 Kafka 集群，定期演练切换；评估 RPO（通常秒级到分钟级）与业务可接受度。
- 对关键配置、ACL、Topic 元数据保留版本化备份；对核心 Topic 建立删除保护变更流程，禁止生产直接执行未审批的批量 Topic 删除。
- 若需数据静态加密，Kafka 本身不加密磁盘日志；应使用底层加密卷（如 LUKS）或生产者消息级加密，密钥由外部 KMS 管理，并确保备份同样加密。

---

## 10. 安全加固

### 10.1 基线边界声明

第 2～8 章跑通的是 **`PLAINTEXT` + 无认证 + 无授权** 基线。Apache Kafka 4.4 安全模型明确说明：

- 安全默认关闭：新集群接受未认证的 PLAINTEXT 连接且不进行授权，只适合封闭测试环境；
- 未配置 `authorizer.class.name` 时，即使启用了认证，所有已认证 Principal 也拥有全部权限；
- 生产环境在暴露到任何不可信网络之前，必须显式配置认证、授权和传输加密。

因此，是否可以直接上线取决于网络隔离是否足够强。如果 9092 所在网段内存在任何非信任主机（办公终端、测试机、多租户系统等），必须完成 10.3 的加固后才能承载生产数据。

### 10.2 网络与系统基线

- 将 Kafka 部署在独立 VLAN/安全域；通过防火墙/安全组只允许业务应用网段访问 9092，只允许三台 Kafka 节点访问 9093。
- 禁止将 9092/9093 映射到公网或办公网；禁止在 Kafka 主机上运行无关服务。
- SSH 仅允许堡垒机/管理网段登录，使用密钥认证，关闭密码登录；`root` 仅用于受控运维。
- 本方案按要求以 `root` 运行 Kafka，未创建独立运行用户。root 运行会放大误操作与提权风险，必须用以下措施补偿：`/opt/kafka/config` 权限 0700、配置文件 0600，证书与私钥同样仅 root 可读且禁止提交到代码仓库；SSH 仅允许堡垒机/管理网段且关闭密码登录；启用 auditd 记录 root 命令；systemd 沙箱指令不得删减；
- 若企业安全基线后续强制要求非 root 运行，按变更窗口新增专用用户，并同步调整目录属主（`/data/kafka`（含 `logs`）、`/opt/kafka/config`）、文件权限与两个 unit 的 `User=`/`Group=`。
- SELinux 保持 Enforcing；启用 auditd 或企业主机安全 agent；定期打 OS/JDK 安全补丁，评估 Kafka 4.4.x 安全修复。
- NTP 必须同步；日志集中采集并设置保留期；监控告警通道不可依赖单一管理员邮箱。

### 10.3 Kafka 认证、传输加密与 ACL 加固路线

以下是推荐的**目标形态**，应在独立变更窗口实施并充分测试；不要在没有回滚预案的情况下直接改生产基线。

**目标监听器划分（示意）：**

```
Broker（仅绑定 CLIENT 与 INTERNAL 两个监听；controller.quorum.bootstrap.servers 等未变化项省略）:
listeners=CLIENT://10.2.1.137:9092,INTERNAL://10.2.1.137:9094
advertised.listeners=CLIENT://kafka01.example.com:9092,INTERNAL://kafka01.example.com:9094
listener.security.protocol.map=CLIENT:SASL_SSL,INTERNAL:SSL,CONTROLLER:SSL
inter.broker.listener.name=INTERNAL
controller.listener.names=CONTROLLER

Controller（仅绑定 CONTROLLER 监听；controller.quorum.bootstrap.servers 等未变化项省略）:
listeners=CONTROLLER://kafka01.example.com:9093
listener.security.protocol.map=CONTROLLER:SSL
controller.listener.names=CONTROLLER
```

> 上述片段只表达监听器与协议映射的目标形态，省略了证书、密钥库、信任库、SASL 机制等必需配置，不能直接作为可运行配置使用。

要点：

- `CLIENT` 面使用 `SASL_SSL` 面向业务客户端：可用 `SCRAM-SHA-512` 或企业 `OAUTHBEARER`/`GSSAPI`；`PLAIN` 仅允许在 `SASL_SSL` 上使用，禁止 `SASL_PLAINTEXT`。
- `INTERNAL` 与 `CONTROLLER` 面建议使用 SSL 双向认证（`ssl.client.auth=required`），将 Broker/Controller 的证书主体加入 `super.users`，避免客户端面证书泄露后冒充 Broker。若运维能力有限，至少给 Controller/内部监听配置 TLS，并严格限制 9093 客户端访问来源。
- 证书 SAN 必须覆盖实际连接使用的主机名或 IP。当前基线使用 IP 访问；启用 TLS 后建议切换到统一 DNS 名（kafka01.example.com 等），并在 `advertised.listeners` 和 `controller.quorum.bootstrap.servers` 中统一使用 DNS 名与证书 SAN 对齐。
- 密钥库/信任库通过 `ssl.keystore.location`、`ssl.truststore.location`、`ssl.keystore.password`、`ssl.truststore.password` 等配置；敏感密码应使用企业配置提供器或凭据存储，不要明文写入 0644 文件。

**授权（所有 Controller 与 Broker 均需配置）：**

```
authorizer.class.name=org.apache.kafka.metadata.authorizer.StandardAuthorizer
allow.everyone.if.no.acl.found=false
super.users=User:kafka-controller;User:kafka-broker;User:kafka-admin
```

- `StandardAuthorizer` 将 ACL 存放在 KRaft 元数据中；`super.users` 中的 Principal 名称必须与 TLS 证书映射或 SASL 用户名一致，按实际认证方式设置。
- 默认拒绝：无匹配 ACL 的访问被拒绝；`allow.everyone.if.no.acl.found` 保持 `false`。
- 使用 `kafka-acls.sh` 按最小权限授予 Topic 读写、Group 读、TransactionalId 写等 ACL；为业务应用分配独立 Principal，禁止共用超级用户。
- 控制面保护：`ClusterAction`、`Alter`、`Cluster` 级 ACL 仅授予 Kafka 运维组；生产变更走审批与审计。ACL 变更本身也应纳入变更记录。

**迁移建议：**

1. 在测试环境验证证书签发、信任链、主机名校验、SASL 机制与 ACL 矩阵。
2. 生产按“增加新监听器/不删除旧监听器 → 逐台滚动重启 → 应用切换 → 验证 → 关闭旧监听器 → 逐台滚动重启”的顺序灰度；每一步保留回滚方案。
3. 加固完成后复测第 7 章全部验收项，并额外验证未授权客户端被拒绝、错误证书被拒绝、合法客户端访问成功。

### 10.4 JMX 与运维接口

- JMX 是管理员接口，默认未认证；不要通过 `JMX_PORT` 暴露到业务网络。
- 使用 JMX Exporter 时仅监听 `127.0.0.1` 或独立监控网段，并由防火墙限制 Prometheus 抓取来源；不要通过公网访问。
- 若必须远程 JMX，启用 `com.sun.management.jmxremote.authenticate=true` 与 TLS，并使用独立凭证；不要把 `authenticate=false`、`ssl=false` 带入生产。

---

## 11. 性能与容量

### 11.1 JVM 与操作系统

- Controller：`-Xms2G -Xmx2G` 作为起始值；若元数据对象极多（数十万分区、频繁 ACL/配置变更），观察 Old Gen 与 GC 停顿后提高到 4 GB，通常不需要更大。
- Broker：`-Xms8G -Xmx8G` 作为起始值；剩余内存留给 Page Cache。不要将 64 GB 中的大部分堆给 JVM——Kafka 的读写性能高度依赖操作系统 Page Cache。
- 默认 G1 GC 适用于大多数场景；通过 GC 日志与监控观察 Full GC/长停顿，再决定是否调整。不要在未压测情况下改 ZGC/Shenandoah 等收集器。
- `num.network.threads=8`、`num.io.threads=8`、`num.replica.fetchers=4` 为 16 vCPU/NVMe 的起始值；`num.io.threads` 建议不少于磁盘数量（多盘时可上调），`num.replica.fetchers` 在副本同步滞后且网络/CPU 有余量时上调；任何调整都需压测验证。
- 保持 `vm.swappiness=1`；关注 `iowait`、Page Cache 命中、磁盘队列深度与 NVMe 写入延迟。

### 11.2 存储与网络

- 使用本地 NVMe/SSD 或企业级块存储；禁止使用 NFS/CIFS 作为 `log.dirs`。
- 建议 XFS，挂载 `noatime`；为数据盘预留 ≥30% 余量，避免清理滞后和副本重建把磁盘打满。
- 10 GbE 起步；跨交换机/跨机柜时确认 RTT 与丢包。Kafka 副本流量与客户端流量共享 9092 端口，容量规划要计入副本复制（RF=3 写入放大）。
- Controller 元数据目录与 Broker 日志目录虽可共盘，但元数据写入对 fsync 延迟敏感；高负载集群应为 Controller 元数据提供独立低延迟卷或独立磁盘。

### 11.3 关键参数调整原则

- **消息大小**：默认 `message.max.bytes` 约 1 MB。若业务确实需要更大消息，需同步评估并调整 Topic 级 `max.message.bytes`、Broker 的 `replica.fetch.max.bytes`、以及消费者 `fetch.max.bytes` / `max.partition.fetch.bytes`；大消息会放大网络与 Page Cache 压力，优先通过拆分/压缩解决，不要随意设为几十 MB。
- **压缩**：优先在 Producer 端开启 `zstd` 或 `lz4`，Broker 保持 `compression.type=producer`，避免 Broker 二次解压再压缩。
- **批处理**：客户端适当设置 `linger.ms`（如 5～20 ms）与 `batch.size`，用少量延迟换取吞吐和压缩率；以业务延迟目标为准。
- **保留策略**：每个 Topic 显式设置 `retention.ms` 或 `retention.bytes`；`log.retention.hours=168` 只是默认值，不是容量规划替代品。
- **刷盘**：不要通过每条消息强制刷盘来“提升可靠性”；使用 `acks=all` + `min.insync.replicas=2` + `unclean.leader.election.enable=false`。

### 11.4 压测与基线

- 上线前在接近生产规格的环境或预生产集群使用 `kafka-producer-perf-test.sh`、`kafka-consumer-perf-test.sh` 做基准测试；4.4 工具参数以 `--help` 为准（部分旧参数已弃用或改名）。
- 压测需覆盖：目标吞吐与消息大小、`acks=all`、RF=3、消费者并发、单 Broker 下线时的降级表现、副本恢复时间、磁盘使用率增长、GC 与 p99 延迟。
- 记录压测结果作为容量水位和告警阈值依据；不要用单机无副本测试结果推算生产 RF=3 的容量。

---

## 12. 升级与回滚

### 12.1 版本约束

- Kafka 4.4 只支持 KRaft；不支持也没有 ZooKeeper 模式。
- 4.4.0 包含元数据变更，**集群元数据不支持降级**（官方升级文档明确说明）。
- **KIP-1170**：由 4.4.0 `kafka-storage.sh` 格式化的目录，只能由 4.4.0 或更高版本 Broker 使用，不能直接回退到 4.3.x 或更早版本。因此本集群后续回滚只能在 4.4.x 同版本系列内、且未 finalize 更高元数据版本之前进行。
- 后续升级（如 4.4.x 补丁或 4.5.x）前必须阅读目标版本的 Upgrade Notes 与 Release Notes；4.4 中部分行为变更/弃用项（如 `kafka-broker-api-versions.sh`、`broker.id`、旧版命令行参数）在后续大版本会继续收紧。

### 12.2 滚动升级（逐台、双进程）

以升级到 4.4.x 新补丁（例如 4.4.1）为例；新版本二进制先下载、校验、解压到 `/opt/kafka-<new-version>`，先不要切换 `/opt/kafka` 软链。由于配置位于 `/opt/kafka/config`（随软链指向当前版本目录），**切换软链前必须把自定义的两份 properties 复制到新版本目录的 `config` 下**，并保持属主与权限不变。

每台主机按以下步骤执行，**一次只操作一台主机**：

```bash
# 1) 确认集群健康：URP=0、ISR=3、Voter=3、Lag=0，无进行中的分区重分配
/opt/kafka/bin/kafka-topics.sh --bootstrap-server "$BOOTSTRAP" --describe --under-replicated-partitions
/opt/kafka/bin/kafka-metadata-quorum.sh --bootstrap-controller 10.2.1.137:9093 describe --status

# 2) 停本机 Broker，等待剩余副本承载流量（ISR 收缩到 2）
systemctl stop kafka-broker

# 3) 停本机 Controller，剩余 2/3 仲裁继续工作
systemctl stop kafka-controller

# 4) 复制配置到新版本目录，再切换二进制软链（先确认新版本目录已校验并解压）
install -d -o root -g root -m 0700 /opt/kafka-4.4.1/config
install -o root -g root -m 0600 \
  /opt/kafka-4.4.0/config/controller.properties \
  /opt/kafka-4.4.0/config/broker.properties \
  /opt/kafka-4.4.1/config/
# 确认新版本目录下两份配置与旧版本一致
diff -u /opt/kafka-4.4.0/config/controller.properties /opt/kafka-4.4.1/config/controller.properties
diff -u /opt/kafka-4.4.0/config/broker.properties /opt/kafka-4.4.1/config/broker.properties
ln -sfn /opt/kafka-4.4.1 /opt/kafka
ls -l /opt/kafka
ls -l /opt/kafka/config/controller.properties /opt/kafka/config/broker.properties
/opt/kafka/bin/kafka-topics.sh --version

# 5) 先启 Controller，确认 3 个 Voter、Lag=0
systemctl start kafka-controller
/opt/kafka/bin/kafka-metadata-quorum.sh --bootstrap-controller 10.2.1.138:9093 describe --status

# 6) 再启 Broker，确认注册、ISR 恢复为 3、URP=0
systemctl start kafka-broker
/opt/kafka/bin/kafka-topics.sh --bootstrap-server "$BOOTSTRAP" --describe --under-replicated-partitions
```

逐台重复，直到三台主机的 Controller 与 Broker 全部运行新版本。升级期间始终有 2 台主机完整在线，满足 1 台主机故障容限。

> 升级过程中不要在部分节点未完成时执行元数据版本 finalize；新版本 Broker/Controller 与旧版本混跑时只使用旧版本元数据格式。若使用自动配置管理工具，确保 `systemd` 单元仍指向 `/opt/kafka/bin/kafka-server-start.sh`（软链解析到当前版本），且新版本目录 `config` 下的两份自定义配置已就位。

### 12.3 完成升级（Finalize）

所有节点均运行新版本且验证健康后，按目标版本执行相应的特性升级。官方示例（目标 4.4）：

```bash
/opt/kafka/bin/kafka-features.sh \
  --bootstrap-server 10.2.1.137:9092,10.2.1.138:9092,10.2.1.139:9092 \
  upgrade --release-version 4.4
```

- 4.4.0 → 4.4.x 补丁升级：通常无需提升元数据版本，按目标版本升级说明确认；如无需 finalize，不执行额外 feature 升级。
- 升级到 4.5 等更高次版本：在所有节点升级到目标二进制并验证后，使用对应 `--release-version <目标版本>`；执行前确认 `kraft.version` 与 `metadata.version` 的当前状态，并保留恢复方案。
- Finalize 后不支持元数据降级；确认观察期无异常后再执行。

### 12.4 回滚

- **未 finalize 新元数据版本，且目标仍是 4.4.x**：可将 `/opt/kafka` 软链切回 `/opt/kafka-4.4.0`（或上一个 4.4.x 目录），旧版本目录的 `config` 下已保留原配置，无需重新复制；按 12.2 同样顺序逐台滚动重启回旧二进制；旧二进制必须与当前已格式化的存储目录版本兼容（同一 4.4 系列）。
- **已 finalize 更高元数据版本**：不支持回滚到旧版本，需向前修复或从备份/跨集群容灾恢复。
- **不能回滚到 4.3 及更早版本**：KIP-1170 存储目录版本下限 + 4.4 元数据变更，二者都禁止。
- 回滚前必须评估数据兼容性与客户端协议；不要只回滚部分节点后长期保持混合版本。

---

## 13. 上线检查清单

| 类别        | 检查项                                                       | 完成 |
| ----------- | ------------------------------------------------------------ | ---- |
| 基础环境    | 三台 Rocky Linux 9.9，主机名/hosts 正确，chrony 同步，SELinux Enforcing，firewalld 规则生效 | ☐    |
| 数据盘      | `/data` 独立 XFS 挂载、`noatime`，三节点容量满足公式，`/data/kafka/controller` 与 `/data/kafka/broker` 分离 | ☐    |
| Java / 安装 | OpenJDK 17，Kafka 4.4.0 官方包 SHA-512/GPG 校验通过，`/opt/kafka` 软链正确，全部目录属主 root:root、非 root 不可写 | ☐    |
| 配置        | 6 份配置 `node.id` 唯一；三台 `controller.quorum.bootstrap.servers` 一致；任何配置无静态 voters | ☐    |
| systemd     | 两个 unit 校验通过、daemon-reload 完成、三节点均 enabled，日志目录隔离 | ☐    |
| 动态仲裁    | 第 6 章按顺序执行；`kraft.version=1`；`CurrentVoters`=101/102/103；Lag=0；`directoryId` 已记录台账 | ☐    |
| Broker      | 3 个 Broker 注册成功；`list-endpoints` 显示正确 3 个 9092 端点 | ☐    |
| 验收        | 第 7 章 12 项验收全部通过，测试 Topic 已清理                 | ☐    |
| 监控备份    | JMX/日志/磁盘/仲裁/URP 告警已接入；`/data/kafka/logs` 纳入磁盘监控，`journald.conf` 的 `SystemMaxUse` 已设置；`/opt/kafka/config`、unit、Cluster ID、Controller 目录 ID 已备份 | ☐    |
| 安全        | 已确认网络隔离边界；如需对外/多租户访问，第 10 章加固已完成并复测 | ☐    |
| 文档        | 运维台账包含主机/IP/ID、Cluster ID、Controller `directoryId`、故障恢复流程、升级回滚流程与联系人 | ☐    |

---

## 14. 参考文档

- Apache Kafka 4.4 Downloads：<https://kafka.apache.org/downloads>
- Apache Kafka 4.4 KRaft 运维指南：<https://kafka.apache.org/44/operations/kraft/>
- Apache Kafka 4.4 升级指南：<https://kafka.apache.org/44/getting-started/upgrade>
- Apache Kafka 4.4 快速开始：<https://kafka.apache.org/44/getting-started/quickstart/>
- Apache Kafka 4.4 安全模型：<https://kafka.apache.org/44/security/security-model>
- Apache Kafka 4.4 授权与 ACL：<https://kafka.apache.org/44/security/authorization-and-acls>
- Apache Kafka 4.4.0 Release Notes：<https://www.apache.org/dist/kafka/4.4.0/RELEASE_NOTES.html>

> 本文档中的 Kafka 4.4.0 配置项、格式化参数、动态仲裁命令与安全模型结论均依据上述 Apache Kafka 4.4 官方文档核对；落地前仍建议结合企业内网实际的 Rocky Linux 9.9 小版本、存储/虚拟化平台与安全基线进行预生产验证。
