标是在你现有的 dw-etl01 上执行 SeaTunnel 数据同步，由 DolphinScheduler 负责调度，最终把 MySQL 数据写入独立的 Doris 服务器。

这份文档按照实际部署操作编写，包含环境检查、建表、SeaTunnel 配置、手工测试、DolphinScheduler 工作流配置和数据验证。未知的服务器地址、账号和密码统一留作待确认参数，不假设你的实际配置。

# DEMO 01：DolphinScheduler + SeaTunnel + MySQL → Doris

> 企业数据集成平台入门案例  
> 版本基准：DolphinScheduler 3.4.3、SeaTunnel 2.3.x、Apache Doris 2.x/3.x  
> 部署方式：SeaTunnel Local Mode  
> 执行方式：DolphinScheduler Shell 节点调用 SeaTunnel

---

## 1. DEMO 目标

实现一套完整的数据库同步流程：

```text
MySQL 数据库
     |
     | JDBC 抽取
     v
SeaTunnel
     |
     | 数据传输 / 字段映射
     v
Doris ODS 数据库
     |
     v
数据查询与验证
```

通过 DolphinScheduler 管理整个任务：

```text
DolphinScheduler
       |
       v
Shell 节点
       |
       v
调用 SeaTunnel
       |
       v
MySQL → Doris
       |
       v
任务完成 / 失败告警
```

### 1.1 工具职责

| 组件 | 主要职责 |
|---|---|
| DolphinScheduler | 定时调度、工作流、任务依赖、失败重试、告警 |
| SeaTunnel | 数据抽取、转换、数据同步、数据写入 |
| MySQL | 数据源 |
| Doris | 数据仓库目标库 |

本案例采用 SeaTunnel 的 Jdbc Source 和 Doris Sink。

注意：本案例是批量同步，不涉及 MySQL Binlog CDC。

---

## 2. 部署环境

### 2.1 服务器规划

| 项目 | 部署位置 | 说明 |
|---|---|---|
| DolphinScheduler | dw-etl01 | 3.4.3 |
| SeaTunnel | dw-etl01 | /opt/seatunnel |
| ZooKeeper | dw-etl01 | 已部署 |
| MySQL | 待填写 | 源数据库 |
| Doris FE | dw-doris01 | FE HTTP 端口 8030 |
| Doris BE | dw-doris01 | Doris 数据存储 |

### 2.2 目录规划

在 dw-etl01：

```text
/opt/seatunnel/
├── bin/
│   └── seatunnel.sh
├── config/
├── connectors/
├── lib/
└── jobs/
    └── mysql_to_doris/
        ├── mysql_to_doris.conf
        └── logs/
```

创建 DEMO 目录：

```bash
mkdir -p /opt/seatunnel/jobs/mysql_to_doris/logs
```

### 2.3 环境检查

```bash
echo "===== Java ====="
java -version

echo "===== SeaTunnel ====="
ls -lh /opt/seatunnel/bin/seatunnel.sh

echo "===== DolphinScheduler ====="
ls -ld /opt/dolphinscheduler-dist

echo "===== Doris 网络 ====="
nc -zv dw-doris01 8030

echo "===== MySQL 网络 ====="
nc -zv MYSQL_IP 3306


echo "========== 1. SeaTunnel 目录 =========="
ls -lah /opt/seatunnel

echo "========== 2. Connector 目录 =========="
ls -lah /opt/seatunnel/connectors/

echo "========== 3. 查找 JDBC Connector =========="
find /opt/seatunnel -type f -iname '*jdbc*.jar'

echo "========== 4. 查找 Doris Connector =========="
find /opt/seatunnel -type f -iname '*doris*.jar'

echo "========== 5. 查找 MySQL 驱动 =========="
find /opt/seatunnel -type f -iname '*mysql*.jar'

echo "========== 6. SeaTunnel 启动脚本 =========="
ls -lah /opt/seatunnel/bin/

echo "========== 7. 配置目录 =========="
ls -lah /opt/seatunnel/config/

```

请将 MYSQL_IP 替换成实际 MySQL 地址。

检查 SeaTunnel 版本：

```bash
find /opt/seatunnel -maxdepth 2 \
  -type f -name 'seatunnel*.jar' -o -name 'pom.properties'
```

实际版本以安装包及启动日志为准，后续 Connector 必须与 SeaTunnel 版本匹配。



---

## 3. 准备 MySQL 测试数据

本案例创建一个员工信息表。

### 3.1 创建数据库

