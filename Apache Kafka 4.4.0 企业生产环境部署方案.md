# Apache Kafka 4.4.0 企业生产环境部署方案

- 文档版本：V1.0
- 文档状态：待评审确认
- 操作系统：Rocky Linux 9.9
- Kafka 版本：4.4.0
- 部署模式：KRaft
- 部署架构：3 节点 Broker + Controller 分离进程
- Java：OpenJDK 17
- 部署方式：官方二进制包 + systemd

---

# 01. 项目建设目标

## 1.1 建设背景

企业后续需要建设统一消息中间件，为各业务系统提供实时消息传递和异步处理能力。

涉及系统：

- MES
- ERP
- OA
- HR
- PLM
- IoT
- 海康安防平台
- SeaTunnel
- Apache Doris
- 企业自研 Python / Java 服务

## 1.2 建设目标

1. 建设三节点 Kafka 高可用集群。
2. 采用 KRaft 模式，不依赖 ZooKeeper。
3. 实现消息多副本存储。
4. 支持多语言客户端接入。
5. 建立 Topic、用户、权限统一管理机制。
6. 支持后续 SeaTunnel、Doris 实时数据集成。
7. 建立监控、日志、故障恢复机制。

## 1.3 架构决策

现有 ZooKeeper 三节点集群继续保留，供现有系统使用。

新建 Kafka 4.4.0 KRaft 集群，不再依赖 ZooKeeper。

---

# 02. 集群架构设计

## 2.1 部署架构

采用三台物理服务器，每台部署两个独立进程：

- Kafka Broker
- KRaft Controller

Controller 与 Broker 使用独立配置、独立 JVM、独立 systemd 服务和独立数据目录。

注意：这种架构属于同机分离进程模式，不等于物理隔离的六节点架构。物理服务器故障仍会同时影响该节点的 Broker 和 Controller。

## 2.2 节点规划

| 项目 | kafka01 | kafka02 | kafka03 |
|---|---|---|---|
| OS | Rocky 9.9 | Rocky 9.9 | Rocky 9.9 |
| CPU | 16C | 16C | 16C |
| RAM | 64GB | 64GB | 64GB |
| Broker ID | 1 | 2 | 3 |
| Controller ID | 101 | 102 | 103 |
| Broker 端口 | 9092 | 9092 | 9092 |
| Controller 端口 | 9093 | 9093 | 9093 |

实际 IP 待确认：

| 主机名 | IP |
|---|---|
| kafka01 | IP01 |
| kafka02 | IP02 |
| kafka03 | IP03 |

## 2.3 架构示意

```text
                  Kafka KRaft Cluster

       ┌────────────┬────────────┬────────────┐
       │ kafka01    │ kafka02    │ kafka03    │
       ├────────────┼────────────┼────────────┤
       │ Broker 1   │ Broker 2   │ Broker 3   │
       │ Ctrl 101   │ Ctrl 102   │ Ctrl 103   │
       └────────────┴────────────┴────────────┘
                    │
              KRaft Quorum
                    │
       ┌────────────┴────────────┐
       │                         │
    Producer                  Consumer
       │                         │
       └────────────┬────────────┘
                    │
      MES / ERP / OA / IoT / SeaTunnel
                    │
                  Doris
```

---

# 03. 软件与目录规范

## 3.1 软件版本

| 软件 | 版本 |
|---|---|
| Rocky Linux | 9.9 |
| Apache Kafka | 4.4.0 |
| Java | OpenJDK 17 |
| 部署方式 | Binary |
| 服务管理 | systemd |
| 集群协议 | KRaft |

正式下载前检查 Apache 官方版本支持状态、SHA512 和 PGP 签名。

下载地址：

https://kafka.apache.org/community/downloads/

## 3.2 目录规范

程序目录：

```text
/opt/kafka/
├── bin/
├── config/
│   ├── controller.properties
│   └── broker.properties
└── logs/
```

数据目录：

```text
/data/kafka/
├── controller-meta/
└── broker-data/
```

注意：

- `/data` 必须对应独立数据盘。
- Controller 和 Broker 不允许共用数据目录。
- 每个节点的数据目录必须独立。
- 不要在已有数据目录上重复执行格式化。

## 3.3 Linux 运行用户

统一使用：

```text
kafka
```

创建用户：

```bash
useradd -r -m -s /sbin/nologin kafka
```

---

# 04. 系统环境准备

三台服务器分别执行。

## 4.1 检查操作系统

```bash
cat /etc/rocky-release
uname -r
```

## 4.2 检查主机名

```bash
hostnamectl
```

设置示例：

```bash
hostnamectl set-hostname kafka01
```

其他节点修改为 kafka02、kafka03。

## 4.3 检查 IP

```bash
ip -br addr
```

建议配置内部 DNS 或 `/etc/hosts`。

