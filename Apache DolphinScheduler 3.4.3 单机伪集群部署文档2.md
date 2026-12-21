# Apache DolphinScheduler 3.4.3 单机伪集群部署文档

> 主机 dw-etl01 ｜ 部署用户 dolphinscheduler ｜ Web/API 端口 12345 ｜ 版本 v1.0 ｜ 2026-12-21
>
> 环境：Rocky Linux 9.9 · OpenJDK 8（系统默认保留 JDK 17）· PostgreSQL 16 · ZooKeeper 3.9.7 · Apache SeaTunnel

---

## 目录

1. 部署规划
2. 部署前检查
3. 创建 DolphinScheduler 运行用户
4. 配置 SSH 免密登录
5. 创建部署目录
6. 下载 DolphinScheduler 3.4.3
7. 解压安装包
8. 安装插件依赖
9. 确认 OpenJDK 8 环境（已安装）
10. 初始化 PostgreSQL 元数据库
11. 配置 dolphinscheduler_env.sh
12. 初始化元数据表结构
13. 启动服务与状态验证
14. 登录与基础配置
15. 生产化建议与排错速查
    附录：后续命令速查清单

---

## 读前必看 · 关键结论

1. 已完成的 1–9 章（环境检查、建用户、目录、下载解压、插件安装）无需重做，直接用已解压的 `/opt/dolphinscheduler-dist` 继续即可。
2. 机器上的 Java 17 不能直接用于 DolphinScheduler 3.4.3：官方仅支持 JDK 8 或 11。已确认 JDK 8（1.8.0.514.b01）与 17 共存安装完毕，只需在 env 文件里把 JAVA_HOME 指向 JDK 8，系统默认 17 保持不动。
3. 3.4.3 已取消一键 `install.sh` 部署方式，改为直接改 `bin/env/dolphinscheduler_env.sh` 后逐个启动服务，网上旧教程不适用。
4. 剩余主线：指定 JDK 8 路径 → 建库 → 配 env → 初始化表 → 起 4 个服务 → 登录 12345。

> **原稿两处需要更正**（原章节正文保留，以此处为准）：
>
> - ① 第 2.2 节的"Java 17 保留不切换"是对系统默认而言；DolphinScheduler 自身必须用 JDK 8，见第 10 章。
> - ② 第 8.4 节要检查的 `bin/install.sh` 在 3.4.3 发行包中不存在，忽略该项；只需确认 `install-plugins.sh` 与 `tools/bin/upgrade-schema.sh` 存在即可。
>
> 另：3.4.3 单机伪集群不依赖 SSH 免密分发（第 5 章保留无害）；`/opt/dolphinscheduler` 空目录在此版本无需使用，实际运行目录就是 `/opt/dolphinscheduler-dist`。

**从当前进度到服务可用的六步主线：**

```
当前进度：插件已安装
      │
      ▼
1 指定 JDK 8（已装）
      │
      ▼
2 初始化 PG 元数据库
      │
      ▼
3 配置 env 文件
      │
      ▼
4 初始化表结构
      │
      ▼
5 启动四个服务
      │
      ▼
6 登录 UI 验证
```

---

## 1. 部署规划

本章给出服务器环境、部署架构和伪集群模式边界，是后续所有配置操作的基准。

### 1.1 服务器环境

| 项目                  | 配置                       |
| --------------------- | -------------------------- |
| 主机名                | dw-etl01                   |
| 操作系统              | Rocky Linux 9.9            |
| DolphinScheduler 版本 | 3.4.3                      |
| 部署模式              | Pseudo-Cluster 单机伪集群  |
| Java                  | 独立使用 OpenJDK 8         |
| 系统默认 Java         | 保留 OpenJDK 17            |
| 部署用户              | dolphinscheduler           |
| 安装目录              | /opt/dolphinscheduler      |
| 安装包暂存目录        | /opt/dolphinscheduler-dist |
| 数据目录              | /data/dolphinscheduler     |
| PostgreSQL            | 127.0.0.1:5432             |
| ZooKeeper             | 127.0.0.1:2181             |
| Web/API 端口          | 12345                      |

### 1.2 部署架构

```
dw-etl01
│
├── PostgreSQL 16
│   └── 127.0.0.1:5432
│       └── dolphinscheduler
│
├── ZooKeeper 3.9.7
│   └── 127.0.0.1:2181
│
├── DolphinScheduler 3.4.3
│   ├── API Server
│   ├── Master Server
│   ├── Worker Server
│   └── Alert Server
│
└── Apache SeaTunnel
    └── /opt/seatunnel
```

### 1.3 部署模式说明

