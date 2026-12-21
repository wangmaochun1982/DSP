# Rocky Linux 9.9 安装 PostgreSQL 16

## 1. 部署规划

| 项目 | 配置 |
|---|---|
| 服务器 | dw-etl01 |
| 操作系统 | Rocky Linux 9.9 |
| PostgreSQL 版本 | 16.x |
| 安装方式 | PostgreSQL 官方 PGDG RPM |
| 安装目录 | /usr/pgsql-16 |
| 数据目录 | /data/postgresql/16/data |
| 配置文件 | /data/postgresql/16/data/postgresql.conf |
| 端口 | 5432 |
| 监听地址 | 127.0.0.1 |
| 数据库名称 | dolphinscheduler |
| 数据库用户 | dolphinscheduler |
| 字符集 | UTF8 |
| 时区 | Asia/Shanghai |
| 认证方式 | SCRAM-SHA-256 |

### 目录结构

```text
/usr/pgsql-16/
    PostgreSQL 程序文件

/data/postgresql/
    └── 16/
        └── data/
            ├── base/
            ├── global/
            ├── pg_wal/
            ├── postgresql.conf
            ├── pg_hba.conf
            └── pg_ident.conf
```

数据库数据统一存放在 `/data`，避免占用系统盘。

---

## 2. 安装 PostgreSQL 官方仓库

### 2.1 安装 PGDG 仓库

执行：

```bash
dnf install -y \
https://download.postgresql.org/pub/repos/yum/reporpms/EL-9-x86_64/pgdg-redhat-repo-latest.noarch.rpm
```

### 2.2 禁用 Rocky Linux 自带 PostgreSQL 模块

```bash
dnf -qy module disable postgresql
```

这样可以避免 Rocky Linux 自带仓库和 PGDG 仓库之间的软件包版本冲突。

### 2.3 更新仓库缓存

```bash
dnf clean all
dnf makecache
```

### 2.4 检查 PostgreSQL 16 软件包

```bash
dnf info postgresql16-server
```

确认软件包来自 PostgreSQL 官方 PGDG 仓库。

---

## 3. 安装 PostgreSQL 16

执行：

```bash
dnf install -y \
postgresql16 \
postgresql16-server
```

### 3.1 检查版本

```bash
/usr/pgsql-16/bin/postgres --version

/usr/pgsql-16/bin/psql --version
```

预期结果：

```text
postgres (PostgreSQL) 16.x
psql (PostgreSQL) 16.x
```

### 3.2 检查安装目录

```bash
ls -lah /usr/pgsql-16/
```

常用目录：

| 目录 | 用途 |
|---|---|
| bin | PostgreSQL 执行程序 |
| lib | 数据库动态库 |
| share | 数据库共享文件 |

---

## 4. 创建 PostgreSQL 数据目录

### 4.1 创建目录

```bash
mkdir -p /data/postgresql/16/data
```

### 4.2 设置目录权限

PostgreSQL 默认使用 `postgres` 系统账号运行。

执行：

```bash
chown -R postgres:postgres /data/postgresql

chmod 700 /data/postgresql/16/data
```

检查：

```bash
ls -ld /data/postgresql/16/data
```

### 4.3 配置 SELinux

检查 SELinux：

```bash
getenforce
```

如果返回 `Enforcing`，需要给自定义数据目录配置 PostgreSQL 安全上下文。

安装管理工具：

```bash
dnf install -y policycoreutils-python-utils
```

添加安全上下文：

```bash
semanage fcontext -a -t postgresql_db_t \
'/data/postgresql(/.*)?'
```

应用配置：

```bash
restorecon -Rv /data/postgresql
```

检查：

```bash
ls -Zd /data/postgresql/16/data
```

如果 SELinux 为 Disabled 或 Permissive，则不需要为运行访问额外修改策略，但建议保留正确的目录权限。

---

## 5. 初始化 PostgreSQL 数据库

注意：初始化操作只针对全新的空数据目录执行，不要对已有数据库目录重复初始化。

### 5.1 确认数据目录为空

```bash
ls -lah /data/postgresql/16/data
```

### 5.2 执行初始化

```bash
runuser -u postgres -- \
/usr/pgsql-16/bin/initdb \
-D /data/postgresql/16/data \
--encoding=UTF8 \
--auth-local=peer \
--auth-host=scram-sha-256
```

参数说明：

| 参数 | 说明 |
|---|---|
| -D | 指定数据库数据目录 |
| --encoding=UTF8 | 数据库字符集 |
| --auth-local=peer | 本地 Socket 使用系统账号认证 |
| --auth-host=scram-sha-256 | TCP 连接使用 SCRAM 密码认证 |

