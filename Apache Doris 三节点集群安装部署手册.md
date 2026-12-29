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

首次启动必须指定 helper，用于从已有 FE 节点同步元数据。

后续正常重启不需要再指定 helper。

检查：

```bash
ps -ef | grep -E 'PaloFe|doris'

ss -lntp | grep -E '8030|9010|9020|9030'

tail -100 /opt/doris/fe/log/fe.log
```

## 7.5 验证 Doris02 FE

在 Doris01 或 Doris02 连接：

```bash
mysql -h 10.2.1.150 -P 9030 -uroot
```

执行：

```sql
SHOW FRONTENDS;
```

预期两个 FE：

```text
10.2.1.150    FOLLOWER
10.2.1.152    FOLLOWER
```

两台均应：

```text
Alive = true
Join = true
```

## 7.6 注册 Doris03 FE

连接 FE：

```bash
mysql -h 10.2.1.150 -P 9030 -uroot
```

执行：

```sql
ALTER SYSTEM ADD FOLLOWER "10.2.1.153:9010";
```

检查：

```sql
SHOW FRONTENDS;
```

## 7.7 启动 Doris03 FE

在 Doris03 执行：

```bash
su - doris

cd /opt/doris/fe/bin

./start_fe.sh \
--helper 10.2.1.150:9010 \
--daemon
```

检查：

```bash
ps -ef | grep -E 'PaloFe|doris'

ss -lntp | grep -E '8030|9010|9020|9030'

tail -100 /opt/doris/fe/log/fe.log
```

## 7.8 验证三节点 FE 集群

任意 FE 节点连接：

```bash
mysql -h 10.2.1.150 -P 9030 -uroot
```

执行：

```sql
SHOW FRONTENDS;
```

预期：

| Host | Role | Alive | Join |
|---|---|---|---|
| 10.2.1.150 | FOLLOWER | true | true |
| 10.2.1.152 | FOLLOWER | true | true |
| 10.2.1.153 | FOLLOWER | true | true |

同时确认：

- 只有一个节点 IsMaster=true。
- 其他两个节点 IsMaster=false。
- 三个节点均 Alive=true。
- 三个节点均 Join=true。

FE 集群部署完成。

---

# 第八章 配置三节点 BE 集群

## 8.1 BE 端口规划

| 配置项 | 端口 | 用途 |
|---|---:|---|
| heartbeat_service_port | 9050 | BE 心跳 |
| be_port | 9060 | BE 服务 |
| webserver_port | 8040 | BE HTTP |
| brpc_port | 8060 | BE BRPC |

## 8.2 Doris01 BE 配置

服务器：

```text
dw-doris01
10.2.1.150
```

编辑：

```bash
su - doris

cp /opt/doris/be/conf/be.conf \
/opt/doris/be/conf/be.conf.bak

vim /opt/doris/be/conf/be.conf
```

配置：

```conf
JAVA_HOME=/usr/lib/jvm/java-17-openjdk

priority_networks = 10.2.1.150/24

storage_root_path = /data/doris/be/storage

be_port = 9060
webserver_port = 8040
heartbeat_service_port = 9050
brpc_port = 8060
```

## 8.3 Doris02 BE 配置

服务器：

```text
dw-doris02
10.2.1.152
```

配置：

```conf
JAVA_HOME=/usr/lib/jvm/java-17-openjdk

priority_networks = 10.2.1.152/24

storage_root_path = /data/doris/be/storage

be_port = 9060
webserver_port = 8040
heartbeat_service_port = 9050
brpc_port = 8060
```

## 8.4 Doris03 BE 配置

服务器：

```text
dw-doris03
10.2.1.153
```

配置：

```conf
JAVA_HOME=/usr/lib/jvm/java-17-openjdk

priority_networks = 10.2.1.153/24

storage_root_path = /data/doris/be/storage

be_port = 9060
webserver_port = 8040
heartbeat_service_port = 9050
brpc_port = 8060
```

## 8.5 BE JVM 内存配置

BE 的 JVM 参数应根据 4.1.5 发行包现有配置调整。

检查：

```bash
grep -nE 'JAVA_OPTS|Xms|Xmx' \
/opt/doris/be/conf/be.conf
```

BE 主要计算和存储进程使用原生内存，不能简单按照 FE 的 JVM Heap 分配。

初期建议：

- BE JVM Heap：根据发行包默认配置及实际需要调整。
- BE 内存：预留足够空间给系统、Page Cache 和查询执行。
- 不要将 64 GB 内存全部分配给 JVM。
- 通过 Doris 运行监控持续观察内存使用情况。

## 8.6 检查 BE 数据目录

三台均执行：

```bash
ls -ld /data/doris/be/storage

df -hT /data/doris

chown -R doris:doris /data/doris/be

chmod 750 /data/doris/be/storage
```

## 8.7 启动 Doris01 BE

```bash
su - doris

cd /opt/doris/be/bin

./start_be.sh --daemon
```

检查：

```bash
ps -ef | grep doris_be

ss -lntp | grep -E '8040|8050|8060|9050|9060'

tail -100 /opt/doris/be/log/be.log

tail -100 /opt/doris/be/log/be.out
```

