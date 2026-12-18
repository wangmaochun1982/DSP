# 企业级大数据平台安装部署手册

**文档版本：** V1.1
**编写日期：** 2026-12-17
**操作系统：** Rocky Linux 9.9
**部署方式：** VMware 虚拟机
**部署模式：** 两台 VM，Linux 原生安装
**应用场景：** 企业级数据集成、数据仓库、BI 分析
**部署软件：** Apache Doris、Apache SeaTunnel、Apache DolphinScheduler
**可选软件：** DataSophon、Doris Manager（暂不安装）

# 第一章 项目总体规划

## 1.1 部署架构

本项目采用两台虚拟机部署，将数据仓库与数据集成调度分开。

| 项目             | VM01             | VM02                          |
| ---------------- | ---------------- | ----------------------------- |
| 主机名称         | dw-doris01       | dw-etl01                      |
| IP 地址          | 10.2.1.150       | 10.2.1.151                    |
| 操作系统         | Rocky Linux 9.9  | Rocky Linux 9.9               |
| CPU              | 16 vCPU          | 16 vCPU                       |
| 内存             | 64 GB            | 64 GB                         |
| 系统盘           | 200 GB SSD       | 200 GB SSD                    |
| 数据盘           | 2～4 TB SSD/NVMe | 500 GB～1 TB SSD              |
| Apache Doris     | FE + BE          | -                             |
| Apache SeaTunnel | -                | Zeta Engine                   |
| DolphinScheduler | -                | Master / Worker / API / Alert |
| PostgreSQL       | -                | 16.x                          |
| ZooKeeper        | -                | 3.9.x                         |

以上为目标资源配置，实际应根据 VMware 资源池及数据规模调整。

## 1.2 软件版本规划

| 软件             | 版本     | 安装位置 |
| ---------------- | -------- | -------- |
| Rocky Linux      | 9.9      | 两台 VM  |
| OpenJDK          | 17       | 两台 VM  |
| Apache Doris     | 4.1.5    | VM01     |
| Apache SeaTunnel | 3.1.0    | VM02     |
| DolphinScheduler | 3.4.3    | VM02     |
| PostgreSQL       | 16.x     | VM02     |
| ZooKeeper        | 3.9.4    | VM02     |
| DataSophon       | 暂不安装 | -        |
| Doris Manager    | 暂不安装 | -        |

正式安装前，必须核对各软件发行包的兼容要求、校验和及官方配置模板。

## 1.3 整体数据流程

```
                  数据来源
                     |
       +-------------+-------------+
       |             |             |
      Oracle        MySQL       SQL Server
       |             |             |
       +-------------+-------------+
                     |
                     v
          VM02：DolphinScheduler
                  任务调度
                     |
                     v
          VM02：Apache SeaTunnel
              数据抽取 / 转换
                     |
                     v
          VM01：Apache Doris
              数据仓库 / OLAP
                     |
                     v
              FineReport BI
```

## 1.4 部署注意事项

当前为两台 VM 的单节点部署：

- Doris：1 FE + 1 BE。
- SeaTunnel：1 台 Engine 主机。
- DolphinScheduler：单机伪集群。
- PostgreSQL：单实例。
- ZooKeeper：单节点。

这套架构可以作为企业数据平台的初期生产部署，但没有节点级高可用能力。必须建立独立备份和故障恢复机制。

# 第二章 VM01：Rocky Linux 基础环境

以下命令均以 root 用户执行。

## 2.1 检查系统

```
cat /etc/rocky-release

uname -r

lscpu

free -h

lsblk

df -h

ip addr
```

检查 CPU：

```
lscpu | grep -E 'Architecture|CPU\(s\)|Model name'
```

检查 AVX2：

```
grep -m 1 -o avx2 /proc/cpuinfo
```

Doris 如果使用 AVX2 版本，必须确保 VMware 虚拟 CPU 暴露 AVX2 指令集。

## 2.2 设置主机名称

```
hostnamectl set-hostname dw-doris01

hostnamectl
```

配置 hosts：

```
cat >> /etc/hosts <<'EOF'
10.2.1.150 dw-doris01
10.2.1.151 dw-etl01
EOF
```

## 2.3 设置时区及时间同步

```
timedatectl set-timezone Asia/Taipei

dnf install -y chrony

systemctl enable --now chronyd

timedatectl

chronyc sources -v
```

正式环境建议指向企业内部 NTP Server。

## 2.4 安装基础工具

```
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

## 2.5 检查 JDK

```
java -version

javac -version

readlink -f $(which java)
```

设置环境变量：

```
cat > /etc/profile.d/java.sh <<'EOF'
export JAVA_HOME=/usr/lib/jvm/java-17-openjdk
export PATH=$JAVA_HOME/bin:$PATH
export TZ=Asia/Taipei
EOF

source /etc/profile.d/java.sh
```

## 2.6 设置系统参数

```
cat > /etc/sysctl.d/99-doris.conf <<'EOF'
vm.max_map_count = 2000000
vm.swappiness = 10
fs.file-max = 2097152
net.core.somaxconn = 65535
EOF

sysctl --system




~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
echo  "* soft nofile 65536
* hard nofile 65536 " >> /etc/security/limits.conf 

swapoff -a
sed -i 's/^[^#].*swap*/#&/g' /etc/fstab 
mount -a

systemctl stop firewalld
systemctl disable firewalld

```

配置文件句柄：

```
cat > /etc/security/limits.d/99-doris.conf <<'EOF'
doris soft nofile 1000000
doris hard nofile 1000000
doris soft nproc 65535
doris hard nproc 65535
EOF
```

## 2.7 检查磁盘

```
lsblk -f

df -hT
```

建议：

- `/opt`：系统及软件安装盘。
- `/data`：独立数据盘。
- `/backup`：备份存储，最好使用独立存储设备或备份服务器。

如果 `/data` 尚未挂载，先完成磁盘分区、文件系统创建、UUID 挂载及开机自动挂载，再继续安装。

**不要直接对已经有数据的磁盘执行 mkfs。**

## 2.8 建立 Doris 运行用户

```
groupadd doris