```sql
CREATE DATABASE IF NOT EXISTS demo_db
DEFAULT CHARACTER SET utf8mb4;

USE demo_db;
```

### 3.2 创建测试表

```sql
CREATE TABLE IF NOT EXISTS demo_employee (
    emp_id BIGINT NOT NULL PRIMARY KEY,
    emp_name VARCHAR(100),
    department VARCHAR(100),
    email VARCHAR(200),
    salary DECIMAL(12,2),
    create_time DATETIME,
    update_time DATETIME
);
```

### 3.3 写入测试数据

```sql
INSERT INTO demo_employee
(emp_id, emp_name, department, email, salary, create_time, update_time)
VALUES
(1001, '张三', 'IT', 'zhangsan@example.com', 12000.00, NOW(), NOW()),
(1002, '李四', 'HR', 'lisi@example.com', 10000.00, NOW(), NOW()),
(1003, '王五', '生产部', 'wangwu@example.com', 8500.00, NOW(), NOW()),
(1004, '赵六', '品质部', 'zhaoliu@example.com', 9000.00, NOW(), NOW()),
(1005, '钱七', '采购部', 'qianqi@example.com', 9500.00, NOW(), NOW());
```

### 3.4 创建同步账号

```sql
CREATE USER IF NOT EXISTS 'svc_seatunnel'@'%'
IDENTIFIED BY 'CHANGE_ME';

GRANT SELECT ON demo_db.*
TO 'svc_seatunnel'@'%';

FLUSH PRIVILEGES;
```

测试：

```sql
SELECT * FROM demo_db.demo_employee;
```

预期：5 条记录。

---

## 4. 准备 Doris 目标表

### 4.1 创建数据库

连接 Doris FE：

```bash
mysql -h dw-doris01 \
  -P 9030 \
  -u root \
  -p
```

创建数据库：

```sql
CREATE DATABASE IF NOT EXISTS ods;
```

### 4.2 创建目标表

```sql
CREATE TABLE IF NOT EXISTS ods.ods_demo_employee (
    emp_id BIGINT NOT NULL,
    emp_name VARCHAR(100),
    department VARCHAR(100),
    email VARCHAR(200),
    salary DECIMAL(12,2),
    create_time DATETIME,
    update_time DATETIME
)
UNIQUE KEY(emp_id)
DISTRIBUTED BY HASH(emp_id) BUCKETS 4
PROPERTIES (
    "replication_num" = "1",
    "enable_unique_key_merge_on_write" = "true"
);
```

说明：

- 使用 UNIQUE KEY，员工编号作为唯一键。
- 重复执行同步时，相同员工编号的数据会按唯一键进行更新。
- DEMO 使用单副本，正式集群根据实际副本规划调整。

### 4.3 创建 Doris 同步账号

根据 Doris 当前版本及权限模型，授予目标数据库的 LOAD 权限。

示例：

```sql
CREATE USER 'svc_seatunnel'@'%'
IDENTIFIED BY 'CHANGE_ME';

GRANT LOAD_PRIV ON ods.*
TO 'svc_seatunnel'@'%';
```

实际生产环境还应按需要授予查询权限。

---

## 5. 安装 SeaTunnel Connector

SeaTunnel 负责实际的数据传输，因此必须具备：

1. JDBC Connector
2. Doris Connector
3. MySQL JDBC Driver

### 5.1 检查 Connector

```bash
cd /opt/seatunnel

find connectors -maxdepth 1 -type f \
  | grep -E 'jdbc|doris'
```

如果没有对应 Connector，需要根据实际 SeaTunnel 版本安装。

检查：

```bash
ls -lh /opt/seatunnel/connectors/
```

SeaTunnel 2.3.12 示例采用：

```text
connector-jdbc
connector-doris
```

如果需要在线安装，先检查：

```bash
cat /opt/seatunnel/config/plugin_config
```

根据安装包对应版本的插件配置要求，添加：

```text
--seatunnel-connectors--
connector-jdbc
connector-doris
--end--
```

执行：

```bash
cd /opt/seatunnel

sh bin/install-plugin.sh
```

注意：不要直接混用其他版本的 Connector JAR。

### 5.2 安装 MySQL JDBC Driver

检查：

```bash
find /opt/seatunnel -iname '*mysql*connector*.jar'
```

如果没有，需要下载 MySQL Connector/J，并放到：

```text
/opt/seatunnel/lib/
```

例如：

```text
/opt/seatunnel/lib/mysql-connector-j-8.x.x.jar
```