注意：端口检查以实际配置为准，未配置的端口不需要开放。

## 8.8 注册 Doris01 BE

连接 FE：

```bash
mysql -h 10.2.1.150 -P 9030 -uroot
```

执行：

```sql
ALTER SYSTEM ADD BACKEND "10.2.1.150:9050";
```

检查：

```sql
SHOW BACKENDS;
```

## 8.9 启动 Doris02 BE

在 Doris02：

```bash
su - doris

cd /opt/doris/be/bin

./start_be.sh --daemon
```

检查：

```bash
ps -ef | grep doris_be

ss -lntp | grep -E '8040|8060|9050|9060'

tail -100 /opt/doris/be/log/be.log
```

## 8.10 注册 Doris02 BE

连接 FE：

```bash
mysql -h 10.2.1.150 -P 9030 -uroot
```

执行：

```sql
ALTER SYSTEM ADD BACKEND "10.2.1.152:9050";
```

检查：

```sql
SHOW BACKENDS;
```

## 8.11 启动 Doris03 BE

在 Doris03：

```bash
su - doris

cd /opt/doris/be/bin

./start_be.sh --daemon
```

检查：

```bash
ps -ef | grep doris_be

ss -lntp | grep -E '8040|8060|9050|9060'

tail -100 /opt/doris/be/log/be.log
```

## 8.12 注册 Doris03 BE

连接 FE：

```bash
mysql -h 10.2.1.150 -P 9030 -uroot
```

执行：

```sql
ALTER SYSTEM ADD BACKEND "10.2.1.153:9050";
```

检查：

```sql
SHOW BACKENDS;
```

## 8.13 验证三节点 BE 集群

执行：

```sql
SHOW BACKENDS;
```

预期：

| Backend | Host | Alive |
|---|---|---|
| BE01 | 10.2.1.150 | true |
| BE02 | 10.2.1.152 | true |
| BE03 | 10.2.1.153 | true |

重点检查：

- Alive = true
- TabletNum 正常
- UsedCapacity 正常
- AvailCapacity 正常
- HeartbeatPort 正常
- LastHeartbeat 正常

至此，三节点 Doris FE + BE 集群部署完成。

---

# 第九章 Doris 三副本配置

## 9.1 副本规划

三台 BE 均正常后，业务表采用三副本。

```sql
"replication_num" = "3"
```

副本分布：

```text
                 Doris 数据表
                      |
           +----------+----------+
           |          |          |
           v          v          v
        BE01       BE02       BE03
       副本1      副本2      副本3
     10.2.1.150  10.2.1.152  10.2.1.153
```

注意：

三副本意味着同一数据需要在三个 BE 上分别存储，因此实际可用存储容量不能简单按照三台磁盘容量相加计算。

例如：

| 项目 | 容量 |
|---|---:|
| BE01 数据盘 | 2 TB |
| BE02 数据盘 | 2 TB |
| BE03 数据盘 | 2 TB |
| 物理总容量 | 6 TB |
| 理论三副本逻辑容量 | 约 2 TB |

以上仅为理想化估算，还需扣除系统保留空间、数据膨胀、临时空间和副本修复预留空间。

## 9.2 创建测试数据库

连接：

```bash
mysql -h 10.2.1.150 -P 9030 -uroot
```

创建：

```sql
CREATE DATABASE IF NOT EXISTS ods_test;
```

## 9.3 创建三副本测试表

```sql
USE ods_test;

CREATE TABLE test_user
(
    id BIGINT,
    user_name VARCHAR(100),
    create_time DATETIME
)
DUPLICATE KEY(id)
DISTRIBUTED BY HASH(id) BUCKETS 3
PROPERTIES
(
    "replication_num" = "3"
);
```

注意：

1. 三个 BE 节点的情况下，测试表使用 3 个 Bucket。
2. `replication_num=3` 表示三个副本。
3. Bucket 数量与副本数量不是同一个概念。
4. 正式业务表的 Bucket 数量应结合数据量、并发及查询特征规划。

## 9.4 插入测试数据

```sql
INSERT INTO ods_test.test_user VALUES
(1,'test001',NOW()),
(2,'test002',NOW()),
(3,'test003',NOW()),
(4,'test004',NOW()),
(5,'test005',NOW());
```

查询：

```sql
SELECT * FROM ods_test.test_user;
```

统计：

```sql
SELECT COUNT(*) FROM ods_test.test_user;
```

## 9.5 检查 Tablet 副本

```sql
SHOW TABLETS FROM ods_test.test_user;
```

根据返回的 Tablet ID 查询副本状态：

```sql
ADMIN SHOW REPLICA STATUS FROM ods_test.test_user;
```

检查副本是否正常。

也可以检查：

```sql
SHOW BACKENDS;
```

确保三个 BE 均正常。

## 9.6 修改数据库默认副本数

如果希望后续创建的表默认使用三副本，可以在确认当前 Doris 版本支持的情况下设置：

