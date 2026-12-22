# iPaaS HTTP API → SeaTunnel → Doris 数据同步案例

## 1. 项目目标

通过 SeaTunnel 从得帆 iPaaS 获取门禁事件数据，完成 JSON 解析、字段转换后写入 Apache Doris，最后由 DolphinScheduler 负责定时调度。

本案例采用以下职责划分：

| 组件 | 负责内容 |
|---|---|
| 得帆 iPaaS | 提供门禁事件 API |
| SeaTunnel | API 数据采集、JSON 解析、数据转换、写入 Doris |
| DolphinScheduler | 工作流调度、任务执行、日志管理、失败重试 |
| Doris | 数据存储和后续数据分析 |

**设计原则：DolphinScheduler 不负责传递业务 JSON，所有业务数据处理均由 SeaTunnel 完成。**

---

## 2. 当前服务器环境

| 项目 | 当前配置 |
|---|---|
| 主机名 | dw-etl01 |
| IP 地址 | 10.2.1.139 |
| 操作系统 | Rocky Linux 9.9 |
| DolphinScheduler | 3.4.3 |
| DolphinScheduler 安装目录 | /opt/dolphinscheduler-dist |
| SeaTunnel | 3.1.0 |
| SeaTunnel 安装目录 | /opt/seatunnel |
| SeaTunnel 运行模式 | Local |
| DolphinScheduler 执行用户 | dolphinscheduler |
| Doris 数据库 | demo_dw |

### 2.1 SeaTunnel 运行方式

本案例使用 SeaTunnel Local 模式。

SeaTunnel 不需要作为常驻服务启动，而是在 DolphinScheduler 调度时执行任务：

```bash
/opt/seatunnel/bin/seatunnel.sh \
  --config /opt/seatunnel/jobs/http_api_to_doris/http_api_to_doris.conf \
  -m local
```

---

## 3. iPaaS API 信息

### 3.1 API 基本信息

| 项目 | 配置 |
|---|---|
| API 地址 | http://10.2.1.31:30080/ipaas/public/API_lSWrC |
| 请求方式 | POST |
| Content-Type | application/json |
| 请求 Body | {} |

### 3.2 API 返回结构

目前已实际调用 API，HTTP 状态码为 200。

API 返回的是两层 JSON：

第一层：

```json
{
  "success": true,
  "body": "{\"code\":\"0\",\"msg\":\"success\",\"data\":{\"pageSize\":200,\"list\":[...]}}"
}
```

注意：第一层的 `body` 是 JSON 字符串，而不是 JSON 对象。

第二层才是真正的业务数据：

```json
{
  "code": "0",
  "msg": "success",
  "data": {
    "pageSize": 200,
    "list": [
      {
        "eventId": "事件ID",
        "eventName": "人脸认证成功",
        "eventTime": "2026-12-21T23:42:38+08:00",
        "personId": "593886",
        "cardNo": "",
        "personName": "员工姓名",
        "orgIndexCode": "组织编码",
        "orgName": "组织名称",
        "doorName": "门禁名称",
        "doorIndexCode": "门禁编码",
        "doorRegionIndexCode": "门禁区域编码",
        "picUri": "图片地址",
        "svrIndexCode": "服务器编码",
        "eventType": 196893,
        "inAndOutType": 1,
        "readerDevIndexCode": "读卡器编码",
        "readerDevName": "读卡器名称",
        "devIndexCode": "设备编码",
        "devName": "设备名称",
        "identityCardUri": null,
        "receiveTime": "2026-12-21T23:42:41+08:00",
        "jobNo": "工号",
        "studentId": null,
        "certNo": "证件号码"
      }
    ]
  }
}
```

### 3.3 已完成的 JSON 验证

已通过 Python 验证外层 JSON 和内层业务 JSON：

```python
import json

path = "/tmp/ipaas_test.json"

with open(path, "r", encoding="utf-8") as f:
    outer = json.load(f)

print("===== 第一层响应 =====")
print("success:", outer.get("success"))

body = outer.get("body")

if not body:
    raise SystemExit("ERROR: 外层 JSON 没有 body 字段")

if isinstance(body, str):
    data_obj = json.loads(body)
else:
    data_obj = body

print("\n===== 第二层业务响应 =====")
print("code:", data_obj.get("code"))
print("msg:", data_obj.get("msg"))

data = data_obj.get("data") or {}
records = data.get("list") or []

print("pageSize:", data.get("pageSize"))
print("实际记录数:", len(records))

if records:
    print("第一条记录字段：", list(records[0].keys()))
```