注意：文件名仅为示例，选择与 MySQL 和当前 SeaTunnel 版本兼容的 JDBC 驱动。

SeaTunnel Zeta Local Mode 下，MySQL JDBC Driver 应放入 lib 目录。

---

## 6. 编写 SeaTunnel 配置文件

文件位置：

```text
/opt/seatunnel/jobs/mysql_to_doris/mysql_to_doris.conf
```

配置内容：

```hocon
env {
    job.name = "mysql_to_doris_demo"
    parallelism = 1
    job.mode = "BATCH"
}

source {
    Jdbc {
        url = "jdbc:mysql://MYSQL_IP:3306/demo_db?useSSL=false&serverTimezone=Asia/Shanghai&useUnicode=true&characterEncoding=UTF-8"

        driver = "com.mysql.cj.jdbc.Driver"

        user = "svc_seatunnel"

        password = "MYSQL_PASSWORD"

        connection_check_timeout_sec = 30

        query = """
            SELECT
                emp_id,
                emp_name,
                department,
                email,
                salary,
                create_time,
                update_time
            FROM demo_employee
        """
    }
}

transform {
}

sink {
    Doris {
        fenodes = "dw-doris01:8030"

        username = "svc_seatunnel"

        password = "DORIS_PASSWORD"

        database = "ods"

        table = "ods_demo_employee"

        sink.label-prefix = "mysql_employee_demo"

        doris.config = {
            format = "json"
            read_json_by_line = "true"
        }
    }
}
```

需要修改的参数：

| 参数 | 说明 |
|---|---|
| MYSQL_IP | MySQL 地址 |
| MYSQL_PASSWORD | MySQL 同步账号密码 |
| dw-doris01 | Doris FE 地址 |
| DORIS_PASSWORD | Doris 同步账号密码 |

注意：

1. Doris FE HTTP 端口为 8030。
2. Doris BE 需要能够被 SeaTunnel 所在服务器访问。
3. Doris Stream Load 可能发生 FE 重定向到 BE，防火墙和主机名解析必须允许该通信。
4. MySQL 和 Doris 的字段类型需要匹配。
5. 密码文件正式环境应采用受控权限及安全凭据管理。

---

## 7. 先单独测试 SeaTunnel

在接入 DolphinScheduler 之前，先手动执行一次。

### 7.1 检查配置文件

```bash
cd /opt/seatunnel

ls -lh jobs/mysql_to_doris/mysql_to_doris.conf
```

### 7.2 执行同步

```bash
cd /opt/seatunnel

./bin/seatunnel.sh \
  --config jobs/mysql_to_doris/mysql_to_doris.conf \
  -m local
```

说明：

- 使用 Local Mode。
- 不需要单独启动 SeaTunnel 常驻服务。
- 作业完成后进程退出。
- 命令返回非零退出码时，表示任务执行失败。

### 7.3 预期结果

SeaTunnel 日志应包含类似统计信息：

```text
Job Statistic Information

Start Time                : ...
End Time                  : ...
Total Time(s)             : ...

Total Read Count          : 5
Total Write Count         : 5
Total Failed Count        : 0
```

### 7.4 验证 Doris

```sql
SELECT *
FROM ods.ods_demo_employee
ORDER BY emp_id;
```

预期结果：

```text
1001 张三 IT
1002 李四 HR
1003 王五 生产部
1004 赵六 品质部
1005 钱七 采购部
```

统计：

```sql
SELECT COUNT(*)
FROM ods.ods_demo_employee;
```

预期：

```text
5
```

---

## 8. DolphinScheduler 集成

手动测试通过之后，再接入 DolphinScheduler。

本 DEMO 使用 Shell 节点调用 SeaTunnel。

### 8.1 为什么使用 Shell 节点？

DolphinScheduler 负责调度，不需要自己实现数据传输。

执行关系：

```text
DolphinScheduler Worker
        |
        v
Shell Task
        |
        v
/opt/seatunnel/bin/seatunnel.sh
        |
        v
SeaTunnel Zeta Local Mode
        |
        v
MySQL → Doris
```

Shell 节点会等待 SeaTunnel 执行结束。

不建议在 Shell 节点中使用 nohup 或 --async，否则 DolphinScheduler 可能无法正确判断实际数据同步结果。

### 8.2 创建工作流

工作流名称：

```text
DEMO_MYSQL_TO_DORIS
```

工作流节点：

```text
START
  |
  v
mysql_to_doris_sync
  |
  v
END
```

### 8.3 创建 Shell 节点

节点名称：

```text
mysql_to_doris_sync
```