```sql
ADMIN SET FRONTEND CONFIG ("default_replication_num" = "3");
```

检查配置：

```sql
ADMIN SHOW FRONTEND CONFIG LIKE 'default_replication_num';
```

注意：默认副本数只影响后续新建表的默认行为，不会自动修改已有表的副本数。

生产环境建议在建表 DDL 中明确写出：

```sql
"replication_num" = "3"
```

避免依赖隐式默认配置。

---

# 第十章 Doris 账号及 ETL 连接

## 10.1 创建 ETL 用户

由管理员连接 FE：

```bash
mysql -h 10.2.1.150 -P 9030 -uroot
```

创建账号：

```sql
CREATE USER 'etl_user'@'10.2.1.151'
IDENTIFIED BY '替换为强密码';
```

授权：

```sql
GRANT SELECT_PRIV, LOAD_PRIV, CREATE_PRIV
ON ods_test.*
TO 'etl_user'@'10.2.1.151';
```

根据实际业务再补充需要的权限。

## 10.2 SeaTunnel 连接地址

原有 SeaTunnel 主机：

```text
dw-etl01
10.2.1.151
```

建议使用 FE 地址作为连接入口。

```text
10.2.1.150:9030
```

或者：

```text
10.2.1.152:9030
```

或者：

```text
10.2.1.153:9030
```

FE 节点可以接收 SQL 请求。

如果希望实现客户端入口高可用，建议后续在三台 FE 前增加 HAProxy、Keepalived 或企业负载均衡设备。

不要在业务程序中将一个 FE 的 IP 当作永远不会故障的固定入口。

## 10.3 SeaTunnel Doris Sink

原有 SeaTunnel Doris Sink 配置中的：

```hocon
fenodes = "10.2.1.150:8030"
```

可以先继续使用。

但正式生产环境建议通过统一的负载均衡入口访问 FE HTTP 服务，并确认该入口支持 Doris Stream Load 所需的 HTTP 重定向及认证流程。

---

# 第十一章 三节点网络及防火墙规划

## 11.1 FE 端口

| 端口 | 用途 | 访问来源 |
|---|---|---|
| 8030 | FE HTTP | ETL、BI、管理网段 |
| 9030 | FE MySQL | ETL、BI、管理网段 |
| 9010 | FE Edit Log | 三台 Doris 互通 |
| 9020 | FE RPC | 三台 Doris 互通 |

## 11.2 BE 端口

| 端口 | 用途 | 访问来源 |
|---|---|---|
| 8040 | BE HTTP | FE、ETL、管理网段 |
| 9050 | BE Heartbeat | FE 与 BE 集群内部 |
| 9060 | BE Service | Doris 集群内部 |
| 8060 | BE BRPC | Doris 集群内部 |

## 11.3 Doris 集群内部通信

三台 Doris 服务器之间必须开放对应的 FE、BE 内部通信端口。

至少需要确认：

```text
9010
9020
8030
9030
8040
9050
9060
8060
```

端口是否需要跨节点开放，应按照实际 Doris 组件通信关系及安全策略配置。

不要仅开放 9030 就认为 Doris 集群已经具备完整通信能力。

## 11.4 Doris01 防火墙规则示例

以下仅为示例，实际按企业安全策略执行。

```bash
firewall-cmd --permanent \
--add-rich-rule='rule family="ipv4" source address="10.2.1.0/24" port port="9010" protocol="tcp" accept'

firewall-cmd --permanent \
--add-rich-rule='rule family="ipv4" source address="10.2.1.0/24" port port="9020" protocol="tcp" accept'

firewall-cmd --permanent \
--add-rich-rule='rule family="ipv4" source address="10.2.1.0/24" port port="9030" protocol="tcp" accept'

firewall-cmd --permanent \
--add-rich-rule='rule family="ipv4" source address="10.2.1.0/24" port port="8030" protocol="tcp" accept'

firewall-cmd --permanent \
--add-rich-rule='rule family="ipv4" source address="10.2.1.0/24" port port="8040" protocol="tcp" accept'

firewall-cmd --permanent \
--add-rich-rule='rule family="ipv4" source address="10.2.1.0/24" port port="9050" protocol="tcp" accept'

firewall-cmd --permanent \
--add-rich-rule='rule family="ipv4" source address="10.2.1.0/24" port port="9060" protocol="tcp" accept'

firewall-cmd --permanent \
--add-rich-rule='rule family="ipv4" source address="10.2.1.0/24" port port="8060" protocol="tcp" accept'

firewall-cmd --reload
```

Doris02、Doris03 根据同样的规则配置。

正式生产环境应将来源网段收窄为 Doris 集群、ETL、BI 和授权管理网段。

---

# 第十二章 Doris 集群启停管理

## 12.1 FE 启动

每台分别执行：

```bash
su - doris

/opt/doris/fe/bin/start_fe.sh --daemon
```

## 12.2 BE 启动

每台分别执行：

```bash
su - doris

/opt/doris/be/bin/start_be.sh --daemon
```

## 12.3 FE 停止

```bash
su - doris

/opt/doris/fe/bin/stop_fe.sh
```

