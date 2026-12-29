# Apache Doris 三节点集群安装部署手册

**文档版本：** V1.0  
**编写日期：** 2026-12-29  
**操作系统：** Rocky Linux 9.9  
**部署方式：** VMware 虚拟机  
**部署模式：** 三节点 Doris 集群  
**软件版本：** Apache Doris 4.1.5  
**部署架构：** 3 FE Follower + 3 BE  
**应用场景：** 企业级数据仓库、数据集成、OLAP 分析、FineReport BI

---

# 第一章 项目总体规划

## 1.1 集群部署架构

本项目采用三台 Doris 服务器组成完整集群。

每台服务器同时部署：

- FE（Frontend）：负责 SQL 接入、查询规划、元数据管理、集群管理。
- BE（Backend）：负责数据存储、计算执行、数据导入及查询处理。

采用 3 FE + 3 BE 混合部署模式。

| 项目 | Doris01 | Doris02 | Doris03 |
|---|---|---|---|
| 主机名称 | dw-doris01 | dw-doris02 | dw-doris03 |
| IP 地址 | 10.2.1.150 | 10.2.1.152 | 10.2.1.153 |
| 操作系统 | Rocky Linux 9.9 | Rocky Linux 9.9 | Rocky Linux 9.9 |
| CPU | 16 vCPU | 16 vCPU | 16 vCPU |
| 内存 | 64 GB | 64 GB | 64 GB |
| 系统盘 | 200 GB SSD | 200 GB SSD | 200 GB SSD |
| 数据盘 | 2～4 TB SSD/NVMe | 2～4 TB SSD/NVMe | 2～4 TB SSD/NVMe |
| FE | Follower | Follower | Follower |
| BE | BE01 | BE02 | BE03 |
| FE HTTP | 8030 | 8030 | 8030 |
| FE Query | 9030 | 9030 | 9030 |
| FE Edit Log | 9010 | 9010 | 9010 |
| FE RPC | 9020 | 9020 | 9020 |
| BE Heartbeat | 9050 | 9050 | 9050 |
| BE Service | 9060 | 9060 | 9060 |
| BE HTTP | 8040 | 8040 | 8040 |
| BE BRPC | 8060 | 8060 | 8060 |

注意：

1. `.151` 已规划给 `dw-etl01`，因此 Doris02 使用 `.152`。
2. 三台服务器必须配置相同的 Doris 软件版本。
3. 三台服务器必须使用相同的 FE、BE 端口规划。
4. 每台服务器的 `priority_networks` 必须匹配本机 IP。
5. 三台服务器必须保持时间同步。
6. 三台服务器之间必须保证网络互通。

## 1.2 Doris 集群角色说明

### FE 集群

采用 3 个 Follower 节点。

| 节点 | FE 角色 | 说明 |
|---|---|---|
| dw-doris01 | Follower | 初始启动节点，正常情况下参与 Master 选举 |
| dw-doris02 | Follower | 参与 Master 选举 |
| dw-doris03 | Follower | 参与 Master 选举 |

三个 FE 均保存完整元数据。

正常情况下只有一个 FE 担任 Master。

当 Master 故障时，剩余节点通过选举产生新的 Master。

三节点 FE 可以容忍一个 FE 节点故障，前提是剩余两个节点保持正常通信。

### BE 集群

采用三个 BE 节点。

| 节点 | BE 角色 | 说明 |
|---|---|---|
| dw-doris01 | BE01 | 数据存储及计算 |
| dw-doris02 | BE02 | 数据存储及计算 |
| dw-doris03 | BE03 | 数据存储及计算 |

数据默认采用三副本。

```sql
"replication_num" = "3"
```

三副本分别分布在三个 BE 节点上。

单个 BE 故障时，只要其他副本正常，数据仍然可以继续提供服务。

注意：三副本主要提供数据冗余和故障恢复能力，不代表所有情况下都能维持完整的写入能力。节点故障后的副本修复、负载及剩余磁盘空间必须纳入容量规划。