初始化成功后，应看到：

```text
Success. You can now start the database server.
```

### 5.3 检查数据目录

```bash
ls -lah /data/postgresql/16/data
```

应该生成：

```text
base/
global/
pg_wal/
pg_xact/
postgresql.conf
pg_hba.conf
pg_ident.conf
```

---

## 6. 配置 PostgreSQL systemd 服务

PGDG 安装的 PostgreSQL 16 服务名称为：

```text
postgresql-16.service
```

### 6.1 配置自定义数据目录

创建 systemd 覆盖配置：

```bash
systemctl edit postgresql-16
```

写入：

```ini
[Service]
Environment=PGDATA=/data/postgresql/16/data
```

保存退出。

### 6.2 重新加载 systemd

```bash
systemctl daemon-reload
```

或

```bash

mkdir -p /etc/systemd/system/postgresql-16.service.d

cat > /etc/systemd/system/postgresql-16.service.d/override.conf << 'EOF'
[Service]
Environment=PGDATA=/data/postgresql/16/data
EOF

systemctl daemon-reload

systemctl cat postgresql-16

```

### 6.3 启动 PostgreSQL

```bash
systemctl enable postgresql-16

systemctl start postgresql-16
```

### 6.4 检查运行状态

```bash
systemctl status postgresql-16 --no-pager
```

预期状态：

```text
Active: active (running)
```

### 6.5 检查端口

```bash
ss -lntp | grep 5432
```

初期只允许本机访问，监听地址应为：

```text
127.0.0.1:5432
```

---

## 7. 配置 PostgreSQL

### 7.1 修改 postgresql.conf

编辑：

```bash
vim /data/postgresql/16/data/postgresql.conf
```

检查并修改以下参数：

```ini
# 监听地址：仅本机访问
listen_addresses = '127.0.0.1'

# 监听端口
port = 5432

# 最大连接数
max_connections = 100

# 内存配置
shared_buffers = 2GB
work_mem = 16MB
maintenance_work_mem = 256MB

# 时区
timezone = 'Asia/Shanghai'

# 日志
logging_collector = on
log_directory = 'log'
log_filename = 'postgresql-%Y-%m-%d_%H%M%S.log'
log_rotation_age = 1d
log_rotation_size = 100MB

# 日志记录
log_min_duration_statement = 1000
log_checkpoints = on
log_connections = on
log_disconnections = on
```

说明：

- 当前服务器内存为 31 GiB。
- PostgreSQL 与 DolphinScheduler、SeaTunnel 共用服务器。
- `shared_buffers` 初始设置为 2GB，后续根据实际负载调整。
- `work_mem` 是每个操作节点可能使用的内存，不是整个实例的总内存上限。

### 7.2 检查 pg_hba.conf

编辑：

```bash
vim /data/postgresql/16/data/pg_hba.conf
```

确保存在以下认证规则：

```ini
# 本地系统账号认证
local   all             all                                     peer

# IPv4 本机 TCP 密码认证
host    all             all             127.0.0.1/32            scram-sha-256

# IPv6 本机 TCP 密码认证
host    all             all             ::1/128                 scram-sha-256
```

初期不开放远程访问。

### 7.3 重启 PostgreSQL

```bash
systemctl restart postgresql-16
```

检查：

```bash
systemctl status postgresql-16 --no-pager

ss -lntp | grep 5432
```

---

## 8. 设置 PostgreSQL 管理员密码

### 8.1 登录 PostgreSQL

```bash
su - postgres
```

执行：

```bash
psql
```

### 8.2 设置 postgres 密码

在 PostgreSQL 命令行执行：

```sql
\password postgres
```

根据提示输入两次密码。

建议使用符合企业密码管理要求的强密码，不要使用简单示例密码。

### 8.3 检查数据库版本

```sql
SELECT version();
```

### 8.4 检查数据库编码

```sql
SHOW server_encoding;
```

预期：

```text
UTF8
```

### 8.5 检查时区

```sql
SHOW timezone;
```

预期：

```text
Asia/Shanghai
```

退出：

```sql
\q
```

```bash
exit
```

---

## 9. 创建 DolphinScheduler 专用数据库

建议为 DolphinScheduler 单独创建数据库和账号，不使用 PostgreSQL 超级管理员账号连接调度平台。

### 9.1 登录 PostgreSQL

```bash
su - postgres
psql
```

### 9.2 创建数据库用户

执行：

```sql
CREATE ROLE dolphinscheduler LOGIN;
```