## 12.4 BE 停止

```bash
su - doris

/opt/doris/be/bin/stop_be.sh
```

## 12.5 单节点正常维护顺序

如果只维护某一台 Doris 服务器：

1. 先检查 FE 和 BE 状态。
2. 确认剩余两个 FE 正常。
3. 确认数据副本正常。
4. 根据维护目的停止 BE。
5. 停止本机 FE。
6. 完成系统维护。
7. 启动 FE。
8. 检查 FE 加入集群。
9. 启动 BE。
10. 检查 BE 加入集群。
11. 检查 Tablet 副本恢复情况。

不建议同时停止两台 Doris 服务器。

## 12.6 整个集群停止

如需进行整个集群停机维护：

1. 暂停 SeaTunnel 数据写入任务。
2. 确认无重要导入任务正在运行。
3. 停止三个 BE。
4. 停止三个 FE。

重启时：

1. 先启动三个 FE。
2. 确认 FE 集群正常。
3. 再启动三个 BE。
4. 确认所有 BE Alive=true。
5. 检查 Tablet 副本。
6. 恢复 ETL 数据同步任务。

---

# 第十三章 集群故障及恢复测试

生产上线前，必须进行故障测试。

## 13.1 FE 单节点故障测试

测试方式：

停止 Doris01 FE：

```bash
/opt/doris/fe/bin/stop_fe.sh
```

在剩余 FE 上连接：

```bash
mysql -h 10.2.1.152 -P 9030 -uroot
```

检查：

```sql
SHOW FRONTENDS;
```

预期：

- Doris01 Alive=false。
- Doris02、Doris03 Alive=true。
- 剩余两个 FE 可以维持集群服务。
- 必要时完成新的 Master 选举。

恢复：

```bash
/opt/doris/fe/bin/start_fe.sh --daemon
```

检查：

```sql
SHOW FRONTENDS;
```

## 13.2 BE 单节点故障测试

建议先在测试环境执行。

停止 Doris01 BE：

```bash
/opt/doris/be/bin/stop_be.sh
```

检查：

```sql
SHOW BACKENDS;
```

预期：

```text
10.2.1.150    Alive=false
10.2.1.152    Alive=true
10.2.1.153    Alive=true
```

检查测试表：

```sql
SELECT COUNT(*)
FROM ods_test.test_user;
```

如果其他副本完整且查询条件允许，业务查询应继续可用。

注意：

- 关闭一个 BE 后，三副本表将暂时不满足完整三副本状态。
- 新写入和数据修复行为应根据 Doris 的副本调度状态判断。
- 不要在故障节点未恢复时贸然删除或重建 BE 数据目录。

恢复：

```bash
/opt/doris/be/bin/start_be.sh --daemon
```

检查：

```sql
SHOW BACKENDS;
```

检查副本：

```sql
ADMIN SHOW REPLICA STATUS FROM ods_test.test_user;
```

确认数据副本逐步恢复正常。

## 13.3 FE Master 故障

检查：

```sql
SHOW FRONTENDS;
```

确认：

- 原 Master 状态异常。
- 其他两个 FE 正常。
- 新 Master 已经选举产生。
- SQL 可以通过存活 FE 连接。

## 13.4 故障测试注意事项

不要在正式生产环境直接执行 `kill -9`、删除元数据目录或删除 BE storage 目录来测试高可用。

所有故障测试应先在验收环境进行。

---

# 第十四章 Doris 监控及日常运维

## 14.1 FE 状态检查

```sql
SHOW FRONTENDS;
```

检查：

- Alive
- Join
- IsMaster
- Role
- Version
- LastHeartbeat

## 14.2 BE 状态检查

```sql
SHOW BACKENDS;
```

检查：

- Alive
- TabletNum
- DataUsedCapacity
- AvailCapacity
- TotalCapacity
- UsedPct
- LastHeartbeat

## 14.3 Tablet 副本检查

```sql
ADMIN SHOW REPLICA STATUS FROM ods_test.test_user;
```

重点关注：

- 副本数量。
- 副本所在 BE。
- 副本版本。
- 副本是否健康。
- 是否存在丢失副本。

## 14.4 服务器资源检查

三台分别执行：

```bash
df -hT

free -h

top

iostat -xz 1 5

vmstat 1 5

ss -lntp
```

## 14.5 FE 日志

```bash
tail -100 /opt/doris/fe/log/fe.log

tail -100 /opt/doris/fe/log/fe.out
```

## 14.6 BE 日志

```bash
tail -100 /opt/doris/be/log/be.log

tail -100 /opt/doris/be/log/be.out
```

## 14.7 日志目录

```text
/opt/doris/fe/log/
/opt/doris/be/log/
```

建议后续通过 logrotate 或 Doris 自身日志滚动配置统一管理日志保留周期。

---

# 第十五章 Doris 备份及数据保护

## 15.1 FE 元数据备份

FE 元数据：

```text
/data/doris/fe/doris-meta
```

三台 FE 都有独立元数据目录。

生产环境应建立定期 FE 元数据备份机制。