useradd -g doris -m -s /bin/bash doris

passwd doris
```

# 第三章 VM01：Apache Doris 安装

## 3.1 最终目录规划

本项目统一采用以下目录：

```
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

目录用途：

| 用途             | 路径                         |
| ---------------- | ---------------------------- |
| Doris 软件根目录 | `/opt/doris`                 |
| FE 程序          | `/opt/doris/fe`              |
| BE 程序          | `/opt/doris/be`              |
| FE 配置          | `/opt/doris/fe/conf/fe.conf` |
| BE 配置          | `/opt/doris/be/conf/be.conf` |
| FE 元数据        | `/data/doris/fe/doris-meta`  |
| BE 数据          | `/data/doris/be/storage`     |
| FE 日志          | `/opt/doris/fe/log`          |
| BE 日志          | `/opt/doris/be/log`          |

## 3.2 创建目录

使用 root 执行：

```
mkdir -p /opt/doris

mkdir -p /data/doris/fe/doris-meta

mkdir -p /data/doris/be/storage
```

## 3.3 设置目录权限

```
chown -R doris:doris /opt/doris

chown -R doris:doris /data/doris

chmod -R 750 /opt/doris

chmod -R 750 /data/doris
```

## 3.4 下载 Doris

切换用户：

```
su - doris
```

下载：

```
cd /opt/doris

wget https://apache-doris-downloads.oss-accelerate.aliyuncs.com/apache-doris-4.1.5-bin-x64.tar.gz && \
tar -zxvf apache-doris-4.1.5-bin-x64.tar.gz -C /opt/ && \
cd /opt/
mv apache-doris-4.1.5-bin-x64/ doris/
#添加doris环境变量
echo "DORIS_HOME=/opt/doris" >> ~/.bash_profile
source ~/.bash_profile

```

官方地址：

https://doris.apache.org/download/

注意：如果 CPU 不支持 AVX2，应选择官方提供的 no-avx2 二进制包，而不是 x64 AVX2 包。

## 3.5 校验安装包

正式生产环境必须校验 SHA-512 或 ASC 签名。

下载官方提供的校验文件后：

```
sha512sum -c apache-doris-4.1.5-bin-x64.tar.gz.sha512
```

具体校验文件格式以下载页面实际提供的文件为准。

## 3.6 解压 Doris

先检查压缩包内部结构：

```
tar -tzf apache-doris-4.1.5-bin-x64.tar.gz | head -30
```

确认顶层目录后解压到临时目录：

```
mkdir -p /opt/doris/package

tar -xzf apache-doris-4.1.5-bin-x64.tar.gz \
-C /opt/doris/package
```

找到解压后的 FE、BE 目录：

```
find /opt/doris/package -maxdepth 4 \
-type d \( -name fe -o -name be \)
```

假设实际目录为：

```
/opt/doris/package/apache-doris-4.1.5-bin-x64/fe
/opt/doris/package/apache-doris-4.1.5-bin-x64/be
```

执行：

```
mv /opt/doris/package/apache-doris-4.1.5-bin-x64/fe /opt/doris/

mv /opt/doris/package/apache-doris-4.1.5-bin-x64/be /opt/doris/
```

如果解压目录名称不同，以实际结果替换。

检查：

```
ls -l /opt/doris/

ls -l /opt/doris/fe

ls -l /opt/doris/be
```

## 3.7 创建数据及日志目录

```
mkdir -p /data/doris/fe/doris-meta

mkdir -p /data/doris/be/storage

mkdir -p /opt/doris/fe/log

mkdir -p /opt/doris/be/log
```

授权：

```
chown -R doris:doris /opt/doris

chown -R doris:doris /data/doris
```

## 3.8 配置 FE

编辑：

```
cp /opt/doris/fe/conf/fe.conf /opt/doris/fe/conf/fe.conf.bak
vim /opt/doris/fe/conf/fe.conf


```

配置：

```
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

单 FE 生产环境建议检查并设置元数据刷盘策略：

```
master_sync_policy = SYNC
replica_sync_policy = SYNC
```

以上参数需以当前发行版支持的配置项为准。



另参考旧的

```confi
sed -i "s/8192/4096/g" /opt/doris/fe/conf/fe.conf
echo "meta_dir = \${DORIS_HOME}/doris-meta
priority_networks = 192.168.1.0/24
qe_max_connection = 65535
max_conn_per_user = 1024
sys_log_delete_age=1d
audit_log_delete_age=3d
exec_mem_limit=4294967296
tablet_create_timeout_second=30
catalog_trash_expire_second = 60
enable_batch_delete_by_default=true
max_layout_length_per_row=10000000" >> /opt/doris/fe/conf/fe.conf
```



FE 日志默认保存在：

```
/opt/doris/fe/log/
```

## 3.9 配置 FE JVM

检查：

```
grep -n 'JAVA_OPTS' /opt/doris/fe/conf/fe.conf
```

根据发行包的现有 JVM 参数进行调整。

建议 FE Heap 初始设置：

```
-Xms8g
-Xmx8g
```

不要直接删除发行包原有的其他 JVM 参数。



```bash
#fe1启动：
/opt/doris/fe/bin/start_fe.sh --daemon

#查看启动日志
tail -100f /opt/doris/fe/log/fe.out
#检查端口监听
ss -lnt


cat > /opt/doris/fe/start.sh << EOF
#!/bin/bash
ulimit -n 65536
source /root/.bash_profile
/opt/doris/fe/bin/start_fe.sh --daemon
EOF
chmod +x /opt/doris/fe/start.sh
echo -e "sleep 10\n/opt/doris/fe/start.sh" >> /etc/rc.d/rc.local
chmod +x /etc/rc.d/rc.local