示例：

```text
IP01 kafka01
IP02 kafka02
IP03 kafka03
```

## 4.4 检查 Java

```bash
java -version
echo $JAVA_HOME
```

要求 Java 17 或更高版本。

## 4.5 检查磁盘

```bash
lsblk -f
df -hT
```

确认独立数据盘挂载。

## 4.6 检查 ZooKeeper

```bash
systemctl status zookeeper
jps -l
```

Kafka KRaft 不会连接 ZooKeeper。

现有 ZooKeeper 保持原状，不执行删除操作。

## 4.7 检查时间同步

```bash
timedatectl
chronyc tracking
```

建议时区：

```bash
timedatectl set-timezone Asia/Shanghai
```

三台服务器必须保持时间同步。

---

# 05. 安装 Kafka

## 5.1 下载

在 kafka01 下载：

```bash
cd /opt

wget https://dlcdn.apache.org/kafka/4.4.0/kafka_2.13-4.4.0.tgz
```

校验官方 SHA512 / PGP 签名。

## 5.2 解压

```bash
tar -xzf kafka_2.13-4.4.0.tgz

mv kafka_2.13-4.4.0 kafka
```

## 5.3 设置权限

```bash
chown -R kafka:kafka /opt/kafka
```

另外两台复制相同程序包。

---

# 06. 创建目录

三台执行：

```bash
mkdir -p /data/kafka/controller-meta
mkdir -p /data/kafka/broker-data
mkdir -p /opt/kafka/logs

chown -R kafka:kafka /data/kafka
chown -R kafka:kafka /opt/kafka
```

检查：

```bash
ls -ld /data/kafka/*
```

---

# 07. KRaft Controller 配置

配置文件：

```text
/opt/kafka/config/controller.properties
```

kafka01 示例：

```properties
process.roles=controller

node.id=101

listeners=CONTROLLER://IP01:9093

controller.listener.names=CONTROLLER

controller.quorum.bootstrap.servers=IP01:9093,IP02:9093,IP03:9093

listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT

inter.broker.listener.name=PLAINTEXT

metadata.log.dir=/data/kafka/controller-meta
```

kafka02：

```properties
process.roles=controller
node.id=102
listeners=CONTROLLER://IP02:9093
controller.listener.names=CONTROLLER
controller.quorum.bootstrap.servers=IP01:9093,IP02:9093,IP03:9093
listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT
inter.broker.listener.name=PLAINTEXT
metadata.log.dir=/data/kafka/controller-meta
```

kafka03：

```properties
process.roles=controller
node.id=103
listeners=CONTROLLER://IP03:9093
controller.listener.names=CONTROLLER
controller.quorum.bootstrap.servers=IP01:9093,IP02:9093,IP03:9093
listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT
inter.broker.listener.name=PLAINTEXT
metadata.log.dir=/data/kafka/controller-meta
```

---

# 08. Broker 配置

配置文件：

```text
/opt/kafka/config/broker.properties
```

kafka01：

```properties
process.roles=broker

node.id=1

listeners=PLAINTEXT://0.0.0.0:9092

advertised.listeners=PLAINTEXT://IP01:9092

inter.broker.listener.name=PLAINTEXT

controller.listener.names=CONTROLLER

listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT

controller.quorum.bootstrap.servers=IP01:9093,IP02:9093,IP03:9093

log.dirs=/data/kafka/broker-data

default.replication.factor=3

min.insync.replicas=2

offsets.topic.replication.factor=3

transaction.state.log.replication.factor=3

transaction.state.log.min.isr=2

unclean.leader.election.enable=false

num.partitions=3
```

kafka02、kafka03 修改：

| 节点 | node.id | advertised.listeners |
|---|---|---|
| kafka01 | 1 | IP01:9092 |
| kafka02 | 2 | IP02:9092 |
| kafka03 | 3 | IP03:9092 |

其余参数一致。

---

# 09. KRaft 集群初始化

## 9.1 生成 Cluster ID

在 kafka01：

```bash
/opt/kafka/bin/kafka-storage.sh random-uuid
```

记录统一的 Cluster ID。

## 9.2 生成 Controller Directory ID

生成三个不同 UUID：

```bash
/opt/kafka/bin/kafka-storage.sh random-uuid
/opt/kafka/bin/kafka-storage.sh random-uuid
/opt/kafka/bin/kafka-storage.sh random-uuid
```

分别分配给 Controller 101、102、103。

## 9.3 初始 Controller 列表

```text
101@IP01:9093:UUID01,102@IP02:9093:UUID02,103@IP03:9093:UUID03
```

## 9.4 格式化 Controller

每台使用同一个 Cluster ID 和初始 Controller 列表：