不能简单将正在运行中的 FE 元数据目录直接复制后，就认为已经完成可靠备份。

应采用 Doris 支持的元数据备份方式，并验证恢复流程。

## 15.2 BE 数据备份

BE 数据：

```text
/data/doris/be/storage
```

三副本能够提供节点级冗余，但不能替代独立备份。

原因：

- 人为误删除可能同步影响副本。
- 错误 SQL 可能造成数据逻辑损坏。
- 集群级故障可能影响全部副本。
- 三副本不能替代异地灾备。

建议结合 Doris Backup/Restore、远程对象存储等能力建立独立备份体系。

## 15.3 备份规划

| 备份项目 | 建议策略 |
|---|---|
| FE 元数据 | 定期备份 |
| 业务数据 | 定期逻辑备份或快照 |
| 备份存储 | 独立存储 |
| 异地备份 | 根据 RPO/RTO 规划 |
| 备份保留 | 根据企业数据保护策略 |
| 恢复演练 | 定期执行 |

## 15.4 重要原则

不要：

- 将 BE storage 当作普通文件目录直接 cp 作为完整备份。
- 将 FE 元数据备份与 BE 数据备份混为一谈。
- 将三副本误认为异地灾备。
- 在没有备份的情况下直接清空 doris-meta。
- 在没有确认副本状态时删除 BE 数据目录。

---

# 第十六章 三节点集群安装验收

## 16.1 基础环境验收

| 序号 | 验收项目 | 验收标准 |
|---|---|---|
| 1 | Rocky Linux | 三台版本一致 |
| 2 | 主机名称 | dw-doris01/02/03 |
| 3 | IP 地址 | 150/152/153 |
| 4 | JDK | Java 17 |
| 5 | 时间同步 | 三台时间正常 |
| 6 | CPU 指令集 | 满足发行包要求 |
| 7 | 数据盘 | 三台正常挂载 |
| 8 | 目录权限 | doris:doris |
| 9 | 网络通信 | 三节点互通 |

## 16.2 FE 集群验收

| 序号 | 验收项目 | 验收标准 |
|---|---|---|
| 1 | FE01 | Alive=true |
| 2 | FE02 | Alive=true |
| 3 | FE03 | Alive=true |
| 4 | FE 节点数量 | 3 |
| 5 | FE 角色 | 3 个 FOLLOWER |
| 6 | Master | 仅一个 |
| 7 | 元数据目录 | 各节点独立 |
| 8 | FE 故障测试 | 可完成故障切换 |

## 16.3 BE 集群验收

| 序号 | 验收项目 | 验收标准 |
|---|---|---|
| 1 | BE01 | Alive=true |
| 2 | BE02 | Alive=true |
| 3 | BE03 | Alive=true |
| 4 | BE 节点数量 | 3 |
| 5 | BE 数据目录 | 各节点独立 |
| 6 | BE 存储空间 | 正常 |
| 7 | 三副本 | 创建成功 |
| 8 | Tablet | 副本健康 |
| 9 | BE 故障测试 | 业务查询验证成功 |

## 16.4 业务验收

| 序号 | 验收项目 | 验收标准 |
|---|---|---|
| 1 | 数据库创建 | 成功 |
| 2 | 表创建 | 成功 |
| 3 | 三副本 | replication_num=3 |
| 4 | 数据写入 | 成功 |
| 5 | 数据查询 | 成功 |
| 6 | SQL 客户端 | 正常连接 |
| 7 | SeaTunnel | 正常连接 |
| 8 | Doris Sink | 数据写入成功 |
| 9 | FineReport | 正常连接 |
| 10 | FE 故障 | 验证通过 |
| 11 | BE 故障 | 验证通过 |
| 12 | 数据备份 | 已完成备份验证 |

---

# 第十七章 后续扩展规划

## 17.1 FE 扩展

当前采用：

```text
3 FE Follower
```

后续如果查询连接量增加，可以评估增加 Observer FE。

Observer 不参与 Master 选举，主要承担元数据读取能力。

## 17.2 BE 扩展

当前采用：

```text
3 BE
```

后续可以增加：

```text
dw-doris04
dw-doris05
dw-doris06
```

增加 BE 后，应检查：

- BE 加入集群状态。
- 数据副本重新分布。
- Tablet Balance。
- 数据盘使用率。
- 查询性能。

扩容时不能只增加服务器，还需要规划副本数和数据分布。

## 17.3 负载均衡

建议后续规划：

```text
SeaTunnel / FineReport
          |
          v
     Doris 访问入口
          |
     HAProxy / LB
          |
    +-----+-----+
    |     |     |
   FE01  FE02  FE03
```

建议：

- SQL 访问入口：9030。
- HTTP / Stream Load 入口：8030。
- 负载均衡健康检查必须考虑 FE 实际服务状态。
- Stream Load 必须支持 Doris 所需的 HTTP 重定向流程。

不要仅通过 TCP 端口开放状态判断 FE 一定可正常承接业务。

---

# 第十八章 官方参考文档

## Apache Doris