## 1.3 集群拓扑

```text
                   FineReport BI
                         |
                         |
                  SeaTunnel ETL
                  10.2.1.151
                         |
                         |
                  Doris FE 集群
                         |
          +--------------+--------------+
          |              |              |
          v              v              v
     dw-doris01     dw-doris02     dw-doris03
     10.2.1.150     10.2.1.152     10.2.1.153
          |              |              |
       FE + BE        FE + BE        FE + BE
          |              |              |
          +--------------+--------------+
                         |
                   Doris BE 集群
                         |
                  三副本数据存储
```

## 1.4 与原有两 VM 架构的区别

| 项目 | 原单节点 | 新三节点 |
|---|---|---|
| FE | 1 | 3 |
| BE | 1 | 3 |
| FE 高可用 | 不支持 | 支持 |
| BE 数据副本 | 1 | 3 |
| 单节点故障 | 整体不可用 | 具备故障容忍能力 |
| 数据存储 | 单机 | 分布式 |
| 数据冗余 | 无 | 三副本 |
| 扩展能力 | 有限 | 支持横向扩展 |

---

# 第二章 三节点统一目录规划

## 2.1 目录结构

继续沿用原单节点 Doris 的目录规范，三台服务器保持一致。

```text
/opt/doris/
├── fe/
│   ├── bin/
│   ├── conf/
│   ├── lib/
│   └── log/
│
├── be/
│   ├── bin/
│   ├── conf/
│   ├── lib/
│   └── log/
│
└── apache-doris-4.1.5-bin-x64.tar.gz

/data/doris/
├── fe/
│   └── doris-meta/
│
└── be/
    └── storage/
```

## 2.2 目录规范

| 用途 | 路径 |
|---|---|
| Doris 软件根目录 | `/opt/doris` |
| FE 程序 | `/opt/doris/fe` |
| BE 程序 | `/opt/doris/be` |
| FE 配置 | `/opt/doris/fe/conf/fe.conf` |
| BE 配置 | `/opt/doris/be/conf/be.conf` |
| FE 元数据 | `/data/doris/fe/doris-meta` |
| BE 数据 | `/data/doris/be/storage` |
| FE 日志 | `/opt/doris/fe/log` |
| BE 日志 | `/opt/doris/be/log` |

每台服务器的数据目录独立。

例如：

```text
dw-doris01：

/data/doris/fe/doris-meta
/data/doris/be/storage

dw-doris02：

/data/doris/fe/doris-meta
/data/doris/be/storage

dw-doris03：

/data/doris/fe/doris-meta
/data/doris/be/storage
```

注意：

- 三台服务器不能共用 FE 元数据目录。
- 三台服务器不能共用 BE storage 目录。
- 不允许将三台服务器的 FE 元数据放在同一个共享目录。
- 每台服务器都使用独立的数据盘。

---

# 第三章 Rocky Linux 三节点基础环境

以下步骤需要在三台服务器分别执行。

## 3.1 检查操作系统

```bash
cat /etc/rocky-release

uname -r

lscpu

free -h

lsblk

df -hT

ip addr
```

检查 CPU：

```bash
lscpu | grep -E 'Architecture|CPU\(s\)|Model name'
```

检查 AVX2：

```bash
grep -m 1 -o avx2 /proc/cpuinfo
```

注意：如果使用 Doris AVX2 版本，三台 VMware 虚拟机均必须支持 AVX2。否则应统一使用官方对应的 no-avx2 发行包。

## 3.2 设置主机名称

### Doris01

```bash
hostnamectl set-hostname dw-doris01
```

### Doris02

```bash
hostnamectl set-hostname dw-doris02
```

### Doris03

```bash
hostnamectl set-hostname dw-doris03
```

检查：

```bash
hostnamectl
```

## 3.3 配置 hosts

三台服务器均配置相同的 hosts：

