# Apache DolphinScheduler 3.4.3 单机伪集群部署文档

## 1. 部署规划

### 1.1 服务器环境

| 项目 | 配置 |
|---|---|
| 主机名 | dw-etl01 |
| 操作系统 | Rocky Linux 9.9 |
| DolphinScheduler 版本 | 3.4.3 |
| 部署模式 | Pseudo-Cluster 单机伪集群 |
| Java | 独立使用 OpenJDK 8 |
| 系统默认 Java | 保留 OpenJDK 17 |
| 部署用户 | dolphinscheduler |
| 安装目录 | /opt/dolphinscheduler |
| 安装包暂存目录 | /opt/dolphinscheduler-dist |
| 数据目录 | /data/dolphinscheduler |
| PostgreSQL | 127.0.0.1:5432 |
| ZooKeeper | 127.0.0.1:2181 |
| Web/API 端口 | 12345 |

### 1.2 部署架构

```text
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

确认主机名：

```text
dw-etl01
```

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

预期：

```text
imok
```

### 2.5 检查 SSH

```bash
systemctl status sshd --no-pager

ss -lntp | grep ':22'
```

确保 SSH 服务正常。

---

## 3. 安装 Java 8（与 Java 17 并行）

### 3.1 检查 Java 8 软件包

```bash
dnf list --available 'java-1.8.0-openjdk*'
```

如果软件源提供 Java 8，安装：

```bash
dnf install -y \
  java-1.8.0-openjdk \
  java-1.8.0-openjdk-devel
```

如果软件源没有 Java 8 软件包，先停止此步骤，确认可用软件源及 DolphinScheduler 对应版本的 JDK 要求，不要直接修改系统默认 Java。

### 3.2 查找 Java 8 路径

```bash
find /usr/lib/jvm \
  -type f \
  -path '*/bin/java' \
  -print
```

确认 Java 8 对应的可执行文件路径。

例如：

```text
/usr/lib/jvm/java-1.8.0-openjdk/bin/java
```

实际路径以服务器输出为准。

### 3.3 检查 Java 8 版本

将下面路径替换为实际查到的路径：

```bash
/usr/lib/jvm/java-1.8.0-openjdk/bin/java -version
```

预期：

```text
openjdk version "1.8.0_xxx"
```

注意：

- 不修改系统默认 Java。
- 不影响 SeaTunnel 使用 Java 17。
- DolphinScheduler 单独配置 Java 8。

---

## 4. 创建 DolphinScheduler 运行用户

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

预期：

```text
root
```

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

预期：

```text
dw-etl01
```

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

```text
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

### 7.1 下载官方二进制包

```bash
cd /opt

wget https://downloads.apache.org/dolphinscheduler/3.4.3/apache-dolphinscheduler-3.4.3-bin.tar.gz

wget https://downloads.apache.org/dolphinscheduler/3.4.3/apache-dolphinscheduler-3.4.3-bin.tar.gz.sha512
```

注意：

必须下载：

```text
apache-dolphinscheduler-3.4.3-bin.tar.gz
```

不要下载：

```text
apache-dolphinscheduler-3.4.3-src.tar.gz
```

### 7.2 校验文件

```bash
sha512sum -c apache-dolphinscheduler-3.4.3-bin.tar.gz.sha512
```

预期：

```text
apache-dolphinscheduler-3.4.3-bin.tar.gz: OK
```

如果下载地址无法访问，可以使用 Apache 镜像站下载同版本二进制包，再使用官方 SHA512 文件校验。

### 7.3 检查安装包

```bash
ls -lh /opt/apache-dolphinscheduler-3.4.3-bin.tar.gz
```

---

## 8. 解压安装包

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

```text
bin
alert-server
api-server
master-server
worker-server
tools
conf
```

### 8.4 检查部署脚本

```bash
ls -l /opt/dolphinscheduler-dist/bin/install.sh

ls -l /opt/dolphinscheduler-dist/bin/install-plugins.sh

ls -l /opt/dolphinscheduler-dist/tools/bin/upgrade-schema.sh
```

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