本次采用单机伪集群模式：

- Master、Worker、API、Alert 分别作为独立服务运行。
- PostgreSQL 保存 DolphinScheduler 元数据。
- ZooKeeper 提供注册与协调服务。
- 不使用 DolphinScheduler Standalone 默认的 H2 数据库。
- 不使用内置测试 ZooKeeper。

该模式适合当前测试及功能验证。后续生产部署建议将 Master、Worker、API 和 ZooKeeper 按业务规模拆分到不同服务器。

---

## 2. 部署前检查

以下操作以 root 用户执行。

### 2.1 检查系统

```bash
hostname
cat /etc/redhat-release
uname -r
free -h
df -h
```

确认主机名：dw-etl01

### 2.2 检查 Java 17

```bash
java -version
echo $JAVA_HOME
readlink -f $(which java)
```

当前系统默认 Java 17 保留，不进行全局切换。

### 2.3 检查 PostgreSQL

```bash
systemctl status postgresql-16 --no-pager
ss -lntp | grep ':5432'
```

测试数据库：

```bash
psql -h 127.0.0.1 -p 5432 \
-U dolphinscheduler \
-d dolphinscheduler \
-W \
-c "SELECT current_database(), current_user;"
```

### 2.4 检查 ZooKeeper

```bash
systemctl status zookeeper --no-pager
ss -lntp | grep ':2181'
echo ruok | nc 127.0.0.1 2181
```

预期：imok

### 2.5 检查 SSH

```bash
systemctl status sshd --no-pager
ss -lntp | grep ':22'
```

确保 SSH 服务正常。

---

## 4. 创建 DolphinScheduler 运行用户

创建专用运行用户并配置免密 sudo，为任务的多租户切换提供权限基础。

### 4.1 创建用户

```bash
id dolphinscheduler >/dev/null 2>&1 || \
useradd -m -s /bin/bash dolphinscheduler
```

检查：

```bash
id dolphinscheduler
getent passwd dolphinscheduler
```

### 4.2 配置 sudo 权限

DolphinScheduler 运行任务时需要切换 Linux 用户，因此部署账号需要 sudo 权限。

创建 sudoers 配置：

```bash
cat > /etc/sudoers.d/dolphinscheduler <<'EOF'
dolphinscheduler ALL=(ALL) NOPASSWD: ALL
EOF
```

设置权限：

```bash
chmod 440 /etc/sudoers.d/dolphinscheduler
```

检查：

```bash
visudo -cf /etc/sudoers
```

使用部署用户验证：

```bash
su - dolphinscheduler
sudo -n whoami
exit
```

预期：root

注意：该配置授予部署用户较高系统权限。生产环境应结合实际任务用户和权限要求进一步收敛。

---

## 5. 配置 SSH 免密登录

单机伪集群部署脚本需要通过 SSH 执行本机部署操作。

### 5.1 创建 SSH 密钥

```bash
su - dolphinscheduler
```

执行：

```bash
mkdir -p ~/.ssh
chmod 700 ~/.ssh
ssh-keygen -t rsa -b 4096 \
-N "" \
-f ~/.ssh/id_rsa
```

### 5.2 配置 authorized_keys

```bash
cat ~/.ssh/id_rsa.pub >> ~/.ssh/authorized_keys
chmod 600 ~/.ssh/authorized_keys
```

### 5.3 测试 SSH

首次连接：

```bash
ssh -o StrictHostKeyChecking=accept-new localhost hostname
```

再次测试免密：

```bash
ssh -o BatchMode=yes localhost hostname
```

预期：dw-etl01

退出：

```bash
exit
```

---

## 6. 创建部署目录

以 root 用户执行：

```bash
mkdir -p /opt/dolphinscheduler
mkdir -p /opt/dolphinscheduler-dist
mkdir -p /data/dolphinscheduler
```

设置目录权限：

```bash
chown -R dolphinscheduler:dolphinscheduler \
/opt/dolphinscheduler
chown -R dolphinscheduler:dolphinscheduler \
/opt/dolphinscheduler-dist
chown -R dolphinscheduler:dolphinscheduler \
/data/dolphinscheduler
chmod 750 /data/dolphinscheduler
```

目录规划：

```
/opt
├── dolphinscheduler
│   └── 正式运行目录
│
├── dolphinscheduler-dist
│   └── 安装包解压暂存目录
│
└── seatunnel
    └── 已部署的 SeaTunnel

/data
└── dolphinscheduler
    └── DolphinScheduler 数据目录
```

---

## 7. 下载 DolphinScheduler 3.4.3

下载官方二进制包并做 SHA512 校验，确保安装包完整可信。