脚本：

```bash
#!/bin/bash

set -euo pipefail

echo "=========================================="
echo "MySQL -> Doris 数据同步 DEMO"
echo "=========================================="

# SeaTunnel 环境
export SEATUNNEL_HOME=/opt/seatunnel

# Java 环境
source /etc/profile

echo "Java Version:"
java -version

echo "SeaTunnel Home:"
echo "$SEATUNNEL_HOME"

# 配置文件
CONFIG_FILE="${SEATUNNEL_HOME}/jobs/mysql_to_doris/mysql_to_doris.conf"

if [ ! -f "$CONFIG_FILE" ]; then
    echo "配置文件不存在: $CONFIG_FILE"
    exit 1
fi

# 执行同步
echo "开始执行 SeaTunnel..."

cd "$SEATUNNEL_HOME"

./bin/seatunnel.sh \
    --config "$CONFIG_FILE" \
    -m local

RESULT=$?

if [ "$RESULT" -ne 0 ]; then
    echo "SeaTunnel 执行失败"
    exit "$RESULT"
fi

echo "=========================================="
echo "MySQL -> Doris 同步完成"
echo "=========================================="
```

注意：`set -e` 下，如果 SeaTunnel 命令失败，Shell 会直接退出，因此后面的 RESULT 判断主要用于说明成功路径；失败会直接由非零退出码传递给 DolphinScheduler。

### 8.4 Worker 执行权限

DolphinScheduler Worker 使用服务账号运行任务。

需要确认服务账号可以访问：

```bash
ls -ld /opt/seatunnel

ls -l /opt/seatunnel/bin/seatunnel.sh

ls -l /opt/seatunnel/jobs/mysql_to_doris/
```

例如：

```bash
sudo -u dolphinscheduler \
  /opt/seatunnel/bin/seatunnel.sh \
  --config /opt/seatunnel/jobs/mysql_to_doris/mysql_to_doris.conf \
  -m local
```

建议先以 DolphinScheduler 实际 Worker 用户执行手工测试。

如果遇到权限问题，按实际目录权限调整，不要直接对整个 `/opt` 开放 777。

### 8.5 保存并上线工作流

操作步骤：

1. 创建工作流。
2. 添加 Shell 节点。
3. 粘贴执行脚本。
4. 设置 START → Shell → END。
5. 保存工作流。
6. 上线工作流。
7. 手动运行一次。
8. 查看任务实例和 Worker 日志。

---

## 9. 设置定时调度

DEMO 可以先采用每天凌晨执行。

建议：

| 配置 | 值 |
|---|---|
| 调度周期 | 每天 |
| 执行时间 | 02:00 |
| 失败重试 | 2 次 |
| 重试间隔 | 5 分钟 |
| 超时时间 | 根据数据量设置 |
| 失败告警 | 邮件或企业微信 |

Cron：

```text
0 0 2 * * ?
```

说明：这是每日凌晨 02:00 执行的 Quartz Cron 表达式。

---

## 10. 测试增量变化

在 MySQL 修改一条数据：

```sql
UPDATE demo_db.demo_employee
SET
    department = '信息技术部',
    salary = 15000,
    update_time = NOW()
WHERE emp_id = 1001;
```

重新执行 DolphinScheduler 工作流。

在 Doris 查询：

```sql
SELECT *
FROM ods.ods_demo_employee
WHERE emp_id = 1001;
```

由于 Doris 目标表采用 UNIQUE KEY，重复同步相同员工编号时可以更新对应记录。

注意：本案例虽然演示了数据变化后的重复同步，但每次仍然是全表扫描，并不是增量抽取。

正式增量同步可以改成：

```sql
SELECT
    emp_id,
    emp_name,
    department,
    email,
    salary,
    create_time,
    update_time
FROM demo_employee
WHERE update_time >= '指定同步时间';
```

实际生产中需要另外设计同步水位、重叠时间窗口、失败补偿和删除记录处理，不能简单地每次用当前时间作为下一次起点。

---

## 11. 常见故障检查

### 11.1 Connector 找不到

检查：

```bash
find /opt/seatunnel -iname '*connector*jdbc*.jar'

find /opt/seatunnel -iname '*connector*doris*.jar'
```

确认 Connector 版本和 SeaTunnel 版本一致。

### 11.2 MySQL 驱动找不到

检查：

```bash
find /opt/seatunnel/lib \
  -iname '*mysql*.jar'
```

确认驱动位于 SeaTunnel Zeta 使用的 lib 目录。

### 11.3 MySQL 连接失败