- 官网：https://doris.apache.org/
- 下载：https://doris.apache.org/download/
- 4.x 安装部署：https://doris.apache.org/docs/4.x/install/
- 三节点集群手动部署：https://doris.apache.org/docs/4.x/install/deploy-manually/integrated-storage-compute-deploy-manually/
- FE 配置：https://doris.apache.org/docs/4.x/admin-manual/config/fe-config/
- BE 配置：https://doris.apache.org/docs/4.x/admin-manual/config/be-config/
- FE 节点管理：https://doris.apache.org/docs/4.x/sql-manual/sql-statements/cluster-management/instance-management/ADD-FOLLOWER/
- 集群扩容：https://doris.apache.org/docs/4.x/admin-manual/cluster-management/elastic-expansion/

---

# 文档结束

## 最终部署规范

本项目 Doris 三节点集群固定采用：

**集群架构：**

```text
3 FE Follower + 3 BE
```

**服务器：**

```text
dw-doris01    10.2.1.150
dw-doris02    10.2.1.152
dw-doris03    10.2.1.153
```

**软件版本：**

```text
Apache Doris 4.1.5
```

**软件目录：**

```text
/opt/doris/fe
/opt/doris/be
```

**数据目录：**

```text
/data/doris/fe/doris-meta
/data/doris/be/storage
```

**日志目录：**

```text
/opt/doris/fe/log
/opt/doris/be/log
```

**数据副本：**

```text
replication_num = 3
```

后续所有 Doris 集群安装、配置、启停、监控、备份、故障恢复及扩容操作，均遵循本目录及集群规划规范。

**部署目标：**

在 Rocky Linux 9.9 三节点 VMware 环境下，建立具备 FE 元数据高可用、BE 三副本数据冗余、节点故障恢复能力的 Apache Doris 企业级数据仓库集群，并与现有 SeaTunnel、DolphinScheduler、FineReport BI 平台集成。





# Apache Doris 4.1.5 三节点 BE 集群部署手册

## 1. 部署目标

在现有三节点 FE 集群基础上，增加三台 BE，形成完整 Doris 集群。

### 1.1 当前 FE 集群

| 节点 | IP | 角色 | 状态 |
|---|---|---|---|
| FE1 | 10.2.1.137 | FOLLOWER | Alive |
| FE2 | 10.2.1.138 | FOLLOWER / Master | Alive |
| FE3 | 10.2.1.139 | FOLLOWER | Alive |

FE 端口：

| 端口 | 用途 |
|---|---|
| 8030 | HTTP |
| 9010 | EditLog |
| 9020 | RPC |
| 9030 | MySQL |
| 8070 | Arrow Flight SQL |

### 1.2 BE 集群规划

以下按三台服务器同时部署 FE + BE 规划。

| 节点 | IP | BE 角色 |
|---|---|---|
| BE1 | 10.2.1.137 | Backend |
| BE2 | 10.2.1.138 | Backend |
| BE3 | 10.2.1.139 | Backend |

> 如果 FE、BE 分开部署，替换成实际 BE 服务器 IP。

### 1.3 目录规范

统一使用以下目录：

```text
/opt/doris/
├── fe/
└── be/
    ├── bin/
    ├── conf/
    ├── lib/
    └── log/

/data/doris/
├── fe/
│   └── doris-meta/
└── be/
    └── storage/
```

BE 数据目录：

```text
/data/doris/be/storage
```

BE 日志目录：

```text
/opt/doris/be/log
```

---

## 2. BE 端口规划

Doris BE 默认使用以下端口：

| 端口 | 参数 | 用途 |
|---|---|---|
| 8040 | be_port | BE HTTP 服务 |
| 9050 | heartbeat_service_port | FE 与 BE 心跳通信 |
| 9060 | be_service_port | BE 服务通信 |
| 8060 | brpc_port | BE 内部 RPC 通信 |
| 9070 | arrow_flight_sql_port | BE Arrow Flight SQL（如启用） |

注意：

- 三台 BE 之间需要互通。
- FE 需要访问三台 BE 的心跳端口。
- FE 需要访问 BE 的 RPC 服务端口。
- 客户端一般不需要直接访问 BE 的内部端口。
- 如果启用了 Arrow Flight SQL，再开放对应端口。

---

## 3. 操作系统准备

以下操作在三台 BE 服务器分别执行。

### 3.1 检查系统

```bash
cat /etc/os-release
uname -r
hostnamectl
```

### 3.2 检查磁盘

```bash
df -hT
lsblk
```

确认数据盘已挂载，并且 `/data` 有足够空间。

### 3.3 检查 Java

```bash
java -version
echo $JAVA_HOME
```

当前规划使用 JDK 17：

```bash
export JAVA_HOME=/usr/lib/jvm/java-17-openjdk
```

如果系统已经正确配置环境变量，保持原配置即可。

### 3.4 创建目录

```bash
mkdir -p /opt/doris/be
mkdir -p /data/doris/be/storage
mkdir -p /opt/doris/be/log
```

### 3.5 创建运行用户

如果已有 doris 用户，不需要重复创建。