实际验证结果：

```text
===== 第一层响应 =====
success: True

===== 第二层业务响应 =====
code: 0
msg: success
pageSize: 200
实际记录数: 200

第一条记录字段：
['eventId', 'eventName', 'eventTime', 'personId',
 'cardNo', 'personName', 'orgIndexCode', 'orgName',
 'doorName', 'doorIndexCode', 'doorRegionIndexCode',
 'picUri', 'svrIndexCode', 'eventType', 'inAndOutType',
 'readerDevIndexCode', 'readerDevName', 'devIndexCode',
 'devName', 'identityCardUri', 'receiveTime', 'jobNo',
 'studentId', 'certNo']
```

**当前确认：API 可以正常访问，业务 JSON 解析成功，实际返回 200 条门禁事件。**

---

## 4. 整体架构设计

```text
                 DolphinScheduler
                         |
                         |
                         v
              SHELL_SEATUNNEL_HTTP_TO_DORIS
                         |
                         |
                         v
                   SeaTunnel Local
                         |
                         |
              +----------+----------+
              |          |          |
              v          v          v
           HTTP       JSON解析     Transform
           Source                  字段转换
              |          |          |
              +----------+----------+
                         |
                         v
                     Doris Sink
                         |
                         v
                  Doris: demo_dw
```

### 4.1 DolphinScheduler 工作流

工作流只保留三个节点：

| 顺序 | 节点名称 | 类型 | 作用 |
|---|---|---|---|
| 1 | START | Start | 工作流开始 |
| 2 | SHELL_SEATUNNEL_HTTP_TO_DORIS | Shell | 执行 SeaTunnel |
| 3 | END | End | 工作流结束 |

不再创建 HTTP Task，也不需要在 DolphinScheduler 中保存完整 API 响应。

### 4.2 SeaTunnel 任务

SeaTunnel 负责：

1. 调用 iPaaS API。
2. 获取 HTTP 响应。
3. 解析第一层 JSON。
4. 提取 body 中的第二层业务 JSON。
5. 获取 data.list 数组。
6. 转换字段类型和时间格式。
7. 写入 Doris。

注意：以上是目标处理流程。SeaTunnel 3.1.0 的 HTTP Source 是否支持当前响应结构，必须先验证 Connector 能力，再确定具体实现配置。

---

## 5. 目录规划

建议创建以下目录：

```text
/opt/seatunnel/jobs/
└── http_api_to_doris/
    ├── http_api_to_doris.conf
    ├── run.sh
    ├── logs/
    └── README.md
```

目录用途：

| 文件或目录 | 用途 |
|---|---|
| http_api_to_doris.conf | SeaTunnel 任务配置 |
| run.sh | SeaTunnel 启动脚本 |
| logs | 任务执行日志 |
| README.md | 案例说明 |

创建目录：

```bash
mkdir -p /opt/seatunnel/jobs/http_api_to_doris/logs

chown -R dolphinscheduler:dolphinscheduler \
  /opt/seatunnel/jobs/http_api_to_doris
```

---

## 6. 第一阶段：检查 SeaTunnel Connector

在编写配置之前，先检查当前安装的 Connector。

执行：

```bash
echo "===== SeaTunnel 版本 ====="

/opt/seatunnel/bin/seatunnel.sh --version

echo
echo "===== HTTP Connector ====="

find /opt/seatunnel -type f \
  \( -iname '*http*.jar' -o -iname '*http*.pom' \) \
  -print

echo
echo "===== 当前 Connectors ====="

ls -lh /opt/seatunnel/connectors/
```

重点确认：

- 是否存在 HTTP Source Connector。
- HTTP Connector 的具体名称和版本。
- 是否支持 POST 请求。
- 是否支持 application/json。
- 是否能够处理 JSON 字符串形式的 body。
- 是否支持从 JSON 数组中读取记录。

**这一阶段先检查，不要直接假设 HTTP Source 的配置参数。**

---

## 7. 第二阶段：确定双层 JSON 解析方案

当前 API 的关键问题是：

