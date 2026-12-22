# SeaTunnel HTTP API → Doris 数据同步案例

**项目名称：** 海康门禁事件 API 同步 Doris  
**SeaTunnel 版本：** 3.1.0  
**DolphinScheduler 版本：** 3.4.3  
**运行模式：** SeaTunnel Local  
**操作系统：** Rocky Linux 9.9  
**执行主机：** dw-etl01

---

# 01. 案例目标

通过 SeaTunnel 原生 HTTP Source 直接调用得帆 iPaaS 门禁事件 API，完成数据采集、JSON 解析、字段转换，并写入 Doris。

本案例不再使用 DolphinScheduler HTTP Task 传递大 JSON，也不通过 Shell/Python 调用业务 API。

## 1.1 数据链路

```text
得帆 iPaaS API
      |
      | HTTP POST {}
      v
SeaTunnel HTTP Source
      |
      | 提取 data.list 数组
      v
SeaTunnel SQL Transform
      |
      | 字段映射、字段筛选
      v
SeaTunnel Doris Sink
      |
      v
Doris demo_dw.ods_access_event
      |
      v
DolphinScheduler 定时调度
```

## 1.2 环境信息

| 项目 | 配置 |
|---|---|
| ETL 主机 | dw-etl01 |
| SeaTunnel 目录 | /opt/seatunnel |
| SeaTunnel 版本 | 3.1.0 |
| SeaTunnel 模式 | Local |
| 作业目录 | /opt/seatunnel/jobs/http_api_to_doris |
| Doris 数据库 | demo_dw |
| Doris 表 | ods_access_event |
| API 请求方式 | POST |
| API 请求 Body | {} |

## 1.3 API 信息

```text
URL:
http://10.2.1.31:30080/ipaas/public/API_lSWrC

Method:
POST

Content-Type:
application/json

Body:
{}
```

API 业务响应结构：

```json
{
  "code": "0",
  "msg": "success",
  "data": {
    "pageSize": 200,
    "list": [
      {
        "eventId": "6652bed8a9f595b26e1262a75b1d9835",
        "eventName": "人脸认证成功",
        "eventTime": "2026-12-21T23:42:38+08:00",
        "personId": "593886",
        "cardNo": "",
        "personName": "员工姓名",
        "orgIndexCode": "091439",
        "orgName": "组织名称",
        "doorName": "考勤机_门_1",
        "doorIndexCode": "c27789c84c814a36a3ada3092dd17bb1",
        "doorRegionIndexCode": "4e9049f57cd049f19a57f1f47461e6d6",
        "picUri": "/pic/xxx",
        "svrIndexCode": "6faee8d4-ddd3-46a2-8d75-2e87381f8ff5",
        "eventType": 196893,
        "inAndOutType": 1,
        "readerDevIndexCode": "a2d9f744b5bc4b23aeb9980f5ae6bde0",
        "readerDevName": "读卡器_1",
        "devIndexCode": "5a42a898acca498b8df0b590612a6f92",
        "devName": "工业大楼1#考勤机",
        "identityCardUri": null,
        "receiveTime": "2026-12-21T23:42:41+08:00",
        "jobNo": "593886",
        "studentId": null,
        "certNo": "420921197702104842"
      }
    ]
  }
}
```

注意：以上是业务 API 的 JSON 结构。DolphinScheduler HTTP Task 日志中的 `success/body` 是任务执行日志的包装展示，SeaTunnel 直接访问 API 时应先验证实际 HTTP 响应结构。

---

# 02. 检查 SeaTunnel 插件

先确认 HTTP Source、Doris Sink 和 SQL Transform 所需组件。

进入 ETL 主机：

```bash
cd /opt/seatunnel
```

检查 HTTP 插件：

```bash
echo "===== HTTP Connector ====="

find /opt/seatunnel/connectors \
  -maxdepth 1 \
  -type f \
  -iname '*http*'
```

预期需要：

```text
connector-http-base-3.1.0.jar
```

检查 Doris 插件：

```bash
echo "===== Doris Connector ====="

ls -lh /opt/seatunnel/connectors/connector-doris-3.1.0.jar
```

检查 JDBC 驱动：

```bash
echo "===== JDBC Driver ====="

find /opt/seatunnel/lib \
  -maxdepth 1 \
  -type f \
  -iname '*mysql*connector*.jar'
```

## 2.1 如果缺少 HTTP Connector

先检查：

```bash
cat /opt/seatunnel/config/plugin_config
```