```bash
id doris || useradd -r -m -s /sbin/nologin doris
```

设置目录权限：

```bash
chown -R doris:doris /opt/doris
chown -R doris:doris /data/doris
```

---

## 4. 部署 BE 程序

### 4.1 获取 Doris 安装包

三台服务器必须使用与 FE 完全一致的 Doris 版本：

```text
apache-doris-4.1.5-bin-x64.tar.gz
```

具体文件名以实际下载的官方安装包为准。

### 4.2 解压安装包

先进入安装包所在目录：

```bash
cd /opt
```

解压：

```bash
tar -zxvf apache-doris-4.1.5-bin-x64.tar.gz
```

将解压后的 BE 目录部署至：

```text
/opt/doris/be
```

如果安装包解压后包含 `be` 子目录，可以使用：

```bash
cp -a apache-doris-4.1.5-bin-x64/be/. /opt/doris/be/
```

检查：

```bash
ls -l /opt/doris/be
ls -l /opt/doris/be/bin
ls -l /opt/doris/be/conf
```

> 注意：以上解压目录名称需要按实际安装包结构调整。不要覆盖现有 FE 目录。

设置权限：

```bash
chown -R doris:doris /opt/doris/be
chown -R doris:doris /data/doris/be
```

---

## 5. 配置 BE

三台服务器分别修改：

```bash
vi /opt/doris/be/conf/be.conf
```

配置参考：

```properties
# BE 监听地址
priority_networks = 10.2.1.0/24

# BE HTTP 端口
be_port = 9060

# 心跳服务端口
heartbeat_service_port = 9050

# BE 服务端口
be_service_port = 9060

# BRPC 端口
brpc_port = 8060

# BE 数据目录
storage_root_path = /data/doris/be/storage
```

**重要：** Doris 标准配置中，`be_port` 是 HTTP 服务端口，通常为 `8040`，`be_service_port` 是 BE 服务端口，通常为 `9060`。因此，上面配置应采用以下正确值：

```properties
priority_networks = 10.2.1.0/24

be_port = 8040
heartbeat_service_port = 9050
be_service_port = 9060
brpc_port = 8060

storage_root_path = /data/doris/be/storage
```

以后一段正确配置为准。

### 5.1 检查配置

```bash
grep -vE '^[[:space:]]*(#|$)' /opt/doris/be/conf/be.conf
```

### 5.2 检查目录权限

```bash
ls -ld /data/doris/be/storage
ls -ld /opt/doris/be/log
```

确保 doris 用户具有读写权限。

---

## 6. 配置防火墙

三台服务器需要开放 BE 服务端口。

如果使用 firewalld，可执行：

```bash
firewall-cmd --permanent --add-port=8040/tcp
firewall-cmd --permanent --add-port=9050/tcp
firewall-cmd --permanent --add-port=9060/tcp
firewall-cmd --permanent --add-port=8060/tcp
firewall-cmd --reload
```

如果启用 Arrow Flight SQL，再根据实际配置开放对应端口。

检查：

```bash
firewall-cmd --list-ports
```

如果使用企业网络 ACL 或其他防火墙，也需要同步放通。

---

## 7. 启动三台 BE

分别在三台服务器执行。

### 7.1 启动 BE

```bash
su -s /bin/bash doris -c "/opt/doris/be/bin/start_be.sh --daemon"
```

### 7.2 检查进程

```bash
ps -ef | grep -E 'doris_be' | grep -v grep
```

### 7.3 检查端口

```bash
ss -lntp | grep -E '8040|9050|9060|8060'
```

### 7.4 检查日志

```bash
tail -100 /opt/doris/be/log/be.log
```

持续观察：

```bash
tail -f /opt/doris/be/log/be.log
```

确认没有启动异常后，再到 FE 注册 BE。

---

## 8. 将三台 BE 注册到 FE 集群

使用 MySQL 客户端连接当前 FE Master：

```bash
mysql -h 10.2.1.138 -P 9030 -uroot -p
```

### 8.1 注册 BE1

```sql
ALTER SYSTEM ADD BACKEND "10.2.1.137:9050";
```

### 8.2 注册 BE2

```sql
ALTER SYSTEM ADD BACKEND "10.2.1.138:9050";
```

### 8.3 注册 BE3

```sql
ALTER SYSTEM ADD BACKEND "10.2.1.139:9050";
```

注意：

- `ADD BACKEND` 使用的是 BE 心跳端口 `9050`。
- 不是 HTTP 端口 `8040`。
- 也不是 BE 服务端口 `9060`。
- BE 进程启动后再注册，便于直接检查节点状态。

---

## 9. 验证 BE 集群

### 9.1 查看 BE 状态

```sql
SHOW BACKENDS;
```

重点检查：

| 字段 | 预期 |
|---|---|
| Host | 三台 BE IP |
| HeartbeatPort | 9050 |
| Alive | true |
| SystemDecommissioned | false |
| ErrMsg | 空 |
| Version | doris-4.1.5 |

### 9.2 查看集群节点

```sql
SHOW FRONTENDS;
SHOW BACKENDS;
```