```



## 3.10 配置 BE

编辑：

```
vim /opt/doris/be/conf/be.conf
```

配置：

```
# Java
JAVA_HOME=/usr/lib/jvm/java-17-openjdk

# Network
priority_networks = 10.2.1.150/24

# BE data
storage_root_path = /data/doris/be/storage

# BE ports
be_port = 9060
webserver_port = 8040
heartbeat_service_port = 9050
brpc_port = 8060
```

```bash
cp /opt/doris/be/conf/be.conf /opt/doris/be/conf/be.conf.bak

echo "priority_networks = 10.2.1.138/24
storage_root_path = /data/doris/be/storage
sys_log_roll_num = 1
load_error_log_reserve_hours=1
trash_file_expire_time_sec = 60
snapshot_expire_time_sec = 60
pending_data_expire_time_sec = 60
enable_spilling = true" >> /opt/doris/be/conf/be.conf

```

BE 日志默认保存在：

```
/opt/doris/be/log/
```

## 3.11 检查 Doris 目录

```
ls -ld /opt/doris/fe

ls -ld /opt/doris/be

ls -ld /data/doris/fe/doris-meta

ls -ld /data/doris/be/storage

ls -ld /opt/doris/fe/log

ls -ld /opt/doris/be/log
```

全部应属于：

```
doris:doris
```

## 3.12 启动 FE

切换 doris 用户：

```
su - doris
```

启动：

```
cd /opt/doris/fe/bin

./start_fe.sh --daemon
```

检查进程：

```
ps -ef | grep -E 'PaloFe|doris'
```

检查端口：

```
ss -lntp | grep -E '8030|9010|9020|9030'
```

检查日志：

```
tail -100 /opt/doris/fe/log/fe.log

tail -100 /opt/doris/fe/log/fe.out
```

浏览器访问：

```
http://10.2.1.150:8030
```

## 3.13 启动 BE

```
cd /opt/doris/be/bin

./start_be.sh --daemon
```

检查：

```
ps -ef | grep doris_be

ss -lntp | grep -E '8040|9050|9060|8060'
```

日志：

```
tail -100 /opt/doris/be/log/be.log

tail -100 /opt/doris/be/log/be.out
```

## 3.14 注册 BE

准备 MySQL 客户端。

Rocky Linux 9 可安装 MariaDB 客户端：

```
dnf install -y mariadb
```

连接 FE：

```
mysql -h 10.2.1.150 -P 9030 -uroot
```

注册 BE：

```
ALTER SYSTEM ADD BACKEND "10.2.1.150:9050";
```

查看 FE：

```
SHOW FRONTENDS;
```

查看 BE：

```
SHOW BACKENDS;
```

检查：

```
FE:
Join = true
Alive = true
IsMaster = true

BE:
Alive = true
```

## 3.15 创建测试数据库
```sql
CREATE DATABASE dataease;
SET PASSWORD FOR 'root' = PASSWORD('Password123@doris');

```
```
CREATE DATABASE IF NOT EXISTS ods_test;
```

创建表：

```
USE ods_test;

CREATE TABLE test_user
(
    id BIGINT,
    user_name VARCHAR(100),
    create_time DATETIME
)
DUPLICATE KEY(id)
DISTRIBUTED BY HASH(id) BUCKETS 1
PROPERTIES
(
    "replication_num" = "1"
);
```

插入数据：

```
INSERT INTO test_user VALUES
(1,'test001',NOW()),
(2,'test002',NOW());
```

查询：

```
SELECT * FROM test_user;
```

检查：

```
SHOW TABLES FROM ods_test;
```

## 3.16 Doris 启停命令

启动 FE：

```
/opt/doris/fe/bin/start_fe.sh --daemon
```

停止 FE：

```
/opt/doris/fe/bin/stop_fe.sh
```

启动 BE：

```
/opt/doris/be/bin/start_be.sh --daemon
```

停止 BE：

```
/opt/doris/be/bin/stop_be.sh
```

## 3.17 Doris 安装完成检查

```
echo "===== FE ====="

ps -ef | grep PaloFe

echo "===== BE ====="

ps -ef | grep doris_be

echo "===== FE PORT ====="

ss -lntp | grep -E '8030|9010|9020|9030'

echo "===== BE PORT ====="

ss -lntp | grep -E '8040|9050|9060|8060'

echo "===== FE DATA ====="

du -sh /data/doris/fe/doris-meta

echo "===== BE DATA ====="

du -sh /data/doris/be/storage

echo "===== FE LOG ====="

ls -lh /opt/doris/fe/log

echo "===== BE LOG ====="

ls -lh /opt/doris/be/log
```

# 第四章 VM02：Rocky Linux 基础环境

以下全部以 root 执行。

## 4.1 设置主机名称

```
hostnamectl set-hostname dw-etl01
```

配置 hosts：

```
cat >> /etc/hosts <<'EOF'
10.2.1.150 dw-doris01
10.2.1.151 dw-etl01
EOF
```

## 4.2 设置时区

```
timedatectl set-timezone Asia/Taipei

dnf install -y chrony

systemctl enable --now chronyd
```

## 4.3 安装依赖

```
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
java-17-openjdk-devel \
openssh-server \
openssh-clients
```

## 4.4 配置 JDK

```
java -version

javac -version
```

配置：

```
cat > /etc/profile.d/dw.sh <<'EOF'
export JAVA_HOME=/usr/lib/jvm/java-17-openjdk
export PATH=$JAVA_HOME/bin:$PATH
export TZ=Asia/Taipei
EOF

source /etc/profile.d/dw.sh
```

## 4.5 建立目录

```
mkdir -p /opt/postgresql

mkdir -p /opt/zookeeper

mkdir -p /opt/seatunnel

mkdir -p /opt/dolphinscheduler

mkdir -p /opt/dw/scripts

mkdir -p /data/postgresql

