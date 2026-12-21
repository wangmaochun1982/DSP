# Rocky Linux 9.9 部署 Apache DolphinScheduler 环境准备

## 1. 服务器基本信息

| 项目 | 配置 |
|---|---|
| 主机名 | dw-etl01 |
| 操作系统 | Rocky Linux 9.9 (Blue Onyx) |
| 内核版本 | 5.14.0-741.35.1.el9_9.x86_64 |
| CPU | 16 核 |
| 内存 | 31 GiB |
| Java | OpenJDK 17.0.21.1 |
| Java 安装路径 | /usr/lib/jvm/java-17-openjdk |
| 系统盘 | 152 GiB |
| 数据盘 | 500 GiB |
| SeaTunnel | 已安装 |
| Doris | 独立部署在 dw-doris01 |

## 2. 整体部署架构

本次计划在 Rocky Linux 9.9 上部署 Apache DolphinScheduler，与现有 Apache SeaTunnel 配合使用。

| 主机 | 组件 | 用途 |
|---|---|---|
| dw-etl01 | Apache DolphinScheduler | 工作流、任务调度 |
| dw-etl01 | Apache SeaTunnel | 数据抽取、转换、加载 |
| dw-etl01 | PostgreSQL | DolphinScheduler 元数据库 |
| dw-etl01 | ZooKeeper | 服务注册与协调 |
| dw-doris01 | Apache Doris | 数据仓库及 OLAP 存储 |

部署方式：单机伪集群部署。

DolphinScheduler 的 Master、Worker、API、Alert 服务部署在同一台 ETL 服务器，PostgreSQL 和 ZooKeeper 也部署在本机。

注意：单机伪集群不具备主机级高可用能力，后续可以扩展为多节点集群。

## 3. Java 环境检查

### 3.1 检查 Java 版本

```bash
java -version
```

实际结果：

```text
openjdk version "17.0.21.1" 2026-11-17 LTS
OpenJDK Runtime Environment (Red_Hat-17.0.21.1.2-2-LTS)
OpenJDK 64-Bit Server VM (Red_Hat-17.0.21.1.2-2-LTS)
```

### 3.2 检查 JAVA_HOME

```bash
echo $JAVA_HOME
which java
```

实际结果：

```text
/usr/lib/jvm/java-17-openjdk
/usr/lib/jvm/java-17-openjdk/bin/java
```

当前 Java 环境已经安装完成。

## 4. CPU、内存及磁盘检查

### 4.1 CPU

```bash
nproc
```

结果：

```text
16
```

### 4.2 内存

```bash
free -h
```

实际结果：

```text
               total        used        free      shared  buff/cache   available
Mem:            31Gi       1.1Gi        26Gi        15Mi       4.3Gi        29Gi
Swap:             0B          0B          0B
```

### 4.3 磁盘空间

```bash
df -hT
```

实际结果：

```text
Filesystem                  Type      Size  Used Avail Use% Mounted on
/dev/mapper/vg_sys-lv_root  xfs       152G   12G  141G   8% /
/dev/sda2                   xfs       960M  562M  399M  59% /boot
/dev/sda1                   vfat     1022M  7.7M 1015M   1% /boot/efi
/dev/mapper/vg_data-lv_data xfs       500G  3.6G  497G   1% /data
```

磁盘规划：

- `/opt`：软件安装目录。
- `/data`：数据库、调度平台及 ZooKeeper 持久化数据。

## 5. 安装基础软件依赖

执行安装命令：

```bash
dnf install -y \
  psmisc \
  net-tools \
  nc \
  lsof \
  wget \
  curl \
  tar \
  unzip \
  vim \
  rsync \
  chrony
```

执行结果：

```text
Dependencies resolved.
Nothing to do.
Complete!
```

所需基础软件包均已安装，无需重复安装。

## 6. SeaTunnel 环境检查

当前 SeaTunnel 已安装在：

```text
/opt/seatunnel
```

检查命令：

```bash
ls -lah /opt/seatunnel
```

现有目录结构：

```text
/opt/seatunnel
├── bin
├── cli
├── config
├── connectors
├── jobs
├── lib
├── plugins
├── resource-managers
├── starter
├── .mvn
├── LICENSE
├── NOTICE
└── README.md
```

本次 DolphinScheduler 部署不修改现有 SeaTunnel 安装目录及配置。

## 7. 数据库服务检查

检查 PostgreSQL：

```bash
systemctl status postgresql --no-pager
```

检查 MariaDB：

```bash
systemctl status mariadb --no-pager
```

当前结果：

```text
Unit postgresql.service could not be found.
Unit mariadb.service could not be found.
```

当前服务器尚未发现 PostgreSQL、MariaDB 对应的 systemd 服务。

后续计划：

- 安装 PostgreSQL，作为 DolphinScheduler 元数据库。
- 不需要为了本项目额外安装 MariaDB。

## 8. 网络端口检查

执行命令：

```bash
ss -lntp | grep -E ':(12345|5678|2181|3306|5432|8080)\b'
```

本次没有匹配到监听端口。

部署前仍需重新检查端口占用情况。

## 9. 主机名及网络检查

### 9.1 主机名

```bash
hostname
```

实际结果：

```text
dw-etl01
```

### 9.2 主机名解析