```text
外层 JSON
  |
  +-- success
  |
  +-- body（字符串）
         |
         +-- code
         +-- msg
         +-- data
                |
                +-- pageSize
                +-- list[]
```

需要验证 SeaTunnel 能否直接提取：

```text
body → data → list[]
```

如果当前 HTTP Source 不能直接解析第二层 JSON 字符串，则需要选择适配方案：

方案 A：调整 iPaaS API 返回格式。

让 API 直接返回业务 JSON 对象，不再额外包装成字符串形式的 body。

方案 B：增加轻量 JSON 适配处理。

先把 HTTP 响应中的 body 字符串解析为业务 JSON，再交给 SeaTunnel 处理。

优先考虑方案 A，因为可以减少额外的数据处理环节。

最终以实际 Connector 能力和测试结果为准。

---

## 8. 第三阶段：Doris 目标表设计

建议先创建一张门禁事件测试表。

数据库：

```sql
CREATE DATABASE IF NOT EXISTS demo_dw;
```

测试表：

```sql
CREATE TABLE IF NOT EXISTS demo_dw.dwd_access_event (
    event_id              VARCHAR(128) NOT NULL,
    event_name            VARCHAR(128),
    event_time            DATETIME,
    person_id             VARCHAR(64),
    card_no               VARCHAR(128),
    person_name           VARCHAR(128),
    org_index_code        VARCHAR(128),
    org_name              VARCHAR(256),
    door_name             VARCHAR(256),
    door_index_code       VARCHAR(128),
    door_region_index_code VARCHAR(128),
    svr_index_code        VARCHAR(128),
    event_type            INT,
    in_and_out_type       INT,
    reader_dev_index_code VARCHAR(128),
    reader_dev_name       VARCHAR(256),
    dev_index_code        VARCHAR(128),
    dev_name              VARCHAR(256),
    receive_time          DATETIME,
    job_no                VARCHAR(64)
)
UNIQUE KEY(event_id)
DISTRIBUTED BY HASH(event_id) BUCKETS 4
PROPERTIES (
    "replication_num" = "1"
);
```

说明：

- `event_id` 作为事件唯一标识。
- 使用 Unique Key，便于后续重复数据覆盖。
- `event_time` 和 `receive_time` 用于时间分析。
- 暂不采集 `certNo`、`identityCardUri`、`picUri` 等敏感或非必要字段。
- 当前为单副本测试环境，生产环境应根据 Doris 集群规模调整副本数。

注意：正式建表前还需要确认当前 Doris 版本、表模型和字段映射。

---

## 9. 第四阶段：SeaTunnel 配置

目标配置文件：

```text
/opt/seatunnel/jobs/http_api_to_doris/http_api_to_doris.conf
```

计划包含：

```text
env
source
transform
sink
```

### Source

目标：

- HTTP POST。
- URL 指向 iPaaS API。
- 请求 Body 为 `{}`。
- Content-Type 为 application/json。
- 读取业务事件数组。

### Transform

目标：

- 提取需要的业务字段。
- 统一字段名称。
- 转换时间类型。
- 转换数值类型。
- 过滤无效记录。

### Sink

目标：

- 连接 Doris。
- 写入 `demo_dw.dwd_access_event`。
- 使用 `event_id` 作为业务唯一标识。

**本节暂不填写未经确认的 HTTP Source 配置项。完成第 6、7 节验证后，再生成可运行的配置。**

---

## 10. 第五阶段：SeaTunnel 启动脚本

目标脚本：

```text
/opt/seatunnel/jobs/http_api_to_doris/run.sh
```

脚本职责：

1. 设置 SeaTunnel 环境。
2. 检查配置文件。
3. 执行 SeaTunnel Local。
4. 保存执行日志。
5. 返回 SeaTunnel 的执行状态。

启动命令最终采用：

```bash
/opt/seatunnel/bin/seatunnel.sh \
  --config /opt/seatunnel/jobs/http_api_to_doris/http_api_to_doris.conf \
  -m local
```

正式编写脚本时，还需要验证 SeaTunnel 的退出码和日志路径，确保 DolphinScheduler 能正确识别成功或失败。

---

## 11. 第六阶段：DolphinScheduler 工作流

工作流名称：

```text
WF_IPAAS_HTTP_TO_DORIS
```

节点：