```bash
cat >> /etc/hosts <<'EOF'
10.2.1.150 dw-doris01
10.2.1.152 dw-doris02
10.2.1.153 dw-doris03
10.2.1.151 dw-etl01
EOF
```

验证：

```bash
ping -c 3 dw-doris01

ping -c 3 dw-doris02

ping -c 3 dw-doris03
```

## 3.4 设置时区及时间同步

三台服务器统一设置：

```bash
timedatectl set-timezone Asia/Taipei

dnf install -y chrony

systemctl enable --now chronyd

timedatectl

chronyc sources -v
```

生产环境建议统一使用企业内部 NTP。

例如：

```text
10.1.1.15
```

配置：

```bash
vim /etc/chrony.conf
```

根据企业 NTP 实际情况增加：

```conf
server 10.1.1.15 iburst
```

重启：

```bash
systemctl restart chronyd

chronyc sources -v
```

## 3.5 安装基础工具

三台服务器均执行：

```bash
dnf update -y

dnf install -y \
wget \
curl \
tar \
unzip \
vim \
net-tools \
bind-utils \
lsof \
sysstat \
iotop \
htop \
psmisc \
rsync \
jq \
git \
gcc \
gcc-c++ \
make \
numactl \
numactl-libs \
libaio \
libnsl \
python3 \
openssh-server \
openssh-clients \
java-17-openjdk-devel
```

## 3.6 配置 JDK 17

检查：

```bash
java -version

javac -version

readlink -f $(which java)
```

统一配置：

```bash
cat > /etc/profile.d/java.sh <<'EOF'
export JAVA_HOME=/usr/lib/jvm/java-17-openjdk
export PATH=$JAVA_HOME/bin:$PATH
export TZ=Asia/Taipei
EOF

source /etc/profile.d/java.sh
```

验证：

```bash
echo $JAVA_HOME

java -version
```

## 3.7 配置系统参数

三台服务器均执行：

```bash
cat > /etc/sysctl.d/99-doris.conf <<'EOF'
vm.max_map_count = 2000000
vm.swappiness = 10
fs.file-max = 2097152
net.core.somaxconn = 65535
EOF

sysctl --system
```

配置文件句柄：

```bash
cat > /etc/security/limits.d/99-doris.conf <<'EOF'
doris soft nofile 1000000
doris hard nofile 1000000
doris soft nproc 65535
doris hard nproc 65535
EOF
```

检查：

```bash
ulimit -n

cat /proc/sys/fs/file-max
```

注意：通过 systemd 启动 Doris 时，还需要在 systemd 服务中设置 `LimitNOFILE`，不能仅依赖 limits.conf。

## 3.8 关闭 Swap

Doris 生产环境建议避免内存交换。

执行前确认虚拟机内存资源充足：

```bash
swapoff -a
```

编辑：

```bash
vim /etc/fstab
```

将 swap 对应行注释。

检查：

```bash
free -h

swapon --show
```

## 3.9 配置防火墙

生产环境建议保留 firewalld，通过来源 IP 限制 Doris 集群内部端口。

不要直接无条件关闭防火墙。

如果当前测试环境已经统一由上层网络防火墙管理，可以按企业安全策略处理。

## 3.10 建立 Doris 运行用户

三台服务器均执行：

```bash
groupadd doris

useradd -g doris -m -s /bin/bash doris

passwd doris
```

检查：

```bash
id doris
```

---

# 第四章 三节点 Doris 目录创建

以下命令在三台服务器分别执行。

## 4.1 创建软件目录

```bash
mkdir -p /opt/doris

mkdir -p /data/doris/fe/doris-meta

mkdir -p /data/doris/be/storage

mkdir -p /opt/doris/fe/log

mkdir -p /opt/doris/be/log
```

## 4.2 设置目录权限

```bash
chown -R doris:doris /opt/doris

chown -R doris:doris /data/doris

chmod -R 750 /opt/doris

chmod -R 750 /data/doris
```