### 7.1 下载官方二进制包

```bash
cd /opt
wget https://downloads.apache.org/dolphinscheduler/3.4.3/apache-dolphinscheduler-3.4.3-bin.tar.gz
wget https://downloads.apache.org/dolphinscheduler/3.4.3/apache-dolphinscheduler-3.4.3-bin.tar.gz.sha512
```

注意：

- 必须下载：`apache-dolphinscheduler-3.4.3-bin.tar.gz`
- 不要下载：`apache-dolphinscheduler-3.4.3-src.tar.gz`

### 7.2 校验文件

```bash
sha512sum -c apache-dolphinscheduler-3.4.3-bin.tar.gz.sha512
```

预期：

```
apache-dolphinscheduler-3.4.3-bin.tar.gz: OK
```

如果下载地址无法访问，可以使用 Apache 镜像站下载同版本二进制包，再使用官方 SHA512 文件校验。

### 7.3 检查安装包

```bash
ls -lh /opt/apache-dolphinscheduler-3.4.3-bin.tar.gz
```

---

## 8. 解压安装包

把二进制包解压到暂存目录并检查目录结构与关键脚本是否齐全。

### 8.1 解压到暂存目录

```bash
tar -xzf /opt/apache-dolphinscheduler-3.4.3-bin.tar.gz \
-C /opt/dolphinscheduler-dist \
--strip-components=1
```

### 8.2 设置权限

```bash
chown -R dolphinscheduler:dolphinscheduler \
/opt/dolphinscheduler-dist
```

### 8.3 检查目录结构

```bash
ls -lah /opt/dolphinscheduler-dist
```

确认存在以下目录：

- bin
- alert-server
- api-server
- master-server
- worker-server
- tools
- conf

### 8.4 检查部署脚本

```bash
ls -l /opt/dolphinscheduler-dist/bin/install.sh
ls -l /opt/dolphinscheduler-dist/bin/install-plugins.sh
ls -l /opt/dolphinscheduler-dist/tools/bin/upgrade-schema.sh
```

> 注意：第一项 `bin/install.sh` 在 3.4.3 中不存在，忽略即可；只需确认后两项存在。

---

## 9. 安装插件依赖

从 DolphinScheduler 3.3.0 开始，二进制包不再默认包含全部插件依赖，需要单独下载。

### 9.1 安装插件

切换部署用户：

```bash
su - dolphinscheduler
```

执行：

```bash
cd /opt/dolphinscheduler-dist
bash ./bin/install-plugins.sh 3.4.3
```

---

## 10. 确认 OpenJDK 8 环境（已安装）

当前机器已同时安装 JDK 8（1.8.0.514.b01）与 JDK 17。本章确认 JDK 8 的真实路径，后续只需在 env 文件中指定，无需改动系统默认 17。

### 10.1 为什么必须装 JDK 8

DolphinScheduler 3.4.3 的编译与运行基线是 Java 8，官方文档明确支持 JDK 1.8 或 11，不兼容 Java 17。用 Java 17 启动会在服务日志里出现类访问或模块相关异常，导致 Master / Worker / API 起不来。当前已与系统默认 17 共存安装 JDK 8，只让 DolphinScheduler 的启动脚本使用 JDK 8，不改变系统全局 `java`。

### 10.2 验证已安装的 JDK

```bash
# 查看已安装的多个 JDK 版本（已确认 1.8 与 17 均在）
sudo alternatives --list java
ls -d /usr/lib/jvm/java-1.8.0-openjdk*

# 确认系统默认仍是 17（不需要改动）
java -version
```

预期：`alternatives` 里同时出现 1.8 与 17；`java -version` 仍显示 17，这是期望状态。JDK 8 已安装，**无需再执行 dnf install**。

### 10.3 让 DolphinScheduler 用 JDK 8

不在系统层面切换，而是在第 12 章的 env 文件里把 `JAVA_HOME` 指向 JDK 8 实际路径。你这台机器上 `java-1.8.0-openjdk` 与 `java-1.8.0` 都是软链接，真实的版本号目录是 `java-1.8.0-openjdk-1.8.0.514.b01-1.2.el9.x86_64`。

```bash
# 取 JDK 8 真实路径，记下输出，填到 env 文件的 JAVA_HOME
readlink -f /usr/lib/jvm/java-1.8.0-openjdk

# 本机实际输出：/usr/lib/jvm/java-1.8.0-openjdk-1.8.0.514.b01-1.2.el9.x86_64
```

---

## 11. 初始化 PostgreSQL 元数据库

元数据库保存调度核心数据，本章完成建库、建用户与 TCP 连接授权。