mkdir -p /data/zookeeper

mkdir -p /data/seatunnel

mkdir -p /var/log/dw/postgresql

mkdir -p /var/log/dw/zookeeper

mkdir -p /var/log/dw/seatunnel

mkdir -p /var/log/dw/dolphinscheduler

mkdir -p /backup/dw
```

## 4.6 创建运行用户

```
groupadd dw

useradd -g dw -m -s /bin/bash dw

passwd dw
```

授权：

```
chown -R dw:dw /opt/seatunnel

chown -R dw:dw /opt/dolphinscheduler

chown -R dw:dw /opt/dw

chown -R dw:dw /data/seatunnel

chown -R dw:dw /data/zookeeper

chown -R dw:dw /var/log/dw

chown -R dw:dw /backup/dw
```

PostgreSQL 使用独立的 postgres 系统账号。

# 第五章 VM02：安装 PostgreSQL 16

PostgreSQL 是 DolphinScheduler 的元数据库。

## 5.1 添加 PGDG 仓库

```
dnf install -y \
https://download.postgresql.org/pub/repos/yum/reporpms/EL-9-x86_64/pgdg-redhat-repo-latest.noarch.rpm
```

禁用系统模块：

```
dnf -qy module disable postgresql
```

## 5.2 安装 PostgreSQL

```
dnf install -y postgresql16-server postgresql16
```

## 5.3 初始化数据库

```
/usr/pgsql-16/bin/postgresql-16-setup initdb
```

## 5.4 配置数据库数据目录

建议将 PostgreSQL 数据存放到独立数据盘。

如需使用：

```
/data/postgresql
```

应在首次初始化前完成 PGDATA 迁移及 SELinux 标签配置。

本手册先使用 PostgreSQL 默认初始化目录：

```
/var/lib/pgsql/16/data
```

后续可根据数据盘规划迁移。

## 5.5 启动服务

```
systemctl enable --now postgresql-16

systemctl status postgresql-16
```

## 5.6 创建数据库用户

```
su - postgres
```

进入：

```
psql
```

创建用户：

```
CREATE USER dolphinscheduler
WITH LOGIN
PASSWORD '请替换为强密码';
```

创建数据库：

```
CREATE DATABASE dolphinscheduler
OWNER dolphinscheduler
ENCODING 'UTF8';
```

授权：

```
GRANT ALL PRIVILEGES
ON DATABASE dolphinscheduler
TO dolphinscheduler;
```

退出：

```
\q
```

## 5.7 配置 PostgreSQL

编辑：

```
vim /var/lib/pgsql/16/data/postgresql.conf
```

配置：

```
listen_addresses = '127.0.0.1,10.2.1.151'

port = 5432

password_encryption = 'scram-sha-256'
```

编辑：

```
vim /var/lib/pgsql/16/data/pg_hba.conf
```

增加：

```
host dolphinscheduler dolphinscheduler 127.0.0.1/32 scram-sha-256
```

由于 PostgreSQL 只供本机 DolphinScheduler 使用，暂时不开放远程连接。

重启：

```
systemctl restart postgresql-16
```

检查：

```
ss -lntp | grep 5432

pg_isready -h 127.0.0.1 -p 5432
```

## 5.8 测试数据库连接

```
psql -h 127.0.0.1 \
-p 5432 \
-U dolphinscheduler \
-d dolphinscheduler
```

能够正常进入数据库即表示 PostgreSQL 初始化成功。

# 第六章 VM02：安装 ZooKeeper 3.9.4

## 6.1 下载

切换 dw 用户：

```
su - dw
```

下载：

```
cd /opt/zookeeper

wget https://archive.apache.org/dist/zookeeper/zookeeper-3.9.4/apache-zookeeper-3.9.4-bin.tar.gz
```

## 6.2 解压

```
tar -zxvf apache-zookeeper-3.9.4-bin.tar.gz

mv apache-zookeeper-3.9.4-bin zookeeper
```

## 6.3 建立数据目录

```
mkdir -p /data/zookeeper

mkdir -p /var/log/dw/zookeeper
```

## 6.4 配置 ZooKeeper

```
cd /opt/zookeeper/zookeeper/conf

cp zoo_sample.cfg zoo.cfg

vim zoo.cfg
```

配置：

```
tickTime=2000

initLimit=10

syncLimit=5

dataDir=/data/zookeeper

clientPort=2181

maxClientCnxns=60

admin.enableServer=false
```

## 6.5 配置日志

检查：

```
ls -l /opt/zookeeper/zookeeper/conf
```

按发行包提供的 logback 配置设置日志路径：

```
/var/log/dw/zookeeper
```

## 6.6 设置权限

```
chown -R dw:dw /opt/zookeeper

chown -R dw:dw /data/zookeeper

chown -R dw:dw /var/log/dw/zookeeper
```

## 6.7 启动 ZooKeeper

```
cd /opt/zookeeper/zookeeper/bin

./zkServer.sh start
```

检查：

```
./zkServer.sh status
```

预期：

```
Mode: standalone
```

## 6.8 验证 ZooKeeper

```
ss -lntp | grep 2181
```

使用客户端：

```
./zkCli.sh -server 127.0.0.1:2181
```

输入：

```
ls /
```

退出：

```
quit
```

# 第七章 VM02：安装 Apache SeaTunnel 3.1.0

## 7.1 安装目录

```
/opt/seatunnel/
├── seatunnel/
│   ├── bin/
│   ├── config/
│   ├── connectors/
│   ├── lib/
│   └── plugins/
└── apache-seatunnel-3.1.0-bin.tar.gz

/data/seatunnel/
├── temp/
└── state/

/var/log/dw/seatunnel/
```

## 7.2 下载 SeaTunnel

```
su - dw

cd /opt/seatunnel