预期：

- FE：3 台，Alive=true。
- BE：3 台，Alive=true。

### 9.3 查看 BE 磁盘信息

```sql
SHOW BACKENDS;
```

关注：

- `DataUsedCapacity`
- `AvailCapacity`
- `TotalCapacity`
- `UsedPct`

确认 BE 数据目录空间正常。

---

## 10. 创建测试数据库及测试表

### 10.1 创建测试数据库

```sql
CREATE DATABASE doris_test;
```

### 10.2 创建测试表

```sql
USE doris_test;

CREATE TABLE test_be_cluster
(
    id BIGINT NOT NULL,
    name VARCHAR(100),
    create_time DATETIME
)
DUPLICATE KEY(id)
DISTRIBUTED BY HASH(id) BUCKETS 3
PROPERTIES
(
    "replication_num" = "3"
);
```

### 10.3 插入测试数据

```sql
INSERT INTO test_be_cluster VALUES
(1, 'BE_NODE_1', NOW()),
(2, 'BE_NODE_2', NOW()),
(3, 'BE_NODE_3', NOW()),
(4, 'DORIS_CLUSTER_TEST', NOW());
```

### 10.4 查询数据

```sql
SELECT * FROM test_be_cluster;
```

检查副本状态：

```sql
SHOW TABLETS FROM doris_test.test_be_cluster;
```

也可以进一步检查副本分布及健康状态。

> 三副本表要求有至少三个可用 BE。实际副本分布还需结合 Tablet 调度结果确认，不能仅凭创建成功就认定三个节点均承担了副本。

---

## 11. BE 服务管理

### 11.1 启动

```bash
su -s /bin/bash doris -c "/opt/doris/be/bin/start_be.sh --daemon"
```

### 11.2 停止

```bash
su -s /bin/bash doris -c "/opt/doris/be/bin/stop_be.sh"
```

### 11.3 查看进程

```bash
ps -ef | grep doris_be | grep -v grep
```

### 11.4 查看日志

```bash
tail -100 /opt/doris/be/log/be.log
```

---

## 12. 故障排查

### 12.1 BE 无法注册

检查 FE 到 BE 的网络：

```bash
nc -zv 10.2.1.137 9050
nc -zv 10.2.1.138 9050
nc -zv 10.2.1.139 9050
```

检查 BE 是否监听：

```bash
ss -lntp | grep 9050
```

### 12.2 BE Alive=false

检查：

1. BE 进程是否正常运行。
2. FE 是否能访问 BE 的 9050 端口。
3. `priority_networks` 是否配置正确。
4. 是否存在 IP 地址或网卡选择错误。
5. BE 日志是否存在异常。

### 12.3 BE 启动失败

查看：

```bash
tail -200 /opt/doris/be/log/be.log
```

检查数据目录：

```bash
df -hT /data
ls -ld /data/doris/be/storage
```

检查内存：

```bash
free -h
```

检查系统资源：

```bash
ulimit -n
```

### 12.4 查询副本异常

检查：

```sql
SHOW BACKENDS;
SHOW TABLETS FROM doris_test.test_be_cluster;
```

重点检查 BE 在线状态、磁盘空间和 Tablet 副本状态。

---

## 13. 集群验收清单

| 序号 | 验收项目 | 预期结果 |
|---|---|---|
| 1 | FE1 | Alive=true |
| 2 | FE2 | Alive=true |
| 3 | FE3 | Alive=true |
| 4 | BE1 | Alive=true |
| 5 | BE2 | Alive=true |
| 6 | BE3 | Alive=true |
| 7 | FE 版本 | 4.1.5 |
| 8 | BE 版本 | 4.1.5 |
| 9 | BE 磁盘 | 空间正常 |
| 10 | 测试建库 | 成功 |
| 11 | 测试建表 | 成功 |
| 12 | 测试写入 | 成功 |
| 13 | 测试查询 | 成功 |
| 14 | 三副本 | 副本健康 |

---

## 14. 最终集群架构

```text
                 Doris FE Cluster
              ┌────────────────────┐
              │ FE1  10.2.1.137    │
              │ FE2  10.2.1.138    │
              │ FE3  10.2.1.139    │
              └─────────┬──────────┘
                        │
             ┌──────────┼──────────┐
             │          │          │
             ▼          ▼          ▼
          BE1         BE2         BE3
       10.2.1.137  10.2.1.138  10.2.1.139
             │          │          │
             └──────────┼──────────┘
                        │
                 Doris Storage
              3 BE / 3 副本规划
```

### 最终部署目录

```text
/opt/doris/
├── fe/
│   ├── bin/
│   ├── conf/
│   ├── lib/
│   └── log/
└── be/
    ├── bin/
    ├── conf/
    ├── lib/
    └── log/

/data/doris/
├── fe/
│   └── doris-meta/
└── be/
    └── storage/
```

**部署完成标准：**

- 3 FE 全部 Alive。
- 3 BE 全部 Alive。
- FE、BE 版本一致。
- 数据库及测试表创建成功。
- 数据写入及查询成功。
- 三副本健康。

