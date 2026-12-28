# Apache Kafka 4.4.0 企业生产环境部署方案

- 文档版本：V2.0
- 文档状态：待评审确认
- 操作系统：Rocky Linux 9.9
- Kafka 版本：4.4.0
- 部署模式：KRaft（动态仲裁）
- 部署架构：3 节点 Broker + Controller 分离进程（同机双进程）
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

KRaft 仲裁采用**动态仲裁模式**（dynamic quorum），通过 `controller.quorum.bootstrap.servers` 发现仲裁成员，不使用静态 `controller.quorum.voters`。

---

# 02. 集群架构设计

## 2.1 部署架构

采用三台物理服务器，每台部署两个独立进程：

- Kafka Broker
- KRaft Controller

Controller 与 Broker 使用独立配置、独立 JVM、独立 systemd 服务和独立数据目录。

注意：这种架构属于同机分离进程模式，不等于物理隔离的六节点架构。物理服务器故障仍会同时影响该节点的 Broker 和 Controller。三台物理机应尽量分布在不同的机架、供电和网络域，避免单点故障同时影响多个节点。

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


03. 软件与目录规范
3.1 软件版本
软件	版本
Rocky Linux	9.9
Apache Kafka	4.4.0
Java	OpenJDK 17
部署方式	Binary
服务管理	systemd
集群协议	KRaft（动态仲裁）
正式下载前检查 Apache 官方版本支持状态、SHA512 和 PGP 签名。

下载地址：

https://kafka.apache.org/community/downloads/

三台节点必须使用完全相同的 Kafka 4.4.0 发行版。Kafka 4.4.0 引入的存储格式不向前兼容，Broker 版本不能低于格式化其目录时使用的 kafka-storage 工具版本。


3.2 目录规范
程序目录：

```text
/opt/kafka/
├── bin/
├── config/
│   ├── controller.properties
│   └── broker.properties
└── logs/
数据目录：
```

```text
/data/kafka/
├── controller-meta/
└── broker-data/
```

注意：

/data 必须对应独立数据盘。

Controller 和 Broker 不允许共用数据目录。

每个节点的数据目录必须独立。

不要在已有数据目录上重复执行格式化。