wget https://archive.apache.org/dist/seatunnel/3.1.0/apache-seatunnel-3.1.0-bin.tar.gz
```

## 7.3 解压

```
tar -zxvf apache-seatunnel-3.1.0-bin.tar.gz
```

检查：

```
ls -l
```

根据实际解压目录名称移动：

```
mv apache-seatunnel-3.1.0 seatunnel
```

## 7.4 配置环境变量

```
cat >> ~/.bash_profile <<'EOF'

export JAVA_HOME=/usr/lib/jvm/java-17-openjdk

export SEATUNNEL_HOME=/opt/seatunnel/seatunnel

export PATH=$JAVA_HOME/bin:$SEATUNNEL_HOME/bin:$PATH

EOF

source ~/.bash_profile
```

检查：

```
java -version

echo $SEATUNNEL_HOME
```

## 7.5 安装 Connector

SeaTunnel 二进制包默认不包含所有 Connector。

首先查看插件配置：

```
cat $SEATUNNEL_HOME/config/plugin_config
```

第一阶段需要的 Connector：

```
connector-fake
connector-console
connector-jdbc
connector-doris
```

实际名称以：

```
cat $SEATUNNEL_HOME/connectors/plugins-mapping.properties
```

为准。

编辑：

```
vim $SEATUNNEL_HOME/config/plugin_config
```

按照官方格式设置：

```
--seatunnel-connectors--
connector-fake
connector-console
connector-jdbc
connector-doris
--end--
```

安装：

```
cd $SEATUNNEL_HOME

sh bin/install-plugin.sh 3.1.0
```

注意：

- Oracle、MySQL、SQL Server 的连接能力应根据 JDBC Connector 支持范围验证。
- Oracle JDBC 驱动需单独准备。
- MySQL JDBC 驱动需单独准备。
- SQL Server JDBC 驱动需单独准备。
- Doris Sink 所需 Connector 及依赖必须安装完整。

不能仅凭 plugin_config 中写入插件名称，就认为插件已经安装成功。

## 7.6 检查 Connector

```
find $SEATUNNEL_HOME/connectors -type f -name '*.jar'
```

检查 JDBC 驱动：

```
find $SEATUNNEL_HOME -type f \
-name '*jdbc*.jar'
```

## 7.7 配置数据及日志目录

```
mkdir -p /data/seatunnel/temp

mkdir -p /data/seatunnel/state

mkdir -p /var/log/dw/seatunnel
```

授权：

```
chown -R dw:dw /data/seatunnel

chown -R dw:dw /var/log/dw/seatunnel
```

## 7.8 SeaTunnel 第一次运行测试

创建目录：

```
mkdir -p /opt/seatunnel/seatunnel/jobs
```

创建配置：

```
vim /opt/seatunnel/seatunnel/jobs/test.conf
```

写入：

```
env {
  job.mode = "BATCH"
  job.name = "seatunnel_test"
}

source {
  FakeSource {
    result_table_name = "test"

    row.num = 10

    schema = {
      fields {
        id = "int"
        name = "string"
      }
    }
  }
}

sink {
  Console {
  }
}
```

执行：

```
cd $SEATUNNEL_HOME

./bin/seatunnel.sh \
-c jobs/test.conf
```

预期输出 10 条测试记录。

如果出现 Connector ClassNotFound，检查插件下载、依赖及版本是否一致。

## 7.9 SeaTunnel Zeta Engine 部署

本项目使用 Zeta Engine。

先通过本地任务验证 SeaTunnel 二进制包和 Connector，再部署长期运行的 Engine。

官方文档：

https://seatunnel.apache.org/docs/3.1.0/engines/zeta/

先检查发行包中的配置：

```
find $SEATUNNEL_HOME/config -maxdepth 2 -type f
```

根据 3.1.0 对应模板配置：

- 集群名称。
- 本机 IP：10.2.1.151。
- Worker 数量。
- JVM Heap。
- Engine 数据目录。
- REST API。
- 网络端口。
- 日志目录。

建议 JVM 初始配置：

```
-Xms16g
-Xmx32g
```

注意：SeaTunnel 3.1.0 的 Engine 集群配置应严格使用对应版本官方模板，不要直接复制其他版本的 Hazelcast 或 Zeta 配置。

部署方式先采用单机 Hybrid Cluster，后续根据实际任务并发量增加 Worker。

## 7.10 SeaTunnel 运行检查

```
ps -ef | grep -i seatunnel

ss -lntp