设置密码：

```sql
\password dolphinscheduler
```

按照提示输入数据库账号密码。

### 9.3 创建数据库

执行：

```sql
CREATE DATABASE dolphinscheduler
WITH
OWNER = dolphinscheduler
ENCODING = 'UTF8'
TEMPLATE = template0;
```

### 9.4 检查数据库

```sql
\l
```

确认存在：

```text
dolphinscheduler
```

### 9.5 检查数据库用户

```sql
\du
```

确认存在：

```text
dolphinscheduler
```

### 9.6 检查数据库连接

退出：

```sql
\q
```

使用 DolphinScheduler 专用账号测试：

```bash
psql -h 127.0.0.1 \
-p 5432 \
-U dolphinscheduler \
-d dolphinscheduler
```

输入密码。

连接成功后执行：

```sql
SELECT current_database();

SELECT current_user;

SHOW server_encoding;

SHOW timezone;
```

预期：

```text
current_database = dolphinscheduler
current_user     = dolphinscheduler
server_encoding = UTF8
timezone         = Asia/Shanghai
```

退出：

```sql
\q
```

---

## 10. 配置 PostgreSQL 开机启动

执行：

```bash
systemctl enable postgresql-16
```

检查：

```bash
systemctl is-enabled postgresql-16
```

预期：

```text
enabled
```

检查服务：

```bash
systemctl status postgresql-16 --no-pager
```

---

## 11. PostgreSQL 常用运维命令

### 11.1 启动

```bash
systemctl start postgresql-16
```

### 11.2 停止

```bash
systemctl stop postgresql-16
```

### 11.3 重启

```bash
systemctl restart postgresql-16
```

### 11.4 查看状态

```bash
systemctl status postgresql-16
```

### 11.5 查看日志

```bash
journalctl -u postgresql-16 -n 100 --no-pager
```

查看数据库日志：

```bash
ls -lah /data/postgresql/16/data/log/
```

### 11.6 查看端口

```bash
ss -lntp | grep 5432
```

### 11.7 登录数据库

```bash
su - postgres -c "psql"
```

### 11.8 查看数据库列表

```bash
su - postgres -c "psql -l"
```

---

## 12. PostgreSQL 部署验收

执行以下检查：

```bash
# 1. PostgreSQL 版本
/usr/pgsql-16/bin/postgres --version

# 2. 服务状态
systemctl status postgresql-16 --no-pager

# 3. 开机启动
systemctl is-enabled postgresql-16

# 4. 监听端口
ss -lntp | grep 5432

# 5. 数据目录
ls -ld /data/postgresql/16/data

# 6. 数据目录权限
ls -Zd /data/postgresql/16/data

# 7. 数据库列表
su - postgres -c "psql -l"

# 8. 数据库连接
psql -h 127.0.0.1 \
-p 5432 \
-U dolphinscheduler \
-d dolphinscheduler \
-c "SELECT version();"
```

### 验收标准

| 验收项目 | 预期结果 |
|---|---|
| PostgreSQL 版本 | 16.x |
| 服务状态 | active (running) |
| 开机启动 | enabled |
| 监听端口 | 5432 |
| 数据目录 | /data/postgresql/16/data |
| 数据库名称 | dolphinscheduler |
| 数据库账号 | dolphinscheduler |
| 数据库字符集 | UTF8 |
| 时区 | Asia/Shanghai |
| 数据库连接 | 成功 |

---

## 13. 下一步：安装 ZooKeeper

PostgreSQL 安装完成后，继续部署 ZooKeeper。

规划：

| 项目 | 配置 |
|---|---|
| 部署主机 | dw-etl01 |
| 安装目录 | /opt/zookeeper |
| 数据目录 | /data/zookeeper |
| 客户端端口 | 2181 |
| 部署方式 | 单节点 |
| 服务管理 | systemd |

ZooKeeper 安装完成后，再进行 DolphinScheduler 3.4.3 的安装和数据库初始化。

---

## 14. 官方参考文档

- PostgreSQL 官方下载：https://www.postgresql.org/download/linux/redhat/
- PostgreSQL 官方文档：https://www.postgresql.org/docs/16/
- PostgreSQL Yum 仓库：https://yum.postgresql.org/
- Apache DolphinScheduler：https://dolphinscheduler.apache.org/

---

**文档状态：** 待执行  
**部署服务器：** dw-etl01  
**操作系统：** Rocky Linux 9.9  
**PostgreSQL 版本：** 16.x  
**下一阶段：** 安装 Apache ZooKeeper