如果没有 HTTP 插件，在现有配置中增加：

```text
--seatunnel-connectors--
connector-http-base
--end--
```

注意：不要覆盖原有的 connector-jdbc、connector-doris 等配置。

安装插件：

```bash
cd /opt/seatunnel

sh bin/install-plugin.sh
```

检查：

```bash
find /opt/seatunnel/connectors \
  -maxdepth 1 \
  -type f \
  -iname '*http*'
```

必须使用与 SeaTunnel 3.1.0 对应的插件。

## 2.2 检查 SQL Transform 插件

检查安装包：

```bash
find /opt/seatunnel \
  -type f \
  -iname '*transform*'
```

确认当前发行包包含 SQL Transform 实现。不要将 HTTP Source 和 SQL Transform 当作同一个插件。

---

# 03. 验证 API 直接访问

在 dw-etl01 上执行一次小型验证。

```bash
curl -sS \
  -X POST \
  'http://10.2.1.31:30080/ipaas/public/API_lSWrC' \
  -H 'Content-Type: application/json' \
  -d '{}' \
  -o /tmp/ipaas_test.json
```

检查文件大小：

```bash
wc -c /tmp/ipaas_test.json
```

检查 JSON 格式：

```bash
python3 -m json.tool \
  /tmp/ipaas_test.json > /dev/null

echo $?
```

如果输出 0，说明 JSON 格式正常。

只查看汇总信息，不打印员工姓名和证件号码：

```bash
python3 - <<'PY'
import json

path = "/tmp/ipaas_test.json"

with open(path, "r", encoding="utf-8") as f:
    obj = json.load(f)

print("code:", obj.get("code"))
print("msg:", obj.get("msg"))

data = obj.get("data") or {}
records = data.get("list") or []

print("pageSize:", data.get("pageSize"))
print("实际记录数:", len(records))
PY
```

预期：

```text
code: 0
msg: success
pageSize: 200
实际记录数: 5
```

实际记录数以接口返回为准。

如果这里返回的不是 `code/msg/data/list` 结构，先停止后续步骤，检查 API 实际响应格式。

---

# 04. 创建 Doris 数据库和目标表

连接 Doris FE：

```bash
mysql -h DORIS_FE_IP \
  -P 9030 \
  -u root \
  -p
```

将 `DORIS_FE_IP` 替换为实际 FE 地址。

创建数据库：

```sql
CREATE DATABASE IF NOT EXISTS demo_dw;

USE demo_dw;
```

创建门禁事件表：

```sql
CREATE TABLE IF NOT EXISTS ods_access_event
(
    event_id                 VARCHAR(64) NOT NULL,
    event_name               VARCHAR(100),
    event_time               VARCHAR(40),
    person_id                VARCHAR(50),
    card_no                  VARCHAR(100),
    person_name              VARCHAR(100),
    org_index_code           VARCHAR(100),
    org_name                 VARCHAR(500),
    door_name                VARCHAR(200),
    door_index_code          VARCHAR(100),
    door_region_index_code   VARCHAR(100),
    pic_uri                  VARCHAR(1000),
    svr_index_code           VARCHAR(100),
    event_type               INT,
    in_and_out_type          INT,
    reader_dev_index_code    VARCHAR(100),
    reader_dev_name          VARCHAR(200),
    dev_index_code           VARCHAR(100),
    dev_name                 VARCHAR(200),
    identity_card_uri        VARCHAR(1000),
    receive_time             VARCHAR(40),
    job_no                   VARCHAR(50),
    student_id               VARCHAR(50),
    etl_create_time          DATETIME DEFAULT CURRENT_TIMESTAMP
)
UNIQUE KEY(event_id)
DISTRIBUTED BY HASH(event_id) BUCKETS 4
PROPERTIES
(
    "replication_num" = "1",
    "enable_unique_key_merge_on_write" = "true"
);
```

说明：

1. `event_id` 作为唯一键，重复同步时可以按事件 ID 更新记录。
2. `event_time` 和 `receive_time` 先使用 VARCHAR，保留 API 的时区字符串。
3. 本案例不将 `certNo` 写入目标表，避免把完整身份证号复制到数仓。
4. `replication_num=1` 仅用于当前单副本 DEMO。

验证表：

```sql
DESC demo_dw.ods_access_event;
```

---

# 05. 创建 SeaTunnel 作业目录

在 dw-etl01 上执行：

```bash
mkdir -p /opt/seatunnel/jobs/http_api_to_doris

cd /opt/seatunnel/jobs/http_api_to_doris
```