### 11.1 建库与建用户

元数据库保存工作流定义、任务实例、用户权限等核心数据，必须事先创建。以 postgres 系统用户执行：

```bash
sudo -u postgres psql
```

```sql
CREATE DATABASE dolphinscheduler;
CREATE USER dolphinscheduler WITH PASSWORD 'DolphinScheduler@123';
ALTER DATABASE dolphinscheduler OWNER TO dolphinscheduler;
\q
```

密码请按现场规范替换，后面 env 文件要填同一个值。

### 11.2 配置连接授权

即使 DolphinScheduler 与 PostgreSQL 在同一台机器，应用也是通过 TCP 127.0.0.1 连接，需要在 `pg_hba.conf` 里给该库、该用户放行 md5 认证。

```bash
PGDATA=$(sudo -u postgres psql -tAc "show data_directory")

echo "host    dolphinscheduler    dolphinscheduler    127.0.0.1/32    md5" | sudo tee -a "$PGDATA/pg_hba.conf"

sudo -u postgres pg_ctl reload -D "$PGDATA"
```

### 11.3 验证连接

```bash
psql -h 127.0.0.1 -p 5432 -U dolphinscheduler -d dolphinscheduler \
  -c "SELECT current_database(), current_user;"
```

预期返回 `dolphinscheduler / dolphinscheduler`，密码提示输入第 11.1 节设置的密码。

---

## 12. 配置 dolphinscheduler_env.sh

3.4.3 的环境配置集中在 env 文件，本章给出必须修改的关键项。

### 12.1 关键点

3.4.3 把集中的环境配置放在 `bin/env/dolphinscheduler_env.sh`，由它覆盖各服务 `application.yaml` 中的同名项。以 dolphinscheduler 用户编辑：

```bash
su - dolphinscheduler
vi /opt/dolphinscheduler-dist/bin/env/dolphinscheduler_env.sh
```

### 12.2 需要修改的配置项

```bash
# 指向 JDK 8 的真实路径（第 10.3 节 readlink 的输出）
export JAVA_HOME=/usr/lib/jvm/java-1.8.0-openjdk-1.8.0.514.b01-1.2.el9.x86_64

# 数据库：类型、连接串、账号、密码
export DATABASE=postgresql
export SPRING_PROFILES_ACTIVE=${DATABASE}
export SPRING_DATASOURCE_URL="jdbc:postgresql://127.0.0.1:5432/dolphinscheduler"
export SPRING_DATASOURCE_USERNAME=dolphinscheduler
export SPRING_DATASOURCE_PASSWORD=DolphinScheduler@123

# 服务端：缓存与时区
export SPRING_CACHE_TYPE=none
export SPRING_JACKSON_TIME_ZONE=Asia/Shanghai

# 注册中心：ZooKeeper
export REGISTRY_TYPE=zookeeper
export REGISTRY_ZOOKEEPER_CONNECT_STRING=127.0.0.1:2181
```

> **时区不要用 CST：** CST 是多个时区的歧义缩写，会导致定时调度时间错乱。明确写 `Asia/Shanghai`。若使用 MySQL 作为元数据库还需注意 serverTimezone，本方案用 PostgreSQL 不涉及。

### 12.3 资源中心目录（可选）

默认资源中心在 `/tmp/dolphinscheduler`，机器重启会被清理。规划中的 `/data/dolphinscheduler` 可在 `conf/common.properties` 里把 resource 相关目录改到该路径，属主保持 dolphinscheduler。

---

## 13. 初始化元数据表结构

配置好 env 后，用自带脚本按当前数据库配置建表。这一步只需执行一次。

```bash
cd /opt/dolphinscheduler-dist
bash tools/bin/upgrade-schema.sh
```

验证表是否创建成功：

```bash
psql -h 127.0.0.1 -U dolphinscheduler -d dolphinscheduler -c "\dt" | head -20
```

若报连接错误，先在当前 shell 执行 `source bin/env/dolphinscheduler_env.sh` 让环境变量生效，再重跑脚本。

---

## 14. 启动服务与状态验证

表结构就绪后按顺序启动四个独立服务，并用 `jps` 验证进程。

### 14.1 按顺序启动四个服务

```bash
cd /opt/dolphinscheduler-dist

bash ./bin/dolphinscheduler-daemon.sh start master-server
bash ./bin/dolphinscheduler-daemon.sh start worker-server
bash ./bin/dolphinscheduler-daemon.sh start api-server
bash ./bin/dolphinscheduler-daemon.sh start alert-server
```

### 14.2 验证状态