检查：

```bash
ls -ld /opt/doris

ls -ld /data/doris

ls -ld /data/doris/fe/doris-meta

ls -ld /data/doris/be/storage
```

所有目录应属于：

```text
doris:doris
```

---

# 第五章 Doris 软件安装

## 5.1 下载 Doris 4.1.5

三台服务器均需要安装相同版本。

切换用户：

```bash
su - doris
```

进入：

```bash
cd /opt/doris
```

下载：

```bash
wget https://apache-doris-downloads.oss-accelerate.aliyuncs.com/apache-doris-4.1.5-bin-x64.tar.gz
```

如果使用 no-avx2 版本，应统一替换成官方对应的发行包。

官方下载：

https://doris.apache.org/download/

## 5.2 安装包校验

正式部署前校验 SHA-512 或官方签名。

```bash
sha512sum -c apache-doris-4.1.5-bin-x64.tar.gz.sha512
```

实际校验文件名称及格式以官方发行页面为准。

## 5.3 检查安装包

```bash
tar -tzf apache-doris-4.1.5-bin-x64.tar.gz | head -30
```

## 5.4 解压安装包

为避免重复解压覆盖已有数据，建议在临时目录中操作。

```bash
mkdir -p /opt/doris/package

tar -xzf apache-doris-4.1.5-bin-x64.tar.gz \
-C /opt/doris/package
```

检查：

```bash
find /opt/doris/package -maxdepth 4 \
-type d \( -name fe -o -name be \)
```

根据实际解压路径，将 FE 和 BE 程序目录移动到统一位置。

例如：

```bash
mv /opt/doris/package/apache-doris-4.1.5-bin-x64/fe \
/opt/doris/

mv /opt/doris/package/apache-doris-4.1.5-bin-x64/be \
/opt/doris/
```

注意：如果实际顶层目录名称不同，应以实际解压结果为准。

检查：

```bash
ls -l /opt/doris/

ls -l /opt/doris/fe

ls -l /opt/doris/be
```

## 5.5 创建环境变量

三台服务器均为 doris 用户配置：

```bash
cat >> ~/.bash_profile <<'EOF'

export JAVA_HOME=/usr/lib/jvm/java-17-openjdk
export DORIS_HOME=/opt/doris
export PATH=$JAVA_HOME/bin:$DORIS_HOME/fe/bin:$DORIS_HOME/be/bin:$PATH

EOF

source ~/.bash_profile
```

检查：

```bash
echo $DORIS_HOME

java -version
```

## 5.6 目录权限检查

root 用户执行：

```bash
chown -R doris:doris /opt/doris

chown -R doris:doris /data/doris
```

---

# 第六章 配置三节点 FE 集群

## 6.1 FE 配置原则

三个 FE 节点必须：

- 使用相同的 FE 端口。
- 使用相同的 Doris 软件版本。
- 使用独立的本地元数据目录。
- 配置各自的本机网络地址。
- 使用相同的集群基础配置。

FE 角色由 Doris 集群自动管理，不需要在配置文件中强制指定 Master。

## 6.2 FE 端口规划

| 配置项 | 端口 | 用途 |
|---|---:|---|
| http_port | 8030 | FE HTTP |
| rpc_port | 9020 | FE RPC |
| query_port | 9030 | MySQL 协议 |
| edit_log_port | 9010 | FE 元数据日志同步 |

## 6.3 Doris01 FE 配置

服务器：

```text
dw-doris01
10.2.1.150
```

编辑：

```bash
su - doris

cp /opt/doris/fe/conf/fe.conf \
/opt/doris/fe/conf/fe.conf.bak

vim /opt/doris/fe/conf/fe.conf
```

配置：

```conf
# Java
JAVA_HOME=/usr/lib/jvm/java-17-openjdk

# Network
priority_networks = 10.2.1.150/24

# FE metadata
meta_dir = /data/doris/fe/doris-meta

# FE ports
http_port = 8030
rpc_port = 9020
query_port = 9030
edit_log_port = 9010
```