```text
START
  |
  v
SHELL_SEATUNNEL_HTTP_TO_DORIS
  |
  v
END
```

Shell 节点执行：

```bash
bash /opt/seatunnel/jobs/http_api_to_doris/run.sh
```

配置要求：

- 执行用户：dolphinscheduler。
- 不传递 API 响应变量。
- 不在 Shell 节点中解析大 JSON。
- SeaTunnel 执行失败时，Shell 返回非零退出码。
- DolphinScheduler 根据 Shell 执行结果判断任务成功或失败。

---

## 12. 第七阶段：测试验收

| 步骤 | 执行内容 | 预期结果 |
|---|---|---|
| 1 | 测试 iPaaS API | HTTP 200 |
| 2 | 解析双层 JSON | code=0 |
| 3 | 获取 data.list | 当前测试返回 200 条 |
| 4 | 检查 HTTP Connector | 确认支持能力 |
| 5 | SeaTunnel 读取 API | 成功读取业务数据 |
| 6 | JSON 字段解析 | 字段映射正确 |
| 7 | Doris Sink | 成功写入 |
| 8 | Doris 查询 | 查询到测试记录 |
| 9 | DolphinScheduler 调度 | 工作流执行成功 |
| 10 | 异常测试 | 失败时能够正确返回错误状态 |

Doris 验证：

```sql
SELECT COUNT(*)
FROM demo_dw.dwd_access_event;
```

查看最新事件：

```sql
SELECT
    event_id,
    event_name,
    event_time,
    person_name,
    org_name,
    door_name,
    in_and_out_type
FROM demo_dw.dwd_access_event
ORDER BY event_time DESC
LIMIT 20;
```

---

## 13. 生产化需要考虑的问题

### 13.1 分页

当前 API 返回：

```text
pageSize = 200
实际记录数 = 200
```

需要进一步确认：

- 是否支持分页参数。
- 是否有总记录数。
- 是否支持按时间范围查询。
- 是否能查询下一页。
- 如何判断数据已经全部读取。

不能默认每次只读取 200 条就代表全部数据。

### 13.2 增量同步

建议后续以事件时间或 API 支持的更新时间作为增量条件。

需要保存上次成功同步的水位，避免重复读取大量历史数据。

### 13.3 数据去重

以 `eventId` 作为事件唯一标识，避免任务重跑产生重复数据。

### 13.4 敏感数据

门禁数据包含员工姓名、证件信息等个人信息。

生产环境应遵循最小化采集原则：

- 不采集不需要的证件号码。
- 不在任务日志打印完整 API 响应。
- 控制 Doris 表的查询权限。
- 对确需保存的个人信息进行适当保护。

### 13.5 失败重试

需要考虑：

- API 请求超时。
- API 返回业务失败。
- JSON 解析失败。
- Doris 写入失败。
- SeaTunnel 进程异常退出。
- DolphinScheduler 任务重跑。

---

## 14. 当前实施进度

| 阶段 | 内容 | 状态 |
|---|---|---|
| 1 | DolphinScheduler 环境 | 已部署 |
| 2 | SeaTunnel Local 环境 | 已部署 |
| 3 | iPaaS API 调用 | 已验证 |
| 4 | 双层 JSON 解析 | 已验证 |
| 5 | 200 条业务记录读取 | 已验证 |
| 6 | HTTP Connector 检查 | 待确认 |
| 7 | SeaTunnel HTTP Source 配置 | 待验证 |
| 8 | Doris 目标表 | 待确认/创建 |
| 9 | SeaTunnel 完整同步 | 待实施 |
| 10 | DolphinScheduler 工作流 | 待实施 |

---

## 15. 下一步执行顺序

按照以下顺序推进，不跳步：

1. 检查 SeaTunnel 3.1.0 的 HTTP Connector。
2. 确认 HTTP POST 和 JSON 解析能力。
3. 确认如何解析外层 body 字符串。
4. 确定最终 SeaTunnel Source 方案。
5. 创建 Doris 目标表。
6. 编写 SeaTunnel 配置。
7. 单独执行 SeaTunnel，验证 API 到 Doris。
8. 编写 run.sh。
9. 创建 DolphinScheduler 工作流。
10. 完成定时调度和异常重跑测试。

**当前下一步：执行第 6 节的 Connector 检查命令，确认实际安装情况后再继续编写配置。**