tail -100 /var/log/dw/seatunnel/*
```

# 第八章 VM02：安装 DolphinScheduler 3.4.3

## 8.1 部署架构

单台 VM 运行以下组件：

```
dw-etl01
    |
    +-- DolphinScheduler API Server
    |
    +-- DolphinScheduler Master
    |
    +-- DolphinScheduler Worker
    |
    +-- DolphinScheduler Alert Server
    |
    +-- Web UI
    |
    +-- PostgreSQL
    |
    +-- ZooKeeper
```

采用单机伪集群部署，不使用 Standalone 内存数据库模式。

## 8.2 下载 DolphinScheduler

```
su - dw

cd /opt/dolphinscheduler

wget https://archive.apache.org/dist/dolphinscheduler/3.4.3/apache-dolphinscheduler-3.4.3-bin.tar.gz
```

## 8.3 解压

```
tar -zxvf apache-dolphinscheduler-3.4.3-bin.tar.gz
```

检查解压结果：

```
ls -l
```

移动到统一目录：

```
mv apache-dolphinscheduler-3.4.3-bin dolphinscheduler
```

最终：

```
/opt/dolphinscheduler/dolphinscheduler/
```

## 8.4 配置环境变量

```
cat >> ~/.bash_profile <<'EOF'

export JAVA_HOME=/usr/lib/jvm/java-17-openjdk

export DOLPHINSCHEDULER_HOME=/opt/dolphinscheduler/dolphinscheduler

export PATH=$JAVA_HOME/bin:$DOLPHINSCHEDULER_HOME/bin:$PATH

EOF

source ~/.bash_profile
```

检查：

```
java -version

echo $DOLPHINSCHEDULER_HOME
```

## 8.5 配置 DolphinScheduler 环境

进入：

```
cd $DOLPHINSCHEDULER_HOME
```

查看：

```
ls -l bin/env/

ls -l conf/
```

编辑：

```
vim bin/env/dolphinscheduler_env.sh
```

按照 3.4.3 发行包中的配置模板设置：

```
export JAVA_HOME=/usr/lib/jvm/java-17-openjdk

export DATABASE=postgresql

export SPRING_PROFILES_ACTIVE=postgresql

export SPRING_DATASOURCE_URL="jdbc:postgresql://127.0.0.1:5432/dolphinscheduler"

export SPRING_DATASOURCE_USERNAME=dolphinscheduler

export SPRING_DATASOURCE_PASSWORD="替换为实际强密码"

export SPRING_CACHE_TYPE=none

export SPRING_JACKSON_TIME_ZONE=Asia/Taipei

export REGISTRY_TYPE=zookeeper

export REGISTRY_ZOOKEEPER_CONNECT_STRING=127.0.0.1:2181
```

如果发行包中使用不同的配置文件名或变量，以 3.4.3 对应模板为准。

## 8.6 配置各服务数据库连接

检查以下配置：

```
api-server/conf/application.yaml

master-server/conf/application.yaml

worker-server/conf/application.yaml

alert-server/conf/application.yaml
```

确认四个服务使用同一套 PostgreSQL 数据库：

```
spring:
  datasource:
    driver-class-name: org.postgresql.Driver
    url: jdbc:postgresql://127.0.0.1:5432/dolphinscheduler
    username: dolphinscheduler
    password: 替换为实际强密码
```

配置文件中的 YAML 缩进必须保持正确。

注意：环境变量配置可能覆盖 application.yaml。不要在两个地方配置互相冲突的值。

## 8.7 配置 ZooKeeper

各服务的注册中心配置应保持一致：

```
registry:
  type: zookeeper
  zookeeper:
    namespace: dolphinscheduler
    connect-string: 127.0.0.1:2181
```

请按照 3.4.3 实际 application.yaml 的字段结构配置。

## 8.8 配置 Worker

当前只有一台 Worker 主机：

```
10.2.1.151
```

Worker Group：

```
default
```

检查 Worker 配置：

```
grep -R "worker" conf/
```

同时确保执行用户有权访问 SeaTunnel 安装目录及任务目录。

## 8.9 配置 PostgreSQL JDBC Driver

检查发行包：

```
find . -type f -iname '*postgresql*.jar'
```

若发行包未包含所需 JDBC 驱动，则从 PostgreSQL 官方 JDBC 项目下载与当前 Java 环境兼容的版本，并放入官方要求的 classpath 目录。

官方：

https://jdbc.postgresql.org/

## 8.10 初始化数据库

DolphinScheduler 必须先完成数据库 Schema 初始化。

检查：

```
find tools bin -type f \
\( -name '*upgrade*' -o -name '*schema*' \)
```

按 3.4.3 官方安装包提供的初始化或升级工具执行。

初始化前确认：

1. PostgreSQL 已启动。
2. dolphinscheduler 数据库已创建。
3. 用户 dolphinscheduler 可以连接。
4. JDBC Driver 可以正常加载。
5. 数据库为空或已经完成备份。

执行后检查：

```
psql -h 127.0.0.1 \
-U dolphinscheduler \
-d dolphinscheduler \
-c '\dt'
```

应该可以看到 DolphinScheduler 元数据表。

不要直接使用其他版本的初始化 SQL。

## 8.11 配置单机伪集群

检查安装配置：

```
ls -l bin/env/

ls -l bin/
```

按照 3.4.3 官方 `install_env.sh` 及伪集群配置要求设置：

- Master 主机：10.2.1.151
- Worker 主机：10.2.1.151
- API Server：10.2.1.151
- Alert Server：10.2.1.151

当前只部署一个物理节点，因此所有角色都在同一台 VM。

如果安装脚本使用 SSH/SCP 进行节点分发，应先完成 dw 用户的本机 SSH 免密配置。

## 8.12 配置本机 SSH 免密

```
su - dw
```

执行：

```
ssh-keygen -t rsa -b 4096
```

将公钥添加到授权文件：

```
cat ~/.ssh/id_rsa.pub >> ~/.ssh/authorized_keys

chmod 700 ~/.ssh

chmod 600 ~/.ssh/authorized_keys
```

测试：

```
ssh 127.0.0.1 hostname

ssh 10.2.1.151 hostname
```

如使用 SSH 首次连接，应先确认主机指纹。

## 8.13 执行安装脚本

检查：

```
ls -l bin/install.sh
```

确认配置无误后，执行官方安装脚本：

```
bash bin/install.sh
```

该步骤应根据 3.4.3 对应伪集群安装脚本的实际参数及配置要求执行。

## 8.14 启动 DolphinScheduler

```
bash bin/start-all.sh
```

检查状态：

```
bash bin/status-all.sh
```

如果脚本启动失败，检查：

```
api-server/logs/

master-server/logs/

worker-server/logs/

alert-server/logs/
```

## 8.15 检查进程

```
jps -l
```

检查监听端口：

```
ss -lntp
```

## 8.16 访问 Web UI

浏览器：

```
http://10.2.1.151:12345/dolphinscheduler
```

如果实际 API/UI 端口或访问路径不同，以 3.4.3 配置文件为准。

登录后检查：

- 项目管理。
- 工作流定义。
- 任务定义。
- 数据源管理。
- 资源管理。
- 任务实例。
- 调度管理。

## 8.17 停止 DolphinScheduler

```
bash bin/stop-all.sh
```

查看：

```
bash bin/status-all.sh
```

# 第九章 SeaTunnel 与 DolphinScheduler 整合

## 9.1 整合方式

第一阶段采用 Shell Task 调用 SeaTunnel。

```
DolphinScheduler
       |
       v
    Shell Task
       |
       v
  SeaTunnel Job
       |
       v
 Oracle / MySQL
       |
       v
     Doris
```

先完成任务调用和状态检查，再考虑自定义插件。

## 9.2 创建任务脚本目录

```
mkdir -p /opt/dw/scripts

mkdir -p /var/log/dw/seatunnel
```

## 9.3 创建测试脚本

```
vim /opt/dw/scripts/seatunnel_test.sh
```

内容：

```
#!/bin/bash

set -euo pipefail

export JAVA_HOME=/usr/lib/jvm/java-17-openjdk

export SEATUNNEL_HOME=/opt/seatunnel/seatunnel

JOB_CONF="/opt/seatunnel/seatunnel/jobs/test.conf"

LOG_DIR="/var/log/dw/seatunnel"

mkdir -p "$LOG_DIR"

LOG_FILE="$LOG_DIR/test_$(date +%Y%m%d_%H%M%S).log"

echo "===== SeaTunnel START ====="

"$SEATUNNEL_HOME/bin/seatunnel.sh" \
-c "$JOB_CONF" \
2>&1 | tee "$LOG_FILE"

echo "===== SeaTunnel SUCCESS ====="
```

授权：

```
chmod +x /opt/dw/scripts/seatunnel_test.sh
```

## 9.4 本机执行测试

```
su - dw

/opt/dw/scripts/seatunnel_test.sh
```

确认成功后再进行 DolphinScheduler 调度。

注意：上面的脚本是本地提交模式示例。如果最终使用长期运行的 Zeta 集群，应改为远程提交方式，并由调度脚本管理任务 ID、执行状态、超时及失败处理。

## 9.5 DolphinScheduler 创建工作流

登录：

```
http://10.2.1.151:12345/dolphinscheduler
```

操作：

1. 创建项目：dw。
2. 创建工作流：SeaTunnel_Test。
3. 新建 Shell Task。
4. 选择 Worker Group：default。
5. 设置执行用户：dw。
6. 输入命令：

```
/opt/dw/scripts/seatunnel_test.sh
```

1. 保存。
2. 运行工作流。
3. 检查任务日志。
4. 确认任务执行成功。

# 第十章 Doris 数据写入测试

## 10.1 检查 Doris 连接

在 VM02：

```
nc -zv 10.2.1.150 9030

nc -zv 10.2.1.150 8030

nc -zv 10.2.1.150 8040
```

## 10.2 创建 Doris 测试账号

在 VM01 连接 Doris：

```
mysql -h 10.2.1.150 -P 9030 -uroot
```

创建账号：

```
CREATE USER 'etl_user'@'10.2.1.151'
IDENTIFIED BY '替换为强密码';
```

授权：

```
GRANT SELECT_PRIV, LOAD_PRIV, CREATE_PRIV
ON ods_test.*
TO 'etl_user'@'10.2.1.151';
```

按实际任务需要调整权限，不建议直接授予所有数据库的 ALL PRIVILEGES。

## 10.3 创建测试表

```
USE ods_test;

CREATE TABLE test_user
(
    id BIGINT,
    user_name VARCHAR(100),
    create_time DATETIME
)
DUPLICATE KEY(id)
DISTRIBUTED BY HASH(id) BUCKETS 1
PROPERTIES
(
    "replication_num" = "1"
);
```

## 10.4 SeaTunnel Doris Sink

建立：

```
vim /opt/seatunnel/seatunnel/jobs/test_doris.conf
```

配置结构示例：

```
env {
  job.mode = "BATCH"
  job.name = "test_doris"
}

source {
  FakeSource {
    result_table_name = "test"

    row.num = 10

    schema = {
      fields {
        id = "int"
        name = "string"
      }
    }
  }
}

sink {
  Doris {
    fenodes = "10.2.1.150:8030"

    username = "etl_user"

    password = "替换为强密码"

    database = "ods_test"

    table = "test_user"

    doris.config {
      format = "json"
      read_json_by_line = "true"
    }
  }
}
```

注意：

这是 Connector 配置示意，不应在未核对 3.1.0 Doris Sink 文档及安装插件的情况下直接投入生产。还需要核对字段映射、数据类型、写入模式和 Stream Load 参数。

## 10.5 执行任务

```
/opt/seatunnel/seatunnel/bin/seatunnel.sh \
-c /opt/seatunnel/seatunnel/jobs/test_doris.conf
```

## 10.6 验证数据

VM01：

```
SELECT COUNT(*) FROM ods_test.test_user;

SELECT * FROM ods_test.test_user;
```

确认数据成功写入。

# 第十一章 防火墙及端口规划

## 11.1 VM01 Doris 端口

| 端口 | 用途         |
| ---- | ------------ |
| 8030 | FE HTTP      |
| 9030 | FE MySQL     |
| 9010 | FE Edit Log  |
| 9020 | FE RPC       |
| 8040 | BE HTTP      |
| 9050 | BE Heartbeat |
| 9060 | BE Service   |
| 8060 | BE BRPC      |

## 11.2 VM02 端口

| 端口                      | 用途                    |
| ------------------------- | ----------------------- |
| 2181                      | ZooKeeper Client        |
| 5432                      | PostgreSQL              |
| 12345                     | DolphinScheduler UI/API |
| SeaTunnel Engine          | 按实际配置              |
| DolphinScheduler 内部通信 | 按实际配置              |

## 11.3 VM01 开放规则示例

```
firewall-cmd --permanent \
--add-rich-rule='rule family="ipv4" source address="10.2.1.151" port port="8030" protocol="tcp" accept'

firewall-cmd --permanent \
--add-rich-rule='rule family="ipv4" source address="10.2.1.151" port port="9030" protocol="tcp" accept'

firewall-cmd --permanent \
--add-rich-rule='rule family="ipv4" source address="10.2.1.151" port port="8040" protocol="tcp" accept'

firewall-cmd --reload
```

Doris FE/BE 内部通信还需根据部署及连接关系开放相应端口。

## 11.4 VM02 管理页面

建议只对管理网段开放：

```
firewall-cmd --permanent \
--add-rich-rule='rule family="ipv4" source address="10.2.1.0/24" port port="12345" protocol="tcp" accept'

firewall-cmd --reload
```

实际开放范围应替换成企业管理网段。

# 第十二章 日志、备份与运维

## 12.1 Doris 日志

FE：

```
/opt/doris/fe/log/
```

BE：

```
/opt/doris/be/log/
```

查看：

```
tail -100 /opt/doris/fe/log/fe.log

tail -100 /opt/doris/be/log/be.log
```

## 12.2 SeaTunnel 日志

```
/var/log/dw/seatunnel/
```

查看：

```
tail -100 /var/log/dw/seatunnel/*.log
```

## 12.3 DolphinScheduler 日志

```
/opt/dolphinscheduler/dolphinscheduler/
```

具体日志目录以发行包配置为准。

## 12.4 PostgreSQL 备份

建立备份目录：

```
mkdir -p /backup/dw/postgresql
```

备份：

```
su - postgres

pg_dump -Fc dolphinscheduler \
> /backup/dw/postgresql/dolphinscheduler_$(date +%Y%m%d).dump
```

恢复：

```
pg_restore \
-h 127.0.0.1 \
-U dolphinscheduler \
-d dolphinscheduler \
/backup/dw/postgresql/dolphinscheduler_YYYYMMDD.dump
```

恢复前应确认数据库状态并制定覆盖恢复方案。

## 12.5 Doris 备份

Doris 数据必须采用 Doris 支持的备份恢复机制，或经过验证的一致性备份方案。

不要直接把正在运行中的 BE storage 目录用普通 cp 当作完整备份。

建议规划：

- FE 元数据备份。
- BE 数据备份。
- 备份文件独立存储。
- 备份周期。
- 保留策略。
- 恢复演练。

## 12.6 定期检查

```
df -h

free -h

top

iostat -xz 1 5

ss -lntp

systemctl --failed
```

# 第十三章 安装验收标准

| 序号 | 验收项目         | 验收标准             |
| ---- | ---------------- | -------------------- |
| 1    | Rocky Linux      | 两台系统正常         |
| 2    | JDK              | Java 17 正常         |
| 3    | Doris FE         | 正常启动             |
| 4    | Doris BE         | Alive=true           |
| 5    | Doris SQL        | 建表、插入、查询成功 |
| 6    | FE 元数据        | 位于指定目录         |
| 7    | BE 数据          | 位于指定目录         |
| 8    | Doris 日志       | 位于指定目录         |
| 9    | PostgreSQL       | 数据库正常连接       |
| 10   | ZooKeeper        | 正常运行             |
| 11   | SeaTunnel        | 测试任务成功         |
| 12   | Connector        | 所需插件加载正常     |
| 13   | DolphinScheduler | UI 正常登录          |
| 14   | 工作流           | 可以正常调度         |
| 15   | 整合测试         | 可以调用 SeaTunnel   |
| 16   | Doris Sink       | 成功写入数据         |
| 17   | 备份             | 已完成备份和恢复验证 |

# 第十四章 后续扩展规划

第一阶段不安装以下两个管理组件。

## 14.1 DataSophon

后续根据实际管理需求评估：

- 集群服务管理。
- 主机资源管理。
- 服务部署。
- 服务启停。
- 服务监控。

DataSophon 本身也需要独立的服务依赖、管理节点和 Worker 配置，不能简单视为一个轻量 Web 管理界面。

## 14.2 Doris Manager

第一阶段通过 Doris 自带的管理能力、SQL 和监控工具维护。

后续根据 Doris 版本兼容性、项目维护状态及实际管理需求评估是否部署 Doris Manager。

# 第十五章 官方参考文档

## Apache Doris

- 官网：https://doris.apache.org/
- 下载：https://doris.apache.org/download/
- 安装：https://doris.apache.org/docs/4.x/install/
- 环境检查：https://doris.apache.org/docs/4.x/install/preparation/env-checking/
- FE 配置：https://doris.apache.org/docs/4.x/admin-manual/config/fe-config/
- BE 配置：https://doris.apache.org/docs/4.x/admin-manual/config/be-config/

## Apache SeaTunnel

- 官网：https://seatunnel.apache.org/
- 下载与安装：https://seatunnel.apache.org/docs/3.1.0/getting-started/locally/deployment/
- Zeta Engine：https://seatunnel.apache.org/docs/3.1.0/engines/zeta/
- Connector：https://seatunnel.apache.org/docs/3.1.0/connectors/

## Apache DolphinScheduler

- 官网：https://dolphinscheduler.apache.org/
- 官方文档：https://dolphinscheduler.apache.org/docs/
- GitHub：https://github.com/apache/dolphinscheduler
- 发行版本：https://github.com/apache/dolphinscheduler/releases

## PostgreSQL

- 官网：https://www.postgresql.org/
- PostgreSQL 16：https://www.postgresql.org/docs/16/

## ZooKeeper

- 官网：https://zookeeper.apache.org/
- 文档：https://zookeeper.apache.org/doc/current/

# 文档结束

**项目部署目标：**

Rocky Linux 9.9 双 VM 环境下完成 Apache Doris、Apache SeaTunnel、Apache DolphinScheduler 的安装、配置、启动、数据同步及任务调度整合。

**Doris 目录规范固定为：**

```
/opt/doris/fe
/opt/doris/be

/data/doris/fe/doris-meta
/data/doris/be/storage

/opt/doris/fe/log
/opt/doris/be/log
```

后续所有 Doris 安装、启停、备份、监控及运维脚本均遵循此目录规范。