最终目录：

```text
/opt/seatunnel/jobs/http_api_to_doris/
├── http_to_doris.conf
├── run.sh
└── logs/
```

创建日志目录：

```bash
mkdir -p logs
```

---

# 06. 编写 SeaTunnel 配置文件

文件：

```text
/opt/seatunnel/jobs/http_api_to_doris/http_to_doris.conf
```

配置内容：

```hocon
env {
  parallelism = 1
  job.mode = "BATCH"
}

source {
  Http {
    plugin_output = "http_access_event"

    url = "http://10.2.1.31:30080/ipaas/public/API_lSWrC"

    method = "POST"

    headers {
      Content-Type = "application/json"
    }

    body = "{}"

    format = "json"

    # 直接从 JSON 数组中提取每条门禁记录
    content_field = "$.data.list[*]"

    schema = {
      fields {
        eventId = string
        eventName = string
        eventTime = string
        personId = string
        cardNo = string
        personName = string
        orgIndexCode = string
        orgName = string
        doorName = string
        doorIndexCode = string
        doorRegionIndexCode = string
        picUri = string
        svrIndexCode = string
        eventType = int
        inAndOutType = int
        readerDevIndexCode = string
        readerDevName = string
        devIndexCode = string
        devName = string
        identityCardUri = string
        receiveTime = string
        jobNo = string
        studentId = string
        certNo = string
      }
    }

    connect_timeout_ms = 30000
    socket_timeout_ms = 120000

    retry = 3
    retry_backoff_multiplier_ms = 1000
    retry_backoff_max_ms = 10000

    common-options {
      send_timeout_ms = 120000
    }
  }
}

transform {
  Sql {
    plugin_input = "http_access_event"
    plugin_output = "access_event_clean"

    query = """
      SELECT
        eventId AS event_id,
        eventName AS event_name,
        eventTime AS event_time,
        personId AS person_id,
        cardNo AS card_no,
        personName AS person_name,
        orgIndexCode AS org_index_code,
        orgName AS org_name,
        doorName AS door_name,
        doorIndexCode AS door_index_code,
        doorRegionIndexCode AS door_region_index_code,
        picUri AS pic_uri,
        svrIndexCode AS svr_index_code,
        eventType AS event_type,
        inAndOutType AS in_and_out_type,
        readerDevIndexCode AS reader_dev_index_code,
        readerDevName AS reader_dev_name,
        devIndexCode AS dev_index_code,
        devName AS dev_name,
        identityCardUri AS identity_card_uri,
        receiveTime AS receive_time,
        jobNo AS job_no,
        studentId AS student_id
      FROM http_access_event
      WHERE eventId IS NOT NULL
    """
  }
}

sink {
  Doris {
    plugin_input = "access_event_clean"

    fenodes = "DORIS_FE_IP:8030"

    username = "root"
    password = "DORIS_PASSWORD"

    database = "demo_dw"
    table = "ods_access_event"

    sink.enable-2pc = true
    sink.label-prefix = "http_access_event"

    doris.config {
      format = "json"
      read_json_by_line = "true"
    }
  }
}
```

注意：

1. 将 `DORIS_FE_IP` 替换为实际 FE IP。
2. 将 `DORIS_PASSWORD` 替换为 Doris 密码。
3. 以上配置假设 API 直接返回 `code/msg/data/list` 结构。
4. `content_field` 负责将 `data.list` 数组中的每个对象提取为一条 SeaTunnel 数据记录。
5. `Sql` Transform 负责字段映射和筛选，不再需要 Python 转换 JSON。
6. `certNo` 仅作为源端字段解析，不进入 SQL 输出字段和 Doris 表。
7. 如果接口返回外层 `success/body` 包装而不是直接业务 JSON，需要先调整 JSON 提取路径；不能直接沿用本配置。

`Http Source` 的 `content_field`、POST Body、分页和 JSON Schema 参数均来自 SeaTunnel 3.1.0 官方文档；SQL Transform 使用官方的 `plugin_input`、`plugin_output` 和 SQL 查询方式。

---

# 07. 配置 Doris 连接

修改配置：

```bash
vi /opt/seatunnel/jobs/http_api_to_doris/http_to_doris.conf
```

将：

```hocon
fenodes = "DORIS_FE_IP:8030"
```

改为实际 Doris FE 地址。

例如：

```hocon
fenodes = "10.2.1.120:8030"
```

用户名、密码按实际环境填写。

检查 dw-etl01 是否能访问 Doris：