## 6.4 Doris02 FE 配置

服务器：

```text
dw-doris02
10.2.1.152
```

编辑：

```bash
su - doris

cp /opt/doris/fe/conf/fe.conf \
/opt/doris/fe/conf/fe.conf.bak

vim /opt/doris/fe/conf/fe.conf
```

配置：

```conf
JAVA_HOME=/usr/lib/jvm/java-17-openjdk

priority_networks = 10.2.1.152/24

meta_dir = /data/doris/fe/doris-meta

http_port = 8030
rpc_port = 9020
query_port = 9030
edit_log_port = 9010
```

## 6.5 Doris03 FE 配置

服务器：

```text
dw-doris03
10.2.1.153
```

编辑：

```bash
su - doris

cp /opt/doris/fe/conf/fe.conf \
/opt/doris/fe/conf/fe.conf.bak

vim /opt/doris/fe/conf/fe.conf
```

配置：

```conf
JAVA_HOME=/usr/lib/jvm/java-17-openjdk

priority_networks = 10.2.1.153/24

meta_dir = /data/doris/fe/doris-meta

http_port = 8030
rpc_port = 9020
query_port = 9030
edit_log_port = 9010
```

## 6.6 FE JVM 内存配置

三台 FE 均建议先检查发行包现有 JVM 参数。

```bash
grep -nE 'JAVA_OPTS|Xms|Xmx' \
/opt/doris/fe/conf/fe.conf
```

建议初始 Heap：

```text
-Xms8g
-Xmx8g
```

如果后续元数据规模、数据库数量、分区数量和连接并发增长，可以根据监控调整。

不要直接删除发行包原有 JVM 参数。

## 6.7 检查 FE 配置

三台分别执行：

```bash
grep -E \
'priority_networks|meta_dir|http_port|rpc_port|query_port|edit_log_port|JAVA_HOME' \
/opt/doris/fe/conf/fe.conf
```

确认：

- Doris01 使用 `.150`。
- Doris02 使用 `.152`。
- Doris03 使用 `.153`。
- 三台 FE 的端口一致。
- 三台 meta_dir 均指向各自本地目录。

---

# 第七章 FE 集群初始化及节点加入

本章必须按照顺序执行。

## 7.1 启动 Doris01 FE

首先启动 Doris01，初始化 FE 集群。

```bash
su - doris

cd /opt/doris/fe/bin

./start_fe.sh --daemon
```

检查进程：

```bash
ps -ef | grep -E 'PaloFe|doris'
```

检查端口：

```bash
ss -lntp | grep -E '8030|9010|9020|9030'
```

检查日志：

```bash
tail -100 /opt/doris/fe/log/fe.log

tail -100 /opt/doris/fe/log/fe.out
```

## 7.2 验证 Doris01 FE

安装 MariaDB 客户端：

```bash
dnf install -y mariadb
```

连接：

```bash
mysql -h 10.2.1.150 -P 9030 -uroot
```

执行：

```sql
SHOW FRONTENDS;
```

预期：

```text
Host          Role       IsMaster    Alive    Join
10.2.1.150    FOLLOWER   true        true     true
```

实际字段顺序以 Doris 返回结果为准。

确认：

- Join = true
- Alive = true
- IsMaster = true

## 7.3 注册 Doris02 FE

在 Doris01 上连接：

```bash
mysql -h 10.2.1.150 -P 9030 -uroot
```

执行：

```sql
ALTER SYSTEM ADD FOLLOWER "10.2.1.152:9010";
```

检查：

```sql
SHOW FRONTENDS;
```

确认第二个 FE 已注册。

## 7.4 启动 Doris02 FE

在 Doris02 执行：

```bash
su - doris

cd /opt/doris/fe/bin

./start_fe.sh \
--helper 10.2.1.150:9010 \
--daemon
```

首次启动必须指定 helper，用