检查：

```bash
nc -zv MYSQL_IP 3306
```

检查 MySQL 用户授权、密码和网络访问策略。

### 11.4 Doris 写入失败

检查：

```bash
nc -zv dw-doris01 8030

nc -zv dw-doris01 9030
```

同时确认：

- Doris FE HTTP 端口可访问。
- Doris BE HTTP 服务可访问。
- Doris 用户拥有 LOAD 权限。
- Doris 表结构和数据类型正确。
- FE 重定向到 BE 后网络仍然可达。

### 11.5 DolphinScheduler 执行失败

重点检查：

```bash
whoami

java -version

echo "$JAVA_HOME"

ls -l /opt/seatunnel/bin/seatunnel.sh
```

确认 Worker 用户、Java 环境和文件权限。

### 11.6 查看 SeaTunnel 日志

```bash
cd /opt/seatunnel

ls -lht logs/
```

同时查看 DolphinScheduler Worker 的任务执行日志。

---

## 12. 本案例验收标准

| 验收项目 | 验收标准 |
|---|---|
| MySQL 测试表 | 成功创建 |
| MySQL 测试数据 | 5 条 |
| SeaTunnel Connector | JDBC、Doris 均可加载 |
| SeaTunnel 手工执行 | 成功 |
| MySQL 数据抽取 | 5 条 |
| Doris 数据写入 | 5 条 |
| Doris 数据验证 | 查询结果正确 |
| DolphinScheduler Shell | 成功调用 SeaTunnel |
| 工作流执行 | 成功 |
| 定时调度 | 可以正常触发 |
| 失败处理 | 非零退出码能够反馈失败 |

---

## 13. 后续扩展路线

完成本案例后，建议按照下面的顺序扩展：

| 阶段 | 案例 | 技术重点 |
|---|---|---|
| DEMO 01 | MySQL → Doris | JDBC 批量同步 |
| DEMO 02 | Oracle → Doris | Oracle 数据集成 |
| DEMO 03 | MySQL CDC → Doris | Binlog 实时增量 |
| DEMO 04 | 多表同步 | SeaTunnel 多表任务 |
| DEMO 05 | API → Doris | HTTP 接口数据采集 |
| DEMO 06 | 多系统 → Doris | 企业级数据仓库 |
| DEMO 07 | Doris 数据加工 | SQL 分层加工 |
| DEMO 08 | DolphinScheduler 工作流 | 多任务依赖与数据质量 |

最终形成：

```text
                 DolphinScheduler
                        |
              +---------+---------+
              |         |         |
              v         v         v
           MySQL      Oracle      API
              |         |         |
              v         v         v
          SeaTunnel  SeaTunnel   HTTP/
              |         |       Python
              +---------+---------+
                        |
                        v
                      Doris
                        |
              +---------+---------+
              |         |         |
             ODS       DWD       DWS
                        |
                        v
                  FineReport BI
```

---

## 14. 官方技术文档

- SeaTunnel MySQL/JDBC Source：  
  https://seatunnel.apache.org/docs/2.3.12/connector-v2/source/Mysql/

- SeaTunnel Doris Sink：  
  https://seatunnel.apache.org/docs/2.3.12/connector-v2/sink/Doris/

- SeaTunnel Local Mode：  
  https://seatunnel.apache.org/docs/2.3.12/seatunnel-engine/local-mode-deployment/

- SeaTunnel Quick Start：  
  https://seatunnel.apache.org/docs/2.3.12/start-v2/locally/quick-start-seatunnel-engine/

- DolphinScheduler 3.4.3：  
  https://dolphinscheduler.apache.org/zh-cn/docs/3.4.3

---

## 15. 本次 DEMO 实施记录

| 项目 | 实际情况 |
|---|---|
| SeaTunnel 版本 | 待确认 |
| DolphinScheduler 版本 | 3.4.3 |
| MySQL 地址 | 待填写 |
| MySQL 版本 | 待确认 |
| Doris FE 地址 | 待确认 |
| Doris 版本 | 待确认 |
| JDBC Connector | 待检查 |
| Doris Connector | 待检查 |
| MySQL JDBC Driver | 待检查 |
| SeaTunnel 手工执行 | 待验证 |
| DolphinScheduler 调度 | 待验证 |
| 数据同步结果 | 待验证 |

**实施原则：先手工运行 SeaTunnel，确认 MySQL → Doris 成功，再接入 DolphinScheduler。不要同时排查数据库、Connector、SeaTunnel 和调度器四个层面的问题。**