```bash
/opt/kafka/bin/kafka-storage.sh format \
  --cluster-id CLUSTER_ID \
  --initial-controllers "101@IP01:9093:UUID01,102@IP02:9093:UUID02,103@IP03:9093:UUID03" \
  --config /opt/kafka/config/controller.properties
```

每个 Controller Directory ID 必须与对应节点唯一匹配。

## 9.5 格式化 Broker

每台执行：

```bash
/opt/kafka/bin/kafka-storage.sh format \
  --cluster-id CLUSTER_ID \
  --config /opt/kafka/config/broker.properties
```

注意：

- 所有节点 Cluster ID 相同。
- Controller Directory ID 各自不同。
- 不要重复格式化。
- 不要在生产数据目录中执行初始化测试。

---

# 10. JVM 资源规划

每台服务器 16C / 64GB。

初始建议：

| 进程 | Heap |
|---|---|
| Controller | 2GB |
| Broker | 8GB |

Controller 和 Broker 分别使用独立 JVM。

实际内存应根据 ZooKeeper 占用、Kafka 吞吐量、Page Cache 和监控结果调整。

---

# 11. systemd 服务

## 11.1 Controller

创建：

```text
/etc/systemd/system/kafka-controller.service
```

```ini
[Unit]
Description=Apache Kafka KRaft Controller
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=kafka
Group=kafka

Environment="KAFKA_HEAP_OPTS=-Xms2G -Xmx2G"

ExecStart=/opt/kafka/bin/kafka-server-start.sh /opt/kafka/config/controller.properties

Restart=on-failure
RestartSec=10
LimitNOFILE=100000

[Install]
WantedBy=multi-user.target
```

## 11.2 Broker

创建：

```text
/etc/systemd/system/kafka-broker.service
```

```ini
[Unit]
Description=Apache Kafka Broker
After=network-online.target kafka-controller.service
Wants=network-online.target

[Service]
Type=simple
User=kafka
Group=kafka

Environment="KAFKA_HEAP_OPTS=-Xms8G -Xmx8G"

ExecStart=/opt/kafka/bin/kafka-server-start.sh /opt/kafka/config/broker.properties

Restart=on-failure
RestartSec=10
LimitNOFILE=100000

[Install]
WantedBy=multi-user.target
```

## 11.3 设置开机自启动

```bash
systemctl daemon-reload

systemctl enable kafka-controller
systemctl enable kafka-broker
```

---

# 12. 集群启动顺序

先启动三台 Controller：

```bash
systemctl start kafka-controller
```

检查：

```bash
systemctl status kafka-controller
```

确认三台 Controller 正常后，再启动三台 Broker：

```bash
systemctl start kafka-broker
```

检查：

```bash
systemctl status kafka-broker
```

查看日志：

```bash
journalctl -u kafka-controller -f
```

```bash
journalctl -u kafka-broker -f
```

---

# 13. 集群验证

## 13.1 Controller Quorum

```bash
/opt/kafka/bin/kafka-metadata-quorum.sh \
  --bootstrap-server IP01:9092 \
  describe --status
```

确认：

- LeaderId 正常。
- CurrentVoters 包含三个 Controller。
- Controller 仲裁正常。

## 13.2 Broker 验证

```bash
/opt/kafka/bin/kafka-broker-api-versions.sh \
  --bootstrap-server IP01:9092
```

## 13.3 创建测试 Topic

```bash
/opt/kafka/bin/kafka-topics.sh \
  --bootstrap-server IP01:9092 \
  --create \
  --topic kafka_test \
  --partitions 3 \
  --replication-factor 3
```

## 13.4 查看 Topic

```bash
/opt/kafka/bin/kafka-topics.sh \
  --bootstrap-server IP01:9092 \
  --describe \
  --topic kafka_test
```

## 13.5 生产消息

```bash
/opt/kafka/bin/kafka-console-producer.sh \
  --bootstrap-server IP01:9092 \
  --topic kafka_test
```

## 13.6 消费消息

```bash
/opt/kafka/bin/kafka-console-consumer.sh \
  --bootstrap-server IP01:9092 \
  --topic kafka_test \
  --from-beginning
```

---

# 14. 生产安全加固

正式投产前完成：

| 项目 | 要求 |
|---|---|
| SASL/SCRAM | 启用 |
| TLS | 启用 |
| ACL | 按业务系统隔离 |
| 网络隔离 | Broker 与 Controller 访问控制 |
| 账号管理 | 独立业务账号 |
| 密码管理 | 禁止明文存储在代码中 |
| 操作审计 | 保留管理操作记录 |

初期 PLAINTEXT 仅允许在隔离的测试网络中使用。

正式生产需要重新制定 Broker 和 Controller 的安全监听器配置。

---

# 15. Topic 命名规范

建议采用：

```text
系统.业务.事件
```

示例：