等待插件下载和安装完成。

### 9.2 检查插件目录

```bash
find /opt/dolphinscheduler-dist \
  -maxdepth 3 \
  -type d \
  -iname '*plugin*'
```

### 9.3 插件规划

本次数仓平台后续可能使用：

| 插件类别 | 用途 |
|---|---|
| Shell | 执行 Linux Shell 脚本 |
| SQL | 执行数据库 SQL |
| SeaTunnel | 调用 SeaTunnel 数据同步任务 |
| HTTP | 调用 API 接口 |
| DataX | 后续按需使用 |
| HDFS | 后续按需使用 |

插件是否实际可用，还需要结合对应插件依赖和运行环境验证。

---

## 10. 配置 install_env.sh

文件位置：

```text
/opt/dolphinscheduler-dist/bin/env/install_env.sh
```

### 10.1 备份配置

```bash
cd /opt/dolphinscheduler-dist

cd /opt/dolphinscheduler-dist

cp bin/env/dolphinscheduler_env.sh \
   bin/env/dolphinscheduler_env.sh.bak
```

### 10.2 修改配置配置 dolphinscheduler_env.sh
3.4.3 把集中的环境配置放在 `bin/env/dolphinscheduler_env.sh`，由它覆盖各服务 `application.yaml` 中的同名项。以 dolphinscheduler 用户编辑：
```bash
su - dolphinscheduler
vi /opt/dolphinscheduler-dist/bin/env/dolphinscheduler_env.sh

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



## 11. 配置 dolphinscheduler_env.sh

配置文件：

```text
/opt/dolphinscheduler-dist/bin/env/dolphinscheduler_env.sh
```

### 资源中心目录（可选）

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


### 11.7 检查配置

```bash
grep -nE \
'JAVA_HOME|DATABASE|SPRING_PROFILES_ACTIVE|SPRING_DATASOURCE|REGISTRY_|SPRING_JACKSON_TIME_ZONE|DOLPHINSCHEDULER_OPTS' \
bin/env/dolphinscheduler_env.sh
```

### 11.8 配置文件权限

```bash
chmod 600 bin/env/dolphinscheduler_env.sh
```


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

## 12. 初始化 PostgreSQL 数据库结构

注意：

数据库和角色已经创建完成，本步骤只负责初始化 DolphinScheduler 所需的数据表。

### 12.1 检查数据库脚本

```bash
cd /opt/dolphinscheduler-dist

ls -l tools/bin/upgrade-schema.sh
```

### 12.2 检查 PostgreSQL JDBC 驱动

```bash
find tools alert-server api-server master-server worker-server \
  -type f -iname '*postgresql*.jar'
```

确认安装包中有 PostgreSQL JDBC 驱动。

### 12.3 加载数据库配置

```bash
source bin/env/dolphinscheduler_env.sh
```

检查配置：

```bash
echo "$DATABASE"

echo "$SPRING_DATASOURCE_URL"

echo "$SPRING_DATASOURCE_USERNAME"

echo "$JAVA_HOME"
```

不要通过 `echo` 输出数据库密码。

### 12.4 执行数据库初始化

```bash
bash tools/bin/upgrade-schema.sh
```

等待脚本执行完成。

如果报数据库连接失败，先检查：

- PostgreSQL 是否启动。
- 数据库用户名和密码是否正确。
- JDBC URL 是否正确。
- PostgreSQL JDBC 驱动是否存在。
- Java 版本是否正确。

### 12.5 验证数据库表

```bash
psql -h 127.0.0.1 \
  -p 5432 \
  -U dolphinscheduler \
  -d dolphinscheduler \
  -W
```

执行：

```sql
\dt
```

检查 DolphinScheduler 数据表是否已经创建。

例如：

```sql
SELECT * FROM t_ds_version;
```

退出：

```sql
\q
```

---

## 13. 执行伪集群部署

### 13.1 检查部署配置

```bash
cd /opt/dolphinscheduler-dist