```bash
nc -zv DORIS_FE_IP 8030
nc -zv DORIS_FE_IP 9030
```

SeaTunnel Doris Sink 通过 Stream Load 写入数据，因此除了 FE 地址，还要确认 Doris BE 的 HTTP 地址能够被 `dw-etl01` 访问。

---

# 08. 编写 SeaTunnel 启动脚本

文件：

```text
/opt/seatunnel/jobs/http_api_to_doris/run.sh
```

脚本：

```bash
#!/bin/bash

set -Eeuo pipefail

WORK_DIR="/opt/seatunnel/jobs/http_api_to_doris"
SEATUNNEL_HOME="/opt/seatunnel"

CONFIG_FILE="${WORK_DIR}/http_to_doris.conf"
LOG_DIR="${WORK_DIR}/logs"

mkdir -p "${LOG_DIR}"

RUN_TIME=$(date '+%Y%m%d_%H%M%S')
LOG_FILE="${LOG_DIR}/http_to_doris_${RUN_TIME}.log"

echo "=================================================="
echo "SeaTunnel HTTP API -> Doris"
echo "开始时间：$(date '+%F %T')"
echo "=================================================="

if [[ ! -f "${CONFIG_FILE}" ]]; then
    echo "[ERROR] 配置文件不存在：${CONFIG_FILE}"
    exit 1
fi

cd "${SEATUNNEL_HOME}"

echo "[INFO] 开始执行 SeaTunnel Local"
echo "[INFO] 配置文件：${CONFIG_FILE}"

./bin/seatunnel.sh \
    --config "${CONFIG_FILE}" \
    -m local \
    2>&1 | tee "${LOG_FILE}"

RESULT=${PIPESTATUS[0]}

if [[ ${RESULT} -ne 0 ]]; then
    echo "[ERROR] SeaTunnel 执行失败，退出码：${RESULT}"
    exit ${RESULT}
fi

echo "=================================================="
echo "[SUCCESS] SeaTunnel 执行成功"
echo "结束时间：$(date '+%F %T')"
echo "日志文件：${LOG_FILE}"
echo "=================================================="
```

设置执行权限：

```bash
chmod +x /opt/seatunnel/jobs/http_api_to_doris/run.sh
```

注意：Shell 脚本只负责启动 SeaTunnel，不再负责 HTTP 请求和 JSON 转换。

---

# 09. 第一次单独运行 SeaTunnel

在接入 DolphinScheduler 前，先独立运行。

```bash
cd /opt/seatunnel/jobs/http_api_to_doris

bash run.sh
```

观察执行日志。

成功时应看到 SeaTunnel 作业正常结束，Doris Sink 没有写入异常。

检查最新日志：

```bash
ls -ltr /opt/seatunnel/jobs/http_api_to_doris/logs/
```

检查 Doris 数据：

```sql
SELECT COUNT(*)
FROM demo_dw.ods_access_event;
```

查看部分记录：

```sql
SELECT
    event_id,
    event_name,
    event_time,
    person_id,
    person_name,
    door_name,
    event_type,
    in_and_out_type
FROM demo_dw.ods_access_event
ORDER BY event_time DESC
LIMIT 20;
```

---

# 10. DolphinScheduler 工作流配置

SeaTunnel 单独运行成功后，再接入 DolphinScheduler。

工作流名称：

```text
WF_HTTP_API_TO_DORIS
```

工作流结构：

```text
START
  |
SHELL_SEATUNNEL_HTTP_TO_DORIS
  |
END
```

不再创建 HTTP_POST_API 节点。

## 10.1 创建 Shell 节点

节点名称：

```text
SHELL_SEATUNNEL_HTTP_TO_DORIS
```

节点类型：

```text
SHELL
```

Shell 脚本：

```bash
#!/bin/bash

set -Eeuo pipefail

bash /opt/seatunnel/jobs/http_api_to_doris/run.sh
```

节点参数：

不需要添加任何自定义 IN 参数。

不需要传递：

```text
${HTTP_POST_API.response}
```

## 10.2 配置执行用户

建议使用：

```text
dolphinscheduler
```

检查目录权限：

```bash
chown -R dolphinscheduler:dolphinscheduler \
  /opt/seatunnel/jobs/http_api_to_doris

chmod +x \
  /opt/seatunnel/jobs/http_api_to_doris/run.sh
```

还需要确认 dolphinscheduler 用户对 `/opt/seatunnel` 有读取和执行权限。