```bash
bash ./bin/dolphinscheduler-daemon.sh status master-server
bash ./bin/dolphinscheduler-daemon.sh status worker-server
bash ./bin/dolphinscheduler-daemon.sh status api-server
bash ./bin/dolphinscheduler-daemon.sh status alert-server

jps
```

`jps` 应看到 `MasterServer`、`WorkerServer`、`ApiApplicationServer`、`AlertServer`。运行日志在各服务的 `logs/` 目录，排错优先看这里。

---

## 15. 登录与基础配置

浏览器访问 `http://dw-etl01:12345/dolphinscheduler/ui`，默认账号密码为 `admin / dolphinscheduler123`，首次登录后立即修改密码。若无法访问，检查 api-server 状态与防火墙端口：

```bash
sudo firewall-cmd --permanent --add-port=12345/tcp
sudo firewall-cmd --reload
```

登录后在"安全中心 → 租户管理"创建与 Linux 用户对应的租户，Worker 才能以正确租户提交任务；按需接入 `/opt/seatunnel` 前，先在 `conf/plugins_config` 中加入对应任务插件并重新执行 `install-plugins.sh`。

---

## 16. 生产化建议与排错速查

### 16.1 常见问题

| 现象                                      | 排查方向                                                     |
| ----------------------------------------- | ------------------------------------------------------------ |
| 服务起不来，日志有 ClassNotFoundException | 缺插件依赖；检查 plugins_config 并重跑 install-plugins.sh 3.4.3 |
| Master / Worker 反复退出                  | 确认 JAVA_HOME 指向 JDK 8 而非 17                            |
| 连不上数据库                              | 核对 env 里的连接串、密码、pg_hba.conf 授权及 pg_ctl reload  |
| UI 打不开                                 | api-server 状态、12345 端口防火墙、浏览器地址带 /dolphinscheduler/ui |
| 调度时间偏移                              | SPRING_JACKSON_TIME_ZONE 改为 Asia/Shanghai，不用 CST        |
| Worker 不注册                             | `echo ruok | nc 127.0.0.1 2181` 确认 ZooKeeper 正常，核对注册中心连接串 |
| 资源文件重启后丢失                        | 把 resource 目录从 /tmp 改到 /data/dolphinscheduler          |

### 16.2 生产化建议

当前单机伪集群适合测试与功能验证。生产环境建议把 Master、Worker、API、Alert 与 ZooKeeper 按业务规模拆分到不同服务器，PostgreSQL 做主从或高可用，元数据库纳入备份；同时收敛第 4 章的 sudo 免密权限，按实际任务用户最小化授权。

---

## 附录：后续命令速查清单

从当前进度（插件已装）到可登录，按顺序执行以下命令。执行前请把密码、JDK 路径替换为现场实际值。

```bash
# 1) 确认 JDK 8（已安装，取真实路径填到 env）
readlink -f /usr/lib/jvm/java-1.8.0-openjdk
# → /usr/lib/jvm/java-1.8.0-openjdk-1.8.0.514.b01-1.2.el9.x86_64

# 2) 初始化元数据库（按提示输入密码）
sudo -u postgres psql
CREATE DATABASE dolphinscheduler;
CREATE USER dolphinscheduler WITH PASSWORD 'DolphinScheduler@123';
ALTER DATABASE dolphinscheduler OWNER TO dolphinscheduler;
\q

PGDATA=$(sudo -u postgres psql -tAc "show data_directory")
echo "host    dolphinscheduler    dolphinscheduler    127.0.0.1/32    md5" | sudo tee -a "$PGDATA/pg_hba.conf"
sudo -u postgres pg_ctl reload -D "$PGDATA"

# 3) 编辑 bin/env/dolphinscheduler_env.sh，设置 JAVA_HOME / 数据库 / 时区 / 注册中心
su - dolphinscheduler
vi /opt/dolphinscheduler-dist/bin/env/dolphinscheduler_env.sh

# 4) 初始化表结构
cd /opt/dolphinscheduler-dist
bash tools/bin/upgrade-schema.sh

# 5) 启动四个服务
bash ./bin/dolphinscheduler-daemon.sh start master-server
bash ./bin/dolphinscheduler-daemon.sh start worker-server
bash ./bin/dolphinscheduler-daemon.sh start api-server
bash ./bin/dolphinscheduler-daemon.sh start alert-server

# 6) 验证并登录
jps
# 浏览器打开 http://dw-etl01:12345/dolphinscheduler/ui
```

---

本文技术参数以 Apache DolphinScheduler 3.4.3 官方文档为准；JDK 路径、数据库密码、时区按现场环境确认。