| Topic | 用途 |
|---|---|
| mes.production.event | MES 生产事件 |
| mes.quality.event | MES 品质事件 |
| erp.business.event | ERP 业务事件 |
| oa.workflow.event | OA 流程事件 |
| iot.device.event | IoT 设备事件 |
| hikvision.access.event | 海康门禁事件 |

Topic 创建时需要明确：

- 分区数量
- 副本数
- 消息保留时间
- 最大消息大小
- 消费者组
- 业务责任人

---

# 16. 客户端接入标准

Kafka 4.4.0 不要求所有客户端 SDK 与 Broker 完全同版本。

需要遵循 Kafka Protocol 兼容性要求。

建议：

| 开发语言 | 客户端 |
|---|---|
| Java | kafka-clients |
| Python | confluent-kafka |
| Go | franz-go |
| .NET | Confluent.Kafka |
| Node.js | KafkaJS |

客户端连接地址：

```text
IP01:9092,IP02:9092,IP03:9092
```

客户端只访问 Broker，不直接访问 Controller。

新项目应优先选择经过兼容性验证的客户端版本。

---

# 17. 消息可靠性标准

建议生产者：

```properties
acks=all
enable.idempotence=true
```

Broker：

```properties
default.replication.factor=3
min.insync.replicas=2
unclean.leader.election.enable=false
```

消费者：

- 使用独立 Consumer Group。
- 根据业务情况设置手动提交 Offset。
- 失败消息应有重试机制。
- 多次失败消息进入 DLQ（死信队列）。
- 业务处理需要具备幂等性。

---

# 18. 监控与运维

建议采用 Prometheus + Grafana。

重点监控：

| 类别 | 指标 |
|---|---|
| Broker | 存活、请求延迟 |
| Controller | Quorum、Leader |
| Topic | 分区、副本 |
| Consumer | Consumer Lag |
| JVM | Heap、GC |
| 磁盘 | 使用率、IO 延迟 |
| 网络 | 吞吐、连接数 |
| 消息 | Produce / Fetch 速率 |

磁盘容量应设置预警线。

---

# 19. 高可用测试

正式上线前执行：

| 测试 | 操作 | 预期 |
|---|---|---|
| Controller 故障 | 停止一个 Controller | 剩余两个维持仲裁 |
| Broker 故障 | 停止一个 Broker | 剩余两个继续服务 |
| 物理节点故障 | 关闭一个节点 | 剩余节点维持可用 |
| 节点恢复 | 启动故障节点 | 副本恢复同步 |
| 消息可靠性 | 持续生产消费 | 检查数据完整性 |

测试期间应确认三个副本均已同步，并记录每次故障测试的消息丢失、写入中断和恢复时间。

---

# 20. 正式投产验收标准

| 验收项目 | 验收要求 |
|---|---|
| 集群部署 | 3 Broker + 3 Controller |
| Controller | 三节点仲裁正常 |
| Broker | 三节点注册正常 |
| Topic | 三副本正常 |
| ISR | 正常情况下达到 3 |
| Producer | 消息写入成功 |
| Consumer | 消息读取成功 |
| 安全 | SASL/TLS/ACL 完成 |
| 监控 | 关键指标可见 |
| 故障测试 | 单节点故障测试通过 |
| 文档 | 配置及操作文档完整 |

---

# 21. 后续业务接入计划

第一阶段：

- 建立 Kafka 集群。
- 完成安全配置。
- 完成监控。

第二阶段：

- Java / Python 客户端接入。
- MES / ERP / OA 事件接入。
- 建立统一消息格式。

第三阶段：

- SeaTunnel 接入 Kafka。
- Doris Routine Load 接入 Kafka。
- 构建实时数仓链路。

第四阶段：

- 统一 Topic 管理。
- 消费者组管理。
- 业务消息治理。
- 生产运维规范。

---

# 22. 待确认事项

正式执行前必须补充：

| 项目 | 当前状态 |
|---|---|
| kafka01 实际 IP | 待确认 |
| kafka02 实际 IP | 待确认 |
| kafka03 实际 IP | 待确认 |
| 数据盘挂载点 | 待确认 |
| 数据盘容量 | 待确认 |
| Java 版本 | 待检查 |
| ZooKeeper JVM 内存占用 | 待检查 |
| Kafka 网络访问范围 | 待确认 |
| TLS 证书方案 | 待确认 |
| 消息保留时间 | 待确认 |
| 预计消息吞吐量 | 待确认 |

**最终架构决策：保留现有 ZooKeeper 三节点集群，新建 Kafka 4.4.0 KRaft 三节点集群。**

生产环境采用 Broker + Controller 双进程、同机部署，独立目录、独立 JVM 和独立 systemd 服务。

本文件为评审稿，完成上述待确认事项及安全配置后，再进入正式实施。