如果 SeaTunnel 作业需要读取配置、Connector 和 JDBC Driver，也必须保证该用户有相应权限。

## 10.3 配置工作流

连接：

```text
START
  |
SHELL_SEATUNNEL_HTTP_TO_DORIS
  |
END
```

先手动运行工作流，确认成功。

成功后再配置定时调度。

例如：

```text
每天 01:00 执行
```

具体调度时间可按实际数据同步要求设置。

---

# 11. 数据验证

## 11.1 检查 Doris 数据量

```sql
SELECT COUNT(*)
FROM demo_dw.ods_access_event;
```

## 11.2 检查事件 ID 是否重复

```sql
SELECT
    event_id,
    COUNT(*) AS cnt
FROM demo_dw.ods_access_event
GROUP BY event_id
HAVING COUNT(*) > 1;
```

使用 UNIQUE KEY 后，重复 event_id 应按唯一键模型更新，而不是保留为多条独立记录。

## 11.3 检查时间字段

```sql
SELECT
    event_id,
    event_time,
    receive_time
FROM demo_dw.ods_access_event
ORDER BY event_time DESC
LIMIT 20;
```

---

# 12. 常见问题

## 12.1 找不到 HTTP Connector

检查：

```bash
find /opt/seatunnel/connectors \
  -maxdepth 1 \
  -type f \
  -iname '*http*'
```

需要安装与 SeaTunnel 3.1.0 对应的 `connector-http-base`。

## 12.2 API 返回 401 或 403

检查 API 是否需要认证 Header、Token 或其他请求参数。

当前案例按已验证的 POST `{}` 配置编写。如果 iPaaS 后续增加认证要求，需要同步调整 HTTP Source 的 headers。

## 12.3 HTTP 连接超时

检查：

```bash
curl -v \
  -X POST \
  'http://10.2.1.31:30080/ipaas/public/API_lSWrC' \
  -H 'Content-Type: application/json' \
  -d '{}'
```

确认 dw-etl01 到 iPaaS 的网络正常。

## 12.4 JSON 字段解析失败

检查 API 是否直接返回：

```json
{
  "code": "0",
  "msg": "success",
  "data": {
    "list": []
  }
}
```

如果 API 的真实响应结构不同，调整：

```hocon
content_field = "$.data.list[*]"
```

## 12.5 Doris 写入失败

检查：

- FE 8030 是否可达。
- BE HTTP 端口是否可达。
- Doris 账号是否有目标库写入权限。
- Doris 表结构与 SeaTunnel 输出字段是否一致。
- JDBC Driver 是否正确放入 SeaTunnel 对应的运行类路径。

## 12.6 分页问题

当前已知接口返回：

```json
{
  "pageSize": 200,
  "list": []
}
```

但还没有确认接口具体使用什么请求字段分页。

SeaTunnel HTTP Source 支持 `PageNumber` 和 `Cursor` 两种分页模式，但必须知道接口实际的页码参数、每页数量参数及结束条件，才能正确配置。

在拿到 iPaaS API 分页说明之前，本案例先按一次请求返回的数据集运行，不虚构 `pageNo`、`pageSize` 等请求参数。

---

# 13. 本案例验收标准

| 序号 | 验收项目 | 预期结果 |
|---|---|---|
| 1 | HTTP Connector | 成功加载 |
| 2 | HTTP API 请求 | HTTP 200 |
| 3 | JSON 解析 | 正确提取 data.list |
| 4 | SQL Transform | 正确完成字段映射 |
| 5 | Doris Sink | 成功写入 |
| 6 | Doris 数据验证 | 查询到门禁事件 |
| 7 | SeaTunnel Local | 独立执行成功 |
| 8 | DolphinScheduler | Shell 任务执行成功 |
| 9 | 工作流调度 | 能够按计划自动执行 |
| 10 | 数据重复验证 | event_id 唯一键生效 |

---

# 14. 最终架构说明

本案例中各组件职责：

| 组件 | 职责 |
|---|---|
| 得帆 iPaaS | 提供门禁事件 API |
| SeaTunnel HTTP Source | 调用 API，读取数据 |
| SeaTunnel SQL Transform | 数据提取、转换和字段映射 |
| SeaTunnel Doris Sink | 批量写入 Doris |
| DolphinScheduler | 作业编排、定时调度、失败告警 |
| Doris | 存储门禁事件 ODS 数据 |

**核心原则：数据由 SeaTunnel 直接采集和处理，DolphinScheduler 只调度，不承担大数据传输。**