cat bin/env/install_env.sh

cat bin/env/dolphinscheduler_env.sh
```

确认：

- 安装目录为 `/opt/dolphinscheduler`。
- 部署用户为 `dolphinscheduler`。
- Java 使用 Java 8。
- 数据库使用 PostgreSQL。
- ZooKeeper 地址为 `127.0.0.1:2181`。

### 13.2 执行部署

当前以 dolphinscheduler 用户执行：

```bash
bash ./bin/install.sh
```

部署脚本将根据配置安装和启动：

- Master Server
- Worker Server
- API Server
- Alert Server

### 13.3 检查安装目录

```bash
ls -lah /opt/dolphinscheduler
```

预期：

```text
bin
alert-server
api-server
master-server
worker-server
tools
logs
```

### 13.4 检查服务日志

```bash
find /opt/dolphinscheduler \
  -maxdepth 3 \
  -type f \
  -name '*.log'
```

查看日志：

```bash
tail -n 100 /opt/dolphinscheduler/logs/*.log
```

实际日志文件位置以安装结果为准。

---

## 14. 服务启动与停止

切换部署用户：

```bash
su - dolphinscheduler

cd /opt/dolphinscheduler
```

### 14.1 启动所有服务

```bash
bash ./bin/start-all.sh
```

### 14.2 停止所有服务

```bash
bash ./bin/stop-all.sh
```

### 14.3 单独启动服务

启动 Master：

```bash
bash ./bin/dolphinscheduler-daemon.sh start master-server
```

启动 Worker：

```bash
bash ./bin/dolphinscheduler-daemon.sh start worker-server
```

启动 API：

```bash
bash ./bin/dolphinscheduler-daemon.sh start api-server
```

启动 Alert：

```bash
bash ./bin/dolphinscheduler-daemon.sh start alert-server
```

### 14.4 单独停止服务

```bash
bash ./bin/dolphinscheduler-daemon.sh stop master-server

bash ./bin/dolphinscheduler-daemon.sh stop worker-server

bash ./bin/dolphinscheduler-daemon.sh stop api-server

bash ./bin/dolphinscheduler-daemon.sh stop alert-server
```

---

## 15. 部署验证

### 15.1 检查进程

```bash
ps -ef | grep -E \
'dolphinscheduler|MasterServer|WorkerServer|ApiApplicationServer|AlertServer' \
| grep -v grep
```

确认四个服务进程均正常运行。

### 15.2 检查端口

```bash
ss -lntp | grep -E \
':(12345|5679|1235|50052|50053)\b'
```

说明：

各服务端口可能受版本配置影响，最终以对应服务的配置文件为准。

### 15.3 检查 API

```bash
curl -I http://127.0.0.1:12345/dolphinscheduler/
```

检查 API 是否能够正常响应。

### 15.4 浏览器访问

浏览器访问：

```text
http://dw-etl01:12345/dolphinscheduler/ui
```

如果主机名不能从办公网络解析，可使用服务器实际业务 IP：

```text
http://服务器业务IP:12345/dolphinscheduler/ui
```

默认账号：

```text
用户名：admin

密码：dolphinscheduler123
```

首次登录后应立即修改默认密码。

### 15.5 验证数据库

```bash
psql -h 127.0.0.1 \
  -p 5432 \
  -U dolphinscheduler \
  -d dolphinscheduler \
  -W \
  -c "SELECT * FROM t_ds_version;"
```

### 15.6 验证 ZooKeeper

```bash
echo ruok | nc 127.0.0.1 2181
```

预期：

```text
imok
```

---

## 16. 防火墙规划

当前所有服务均部署在 dw-etl01。

如果办公网络需要访问 Web UI，只开放 12345 给指定办公网来源。

不要将以下内部服务端口直接暴露给整个办公网或互联网：

| 端口 | 服务 | 建议 |
|---|---|---|
| 12345 | API / Web UI | 按来源 IP 白名单开放 |
| 2181 | ZooKeeper | 仅内部访问 |
| 5432 | PostgreSQL | 仅内部访问 |
| 5679 | Master RPC | 仅内部访问 |
| 1235 | Worker RPC | 仅内部访问 |
| 50052 | Alert RPC | 仅内部访问 |
| 50053 | Alert HTTP | 仅内部访问 |

具体端口以实际配置和监听结果为准。

---

## 17. 常见问题排查

### 17.1 Java 版本错误

检查：

```bash
echo "$JAVA_HOME"

"$JAVA_HOME/bin/java" -version
```

确认 DolphinScheduler 使用独立配置的 Java 8，而不是误用系统默认 Java 17。

### 17.2 PostgreSQL 连接失败

检查：

```bash
systemctl status postgresql-16 --no-pager

ss -lntp | grep ':5432'
```

测试账号：

```bash
psql -h 127.0.0.1 \
  -p 5432 \
  -U dolphinscheduler \
  -d dolphinscheduler \
  -W
```

### 17.3 ZooKeeper 连接失败

检查：

```bash
systemctl status zookeeper --no-pager

echo ruok | nc 127.0.0.1 2181
```

### 17.4 SSH 免密失败

切换部署用户：

```bash
su - dolphinscheduler

ssh -v localhost hostname
```

检查：

```bash
ls -ld ~/.ssh

ls -l ~/.ssh/
```

### 17.5 服务启动失败

查看日志：

```bash
find /opt/dolphinscheduler/logs \
  -type f -maxdepth 2
```

```bash
tail -n 200 /opt/dolphinscheduler/logs/*.log
```

### 17.6 插件缺失

如果任务启动时出现：

```text
ClassNotFoundException
```

或者：

```text
NoClassDefFoundError
```

优先检查对应任务插件依赖是否安装。

---

## 18. 最终验收标准

| 检查项目 | 验收要求 |
|---|---|
| DolphinScheduler 版本 | 3.4.3 |
| Java | 使用独立 Java 8 |
| PostgreSQL | 连接正常 |
| 数据库初始化 | 数据表创建成功 |
| ZooKeeper | 返回 imok |
| SSH 免密 | localhost 免密成功 |
| Master | 正常运行 |
| Worker | 正常运行 |
| API | 正常运行 |
| Alert | 正常运行 |
| Web UI | 浏览器能够访问 |
| 默认账号 | 能够登录并修改密码 |
| 数据目录 | `/data/dolphinscheduler` 已规划 |

---

## 19. 下一阶段规划

DolphinScheduler 部署完成后，下一步进行数据调度平台功能验证。

建议按照以下顺序：

1. 创建 DolphinScheduler 项目。
2. 创建 Shell 测试任务。
3. 创建 PostgreSQL SQL 测试任务。
4. 创建 SeaTunnel 数据同步任务。
5. 测试 Doris 数据写入。
6. 建立定时调度和任务依赖。
7. 配置失败重试、告警及日志管理。

目标数据链路：

```text
DolphinScheduler
       │
       ▼
   SeaTunnel
       │
       ├── PostgreSQL
       ├── Oracle
       ├── MySQL
       ├── SQL Server
       └── 其他业务数据源
       │
       ▼
   Apache Doris
       │
       ▼
    FineReport BI
```

---

## 20. 官方参考资料

- DolphinScheduler 官网：https://dolphinscheduler.apache.org/
- DolphinScheduler GitHub：https://github.com/apache/dolphinscheduler
- DolphinScheduler 3.4.3 发布记录：https://github.com/apache/dolphinscheduler/releases/tag/3.4.3
- DolphinScheduler 3.4.3 下载：https://downloads.apache.org/dolphinscheduler/3.4.3/
- 伪集群部署文档：https://dolphinscheduler.apache.org/zh-cn/docs/3.4.3/guide/installation/pseudo-cluster
- 配置说明：https://dolphinscheduler.apache.org/en-us/docs/3.4.3/architecture/configuration