```bash
getent hosts dw-etl01
```

当前结果：

```text
::1             dw-etl01 localhost
```

当前主机名解析到 IPv6 回环地址 `::1`。

后续部署前需要确认服务器实际业务 IP，并修正主机名解析，避免 DolphinScheduler 和 ZooKeeper 使用回环地址作为服务注册地址。

查询实际 IP：

```bash
ip -br addr
ip route
```

查看 hosts：

```bash
cat /etc/hosts
```

编辑 hosts：

```bash
vim /etc/hosts
```

增加配置示例：

```text
10.x.x.x    dw-etl01
```

注意：`10.x.x.x` 必须替换为服务器实际业务 IP，不要直接使用示例地址。

验证：

```bash
getent hosts dw-etl01
ping -c 3 dw-etl01
```

### 9.3 SSH 服务

检查命令：

```bash
systemctl status sshd --no-pager
```

当前状态：

```text
Loaded: loaded (/usr/lib/systemd/system/sshd.service; enabled)
Active: active (running)
```

SSH 服务已启动，并且已经设置为开机启动。

## 10. 创建安装目录

### 10.1 创建目录

执行：

```bash
mkdir -p /opt/dolphinscheduler
mkdir -p /opt/zookeeper

mkdir -p /data/dolphinscheduler
mkdir -p /data/zookeeper
mkdir -p /data/postgresql
```

### 10.2 目录规划

| 目录 | 用途 |
|---|---|
| /opt/dolphinscheduler | DolphinScheduler 软件安装目录 |
| /opt/zookeeper | ZooKeeper 软件安装目录 |
| /data/dolphinscheduler | DolphinScheduler 持久化数据 |
| /data/zookeeper | ZooKeeper 数据 |
| /data/postgresql | PostgreSQL 数据 |

日志目录及服务运行账号将在具体安装阶段根据官方部署包和权限要求确定。

## 11. 当前环境准备情况

| 项目 | 状态 | 说明 |
|---|---|---|
| Rocky Linux 9.9 | 已完成 | Blue Onyx |
| OpenJDK 17 | 已完成 | Java 环境正常 |
| CPU / 内存 | 已完成 | 16 核 / 31 GiB |
| 系统盘 | 已完成 | 剩余 141 GiB |
| 数据盘 | 已完成 | 剩余 497 GiB |
| 基础软件依赖 | 已完成 | dnf 检查无待安装项目 |
| SeaTunnel | 已完成 | /opt/seatunnel |
| PostgreSQL | 待安装 | 尚未部署 |
| ZooKeeper | 待安装 | 尚未部署 |
| DolphinScheduler | 待安装 | 尚未部署 |
| 安装目录 | 已完成 | 已创建 |
| SSH 服务 | 已完成 | running / enabled |
| 主机名解析 | 待处理 | 当前解析为 ::1 |

## 12. 后续部署计划

按照以下顺序实施。

### 第一阶段：网络环境确认

1. 获取 dw-etl01 实际业务 IP。
2. 修正 `/etc/hosts`。
3. 确认主机名解析正确。
4. 检查服务器时间及时区。

### 第二阶段：安装 PostgreSQL

1. 确认 PostgreSQL 版本。
2. 安装 PostgreSQL。
3. 配置数据目录 `/data/postgresql`。
4. 创建 DolphinScheduler 专用数据库。
5. 创建专用数据库账号。
6. 配置监听地址及访问权限。
7. 设置开机启动。

### 第三阶段：安装 ZooKeeper

1. 确认 ZooKeeper 版本。
2. 下载并解压安装包。
3. 配置数据目录 `/data/zookeeper`。
4. 配置客户端端口。
5. 启动并验证服务。
6. 配置 systemd 开机启动。

### 第四阶段：安装 DolphinScheduler

1. 下载官方二进制发行包。
2. 解压到 `/opt/dolphinscheduler`。
3. 配置 Java 环境。
4. 配置 PostgreSQL 数据库连接。
5. 配置 ZooKeeper 注册中心。
6. 配置 Master、Worker、API、Alert。
7. 初始化数据库。

### 第五阶段：启动与验证

1. 启动 DolphinScheduler 服务。
2. 检查各组件运行状态。
3. 检查监听端口。
4. 登录 Web UI。
5. 创建 Shell 测试任务。
6. 创建 SeaTunnel 数据同步任务。
7. 验证 Doris 数据写入。

## 13. 后续常用检查命令

```bash
# 操作系统
cat /etc/rocky-release

# Java
java -version
echo "$JAVA_HOME"

# CPU
nproc

# 内存
free -h

# 磁盘
df -hT

# 网络
ip -br addr
ip route

# 主机名
hostname
getent hosts dw-etl01

# 端口
ss -lntp

# SSH
systemctl status sshd --no-pager

# SeaTunnel
ls -lah /opt/seatunnel
```

---

## 文档状态

- 当前阶段：Rocky Linux 9.9 系统环境准备已完成。
- 待处理事项：修正主机名解析。
- 下一步：安装 PostgreSQL。
- 部署主机：dw-etl01。
- 数据仓库主机：dw-doris01。
- 现有数据同步组件：Apache SeaTunnel。

**说明：所有组件的具体版本、配置文件和启动参数，以实际选定版本的 Apache 官方文档为准。**
