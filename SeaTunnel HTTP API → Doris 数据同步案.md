# iPaaS API → SeaTunnel → Doris → DolphinScheduler 数据同步 DEMO 实施文档

> 文档版本：V1.0  
> 实施环境：Rocky Linux 9.9  
> SeaTunnel：3.1.0  
> DolphinScheduler：3.4.3  
> 运行模式：SeaTunnel Local  
> 数据目标：Apache Doris  
> 调度方式：DolphinScheduler Shell Task

---

# 1. 项目概述

## 1.1 建设目标

实现从企业 iPaaS 平台调用 API 获取门禁事件数据，通过 SeaTunnel 同步至 Doris，并由 DolphinScheduler 负责定时调度。

本案例主要验证以下能力：

1. 调用企业 iPaaS API 获取业务数据。
2. 处理 API 返回的双层 JSON 结构。
3. 将 API 数据转换为标准 JSONL 文件。
4. 使用 SeaTunnel Local 模式读取 JSONL。
5. 将数据写入 Doris 数据仓库。
6. 使用 DolphinScheduler 统一调度、监控和管理任务。

## 1.2 整体架构

```text
                    企业 iPaaS 平台
                           |
                           |
                    HTTP POST API
                           |
                           v
                http://10.2.1.31:30080
                           |
                           v
                 Python fetch_api.py
                           |
                    解析双层 JSON
                           |
                    字段映射和转换
                           |
                           v
                 JSONL 中间数据文件
                           |
                           v
                 SeaTunnel Local 模式
                           |
                    LocalFile Source
                           |
                           v
                      Doris Sink
                           |
                           v
                  Doris 数据仓库
                           ^
                           |
                  DolphinScheduler
                    Shell Task 调度
                           |
                         run.sh
```

## 1.3 设计原则

### 原则一：DolphinScheduler 不传递大 JSON

DolphinScheduler 只负责启动 Shell 脚本，不负责接收和传递 API 返回的大 JSON。

原因：

- API 返回数据可能较大。
- DolphinScheduler 节点参数存在长度限制。
- 不适合通过上下游变量传递大量 JSON。
- 文件方式更方便排查、复用和留存。

### 原则二：Python 只负责 API 数据获取和预处理

Python 负责：

- 调用 iPaaS API。
- 解析外层 JSON。
- 解析内层业务 JSON。
- 检查业务返回状态。
- 映射字段名称。
- 转换时间格式。
- 生成 JSONL 文件。

Python 不负责写入 Doris。

### 原则三：SeaTunnel 负责数据同步

SeaTunnel 负责：

- 读取 JSONL。
- 按 Schema 解析数据。
- 转换数据类型。
- 写入 Doris。

### 原则四：DolphinScheduler 负责任务调度

DolphinScheduler 只执行一个 Shell Task：

```text
SHELL_SEATUNNEL_HTTP_TO_DORIS
```

Shell Task 调用：

```text
/opt/seatunnel/jobs/http_api_to_doris/run.sh
```

---

# 2. 环境信息

## 2.1 服务器环境

| 项目 | 配置 |
|---|---|
| 主机名 | dw-etl01 |
| IP 地址 | 10.2.1.139 |
| 操作系统 | Rocky Linux 9.9 |
| 执行用户 | dolphinscheduler |
| SeaTunnel 目录 | /opt/seatunnel |
| DolphinScheduler 目录 | /opt/dolphinscheduler-dist |

## 2.2 软件版本

| 软件 | 版本 | 运行方式 |
|---|---|---|
| DolphinScheduler | 3.4.3 | 服务模式 |
| SeaTunnel | 3.1.0 | Local 模式 |
| Python | Python 3 | 命令行执行 |
| Doris | 现有 Doris 集群 | Stream Load |

## 2.3 运行模式说明

本案例 SeaTunnel 使用 Local 模式。

启动方式：

```bash
/opt/seatunnel/bin/seatunnel.sh \
  --config /opt/seatunnel/jobs/http_api_to_doris/http_api_to_doris.conf \
  -m local
```

SeaTunnel Local 模式不需要单独启动 SeaTunnel 集群服务。

每次 DolphinScheduler 调度任务时，由 Shell 脚本启动一个 SeaTunnel 任务进程。任务执行完成后进程退出。

---

# 3. 项目目录规划

## 3.1 创建项目目录

执行用户：root。

```bash
mkdir -p /opt/seatunnel/jobs/http_api_to_doris/data
mkdir -p /opt/seatunnel/jobs/http_api_to_doris/logs

chown -R dolphinscheduler:dolphinscheduler \
  /opt/seatunnel/jobs/http_api_to_doris

chmod -R 750 \
  /opt/seatunnel/jobs/http_api_to_doris
```

## 3.2 目录结构

```text
/opt/seatunnel/jobs/http_api_to_doris/
|
+-- run.sh
|
+-- fetch_api.py
|
+-- http_api_to_doris.conf
|
+-- data/
|   |
|   +-- access_event.jsonl
|
+-- logs/
    |
    +-- run_日期时间.log
```

文件说明：

| 文件 | 用途 |
|---|---|
| run.sh | 整体任务入口 |
| fetch_api.py | 调用 API、解析 JSON、生成 JSONL |
| http_api_to_doris.conf | SeaTunnel 数据同步配置 |
| access_event.jsonl | API 返回数据的中间文件 |
| logs/ | 保存执行日志 |

`access_event.jsonl` 是运行时自动生成的，不需要提前手动创建。

---

# 4. iPaaS API 接口配置

## 4.1 API 地址

```text
http://10.2.1.31:30080/ipaas/public/API_lSWrC
```

请求方式：

```text
POST
```

请求头：

```http
Content-Type: application/json
```

请求 Body：

```json
{}
```

## 4.2 API 返回结构

目前已经验证，API 返回的是双层 JSON。

第一层结构：

```json
{
  "success": true,
  "body": "{\"code\":0,\"msg\":\"success\",\"data\":{\"pageSize\":200,\"list\":[...]}}"
}
```

注意：

第一层的 `body` 是 JSON 字符串，而不是 JSON 对象。

第二层业务 JSON：

```json
{
  "code": 0,
  "msg": "success",
  "data": {
    "pageSize": 200,
    "list": [
      {
        "eventId": "事件编号",
        "eventName": "事件名称",
        "eventTime": "2026-12-22 08:30:00",
        "personId": "人员编号",
        "cardNo": "卡号",
        "personName": "人员名称",
        "orgIndexCode": "组织编码",
        "orgName": "组织路径",
        "doorName": "门禁名称",
        "doorIndexCode": "门禁编码",
        "doorRegionIndexCode": "门禁区域编码",
        "picUri": "",
        "svrIndexCode": "服务器编码",
        "eventType": 1,
        "inAndOutType": 1,
        "readerDevIndexCode": "读卡设备编码",
        "readerDevName": "读卡设备名称",
        "devIndexCode": "设备编码",
        "devName": "设备名称",
        "identityCardUri": "",
        "receiveTime": "2026-12-22 08:30:01",
        "jobNo": "",
        "studentId": "",
        "certNo": ""
      }
    ]
  }
}
```

说明：

以上是结构示例，不代表真实业务数据。

已验证接口返回：

- 外层 `success=true`。
- 内层 `code=0`。
- `msg=success`。
- `data.pageSize=200`。
- `data.list` 当前测试返回 200 条记录。
- 每条记录包含 24 个原始字段。

**注意：iPaaS API 返回结构不能调整，因此在 Python 层完成两层 JSON 解析。**

---

# 5. Python API 数据获取程序

## 5.1 创建 fetch_api.py

文件路径：

```text
/opt/seatunnel/jobs/http_api_to_doris/fetch_api.py
```

代码：

```python
#!/usr/bin/env python3
# -*- coding: utf-8 -*-

import json
import os
import urllib.request
from datetime import datetime, timezone, timedelta

# =========================================================
# 基础配置
# =========================================================

API_URL = "http://10.2.1.31:30080/ipaas/public/API_lSWrC"

JOB_HOME = "/opt/seatunnel/jobs/http_api_to_doris"

DATA_DIR = os.path.join(JOB_HOME, "data")

OUTPUT_FILE = os.path.join(DATA_DIR, "access_event.jsonl")

TEMP_FILE = OUTPUT_FILE + ".tmp"

# 东八区
TZ_CN = timezone(timedelta(hours=8))


# =========================================================
# 时间格式处理
# =========================================================

def format_datetime(value):

    if value is None or value == "":
        return None

    if isinstance(value, (int, float)):
        return value

    value = str(value).strip()

    try:
        dt = datetime.fromisoformat(
            value.replace("Z", "+00:00")
        )

        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=TZ_CN)
        else:
            dt = dt.astimezone(TZ_CN)

        return dt.strftime("%Y-%m-%d %H:%M:%S")

    except ValueError:
        raise ValueError(
            f"无法解析时间字段：{value}"
        )


# =========================================================
# 字段映射
# =========================================================

def convert_record(record):

    return {

        "event_id": record.get("eventId"),

        "event_name": record.get("eventName"),

        "event_time": format_datetime(
            record.get("eventTime")
        ),

        "person_id": record.get("personId"),

        "card_no": record.get("cardNo"),

        "person_name": record.get("personName"),

        "org_index_code": record.get("orgIndexCode"),

        "org_name": record.get("orgName"),

        "door_name": record.get("doorName"),

        "door_index_code": record.get("doorIndexCode"),

        "door_region_index_code": record.get(
            "doorRegionIndexCode"
        ),

        "svr_index_code": record.get("svrIndexCode"),

        "event_type": record.get("eventType"),

        "in_and_out_type": record.get("inAndOutType"),

        "reader_dev_index_code": record.get(
            "readerDevIndexCode"
        ),

        "reader_dev_name": record.get("readerDevName"),

        "dev_index_code": record.get("devIndexCode"),

        "dev_name": record.get("devName"),

        "receive_time": format_datetime(
            record.get("receiveTime")
        ),

        "job_no": record.get("jobNo")

    }


# =========================================================
# API 请求
# =========================================================

def fetch_api():

    request = urllib.request.Request(

        API_URL,

        data=b"{}",

        headers={
            "Content-Type": "application/json"
        },

        method="POST"

    )

    with urllib.request.urlopen(
        request,
        timeout=60
    ) as response:

        raw = response.read()

        charset = (
            response.headers.get_content_charset()
            or "utf-8"
        )

    # 第一层 JSON
    outer = json.loads(
        raw.decode(charset)
    )

    if outer.get("success") is not True:

        raise RuntimeError(
            f"API 外层请求失败：{outer}"
        )

    # 第二层 JSON
    body = outer.get("body")

    if isinstance(body, str):

        business_data = json.loads(body)

    elif isinstance(body, dict):

        business_data = body

    else:

        raise RuntimeError(
            "API body 不是有效 JSON 字符串或对象"
        )

    if str(business_data.get("code")) != "0":

        raise RuntimeError(
            f"API 业务请求失败：{business_data}"
        )

    records = (
        business_data
        .get("data", {})
        .get("list", [])
    )

    if not isinstance(records, list):

        raise RuntimeError(
            "API data.list 不是数组"
        )

    if not records:

        raise RuntimeError(
            "API 没有返回业务数据，停止同步"
        )

    return records


# =========================================================
# 写入 JSONL
# =========================================================

def write_jsonl(records):

    os.makedirs(
        DATA_DIR,
        exist_ok=True
    )

    count = 0

    with open(
        TEMP_FILE,
        "w",
        encoding="utf-8",
        newline="\n"
    ) as file:

        for record in records:

            row = convert_record(record)

            line = json.dumps(
                row,
                ensure_ascii=False
            )

            file.write(line + "\n")

            count += 1

    # 临时文件完整写入后再替换正式文件
    os.replace(
        TEMP_FILE,
        OUTPUT_FILE
    )

    return count


# =========================================================
# 主程序
# =========================================================

def main():

    print("========== iPaaS API 数据同步开始 ==========")

    records = fetch_api()

    print(
        f"API 获取记录数量：{len(records)}"
    )

    count = write_jsonl(records)

    print(
        f"JSONL 写入记录数量：{count}"
    )

    print(
        f"JSONL 文件：{OUTPUT_FILE}"
    )

    print("========== iPaaS API 数据同步完成 ==========")


if __name__ == "__main__":

    main()
```

## 5.2 设置执行权限

```bash
chmod 750 \
  /opt/seatunnel/jobs/http_api_to_doris/fetch_api.py
```

## 5.3 单独测试 API

切换至执行用户：

```bash
su - dolphinscheduler
```

执行：

```bash
cd /opt/seatunnel/jobs/http_api_to_doris

python3 fetch_api.py
```

预期结果：

```text
========== iPaaS API 数据同步开始 ==========
API 获取记录数量：200
JSONL 写入记录数量：200
JSONL 文件：/opt/seatunnel/jobs/http_api_to_doris/data/access_event.jsonl
========== iPaaS API 数据同步完成 ==========
```

实际数量以 API 返回为准。

## 5.4 检查 JSONL 文件

```bash
ls -lh \
  /opt/seatunnel/jobs/http_api_to_doris/data/access_event.jsonl
```

检查记录数量：

```bash
wc -l \
  /opt/seatunnel/jobs/http_api_to_doris/data/access_event.jsonl
```

检查字段：

```bash
python3 - <<'PY'
import json

path = "/opt/seatunnel/jobs/http_api_to_doris/data/access_event.jsonl"

with open(path, "r", encoding="utf-8") as f:
    row = json.loads(f.readline())

print("字段数量：", len(row))
print("字段列表：", list(row.keys()))

for key in [
    "event_id",
    "event_name",
    "event_time",
    "org_name",
    "door_name"
]:
    print(key, "=", repr(row.get(key)))
PY
```

注意：

如果数据已经出现 `????` 或 Unicode 替换字符 `�`，需要检查 API 原始响应和 Python 解码过程。UTF-8 环境变量本身不能恢复已经丢失的字符。

---

# 6. Doris 目标库和数据表

## 6.1 Doris 连接信息

需要根据现场 Doris 环境填写：

| 配置项 | 值 |
|---|---|
| FE 地址 | 填写实际 Doris FE IP |
| FE HTTP Port | 8030（以实际配置为准） |
| FE Query Port | 9030（以实际配置为准） |
| 数据库 | demo_dw |
| 用户名 | 填写实际 Doris 用户 |
| 密码 | 填写实际 Doris 密码 |

说明：

- SeaTunnel Doris Sink 的 `fenodes` 使用 FE HTTP 地址及 HTTP 端口。
- MySQL 客户端连接 Doris 使用 FE Query Port。
- 不要混用 8030 和 9030。

## 6.2 创建数据库

通过 MySQL 客户端连接 Doris：

```bash
mysql -h Doris_FE_IP -P 9030 -u Doris用户名 -p
```

执行：

```sql
CREATE DATABASE IF NOT EXISTS demo_dw;
```

## 6.3 创建目标表

```sql
CREATE TABLE IF NOT EXISTS demo_dw.dwd_access_event
(
    event_id VARCHAR(128) NOT NULL,

    event_name VARCHAR(256),

    event_time DATETIME,

    person_id VARCHAR(64),

    card_no VARCHAR(128),

    person_name VARCHAR(256),

    org_index_code VARCHAR(128),

    org_name VARCHAR(1024),

    door_name VARCHAR(512),

    door_index_code VARCHAR(128),

    door_region_index_code VARCHAR(128),

    svr_index_code VARCHAR(128),

    event_type INT,

    in_and_out_type INT,

    reader_dev_index_code VARCHAR(128),

    reader_dev_name VARCHAR(512),

    dev_index_code VARCHAR(128),

    dev_name VARCHAR(512),

    receive_time DATETIME,

    job_no VARCHAR(64)
)
UNIQUE KEY(event_id)
DISTRIBUTED BY HASH(event_id) BUCKETS 4
PROPERTIES
(
    "replication_num" = "1"
);
```

说明：

1. 这是测试 DEMO 表结构。
2. `replication_num=1` 适用于单副本测试环境，生产环境需要按集群副本规划调整。
3. `event_id` 作为唯一键，重复事件按 Doris Unique Key 表的更新语义处理。
4. `org_name` 使用 VARCHAR(1024)，预留多级组织路径长度。
5. 实际部署前需要根据 API 字段类型和 Doris 版本检查表结构。

## 6.4 检查表结构

```sql
DESC demo_dw.dwd_access_event;
```

---

# 7. SeaTunnel 配置

## 7.1 创建配置文件

路径：

```text
/opt/seatunnel/jobs/http_api_to_doris/http_api_to_doris.conf
```

配置：

```hocon
env {
  parallelism = 1
  job.mode = "BATCH"
}

source {
  LocalFile {
    path = "/opt/seatunnel/jobs/http_api_to_doris/data/"
    file_format_type = "json"
    encoding = "UTF-8"

    schema {
      fields {
        event_id = string
        event_name = string
        event_time = timestamp
        person_id = string
        card_no = string
        person_name = string
        org_index_code = string
        org_name = string
        door_name = string
        door_index_code = string
        door_region_index_code = string
        svr_index_code = string
        event_type = int
        in_and_out_type = int
        reader_dev_index_code = string
        reader_dev_name = string
        dev_index_code = string
        dev_name = string
        receive_time = timestamp
        job_no = string
      }
    }

    datetime_format = "yyyy-MM-dd HH:mm:ss"
  }
}

sink {
  Doris {
    fenodes = "填写Doris_FE_IP:8030"

    username = "填写Doris用户名"

    password = "填写Doris密码"

    database = "demo_dw"

    table = "dwd_access_event"

    sink.label-prefix = "ipaas_access_event"

    sink.enable-2pc = true

    sink.max-retries = 3

    doris.batch.size = 500

    doris.config = {
      format = "json"
      read_json_by_line = "true"
    }
  }
}
```

重要：

- `fenodes` 必须填写实际 Doris FE HTTP 地址。
- `username`、`password` 填写实际账号。
- 配置中的连接器参数需要与当前实际安装的 SeaTunnel 3.1.0 插件保持一致。
- 当前案例已经进入 Doris Stream Load 阶段，后续如调整连接器参数，应先保留已验证可运行的配置，再逐项变更。
- `event_type`、`in_and_out_type` 应确认 API 实际返回类型为整数，不能仅根据字段名称判断。
- 如果时间格式或字段类型与源数据不一致，需要在源数据转换或 Schema 层处理。

## 7.2 配置文件权限

```bash
chown dolphinscheduler:dolphinscheduler \
  /opt/seatunnel/jobs/http_api_to_doris/http_api_to_doris.conf

chmod 640 \
  /opt/seatunnel/jobs/http_api_to_doris/http_api_to_doris.conf
```

---

# 8. 创建统一执行脚本 run.sh

## 8.1 设计目标

`run.sh` 是整个同步任务的统一入口。

执行顺序：

```text
1. 初始化环境
2. 检查目录和程序
3. 获取任务锁
4. 调用 fetch_api.py
5. 检查 JSONL 文件
6. 启动 SeaTunnel Local
7. 输出日志
8. 返回执行状态
```

## 8.2 创建 run.sh

路径：

```text
/opt/seatunnel/jobs/http_api_to_doris/run.sh
```

代码：

```bash
#!/bin/bash

set -Eeuo pipefail

# =========================================================
# 基础环境
# =========================================================

export TZ=Asia/Shanghai

JOB_HOME="/opt/seatunnel/jobs/http_api_to_doris"

PYTHON_SCRIPT="${JOB_HOME}/fetch_api.py"

CONFIG_FILE="${JOB_HOME}/http_api_to_doris.conf"

DATA_FILE="${JOB_HOME}/data/access_event.jsonl"

LOG_DIR="${JOB_HOME}/logs"

SEATUNNEL_BIN="/opt/seatunnel/bin/seatunnel.sh"

mkdir -p "${LOG_DIR}"

LOG_FILE="${LOG_DIR}/run_$(date +%Y%m%d_%H%M%S).log"

exec > >(tee -a "${LOG_FILE}") 2>&1

echo "=================================================="
echo "iPaaS API -> SeaTunnel -> Doris"
echo "任务开始：$(date '+%Y-%m-%d %H:%M:%S')"
echo "执行用户：$(whoami)"
echo "=================================================="


# =========================================================
# 检查执行环境
# =========================================================

if [ "$(whoami)" != "dolphinscheduler" ]; then
    echo "ERROR: 请使用 dolphinscheduler 用户执行"
    exit 1
fi

if [ ! -f "${PYTHON_SCRIPT}" ]; then
    echo "ERROR: Python 脚本不存在"
    exit 1
fi

if [ ! -f "${CONFIG_FILE}" ]; then
    echo "ERROR: SeaTunnel 配置文件不存在"
    exit 1
fi

if [ ! -x "${SEATUNNEL_BIN}" ]; then
    echo "ERROR: SeaTunnel 启动程序不存在或不可执行"
    exit 1
fi


# =========================================================
# 防止重复执行
# =========================================================

exec 9>"${JOB_HOME}/run.lock"

if ! flock -n 9; then
    echo "ERROR: 当前任务已经在执行，拒绝重复启动"
    exit 1
fi


# =========================================================
# 第一步：调用 API 并生成 JSONL
# =========================================================

echo
echo "========== STEP 1: FETCH API =========="

python3 "${PYTHON_SCRIPT}"

if [ ! -s "${DATA_FILE}" ]; then
    echo "ERROR: JSONL 文件不存在或为空"
    exit 1
fi

echo "JSONL 文件生成成功"

echo "文件大小：$(du -h "${DATA_FILE}" | awk '{print $1}')"

echo "记录数量：$(wc -l < "${DATA_FILE}")"


# =========================================================
# 第二步：SeaTunnel Local 同步 Doris
# =========================================================

echo
echo "========== STEP 2: SEATUNNEL =========="

set +e

"${SEATUNNEL_BIN}" \
    --config "${CONFIG_FILE}" \
    -m local

SEATUNNEL_RC=$?

set -e

if [ "${SEATUNNEL_RC}" -ne 0 ]; then
    echo "ERROR: SeaTunnel 执行失败，返回码：${SEATUNNEL_RC}"
    exit "${SEATUNNEL_RC}"
fi


# =========================================================
# 完成
# =========================================================

echo
echo "=================================================="
echo "任务执行成功"
echo "结束时间：$(date '+%Y-%m-%d %H:%M:%S')"
echo "日志文件：${LOG_FILE}"
echo "=================================================="

exit 0
```

## 8.3 设置权限

```bash
chown dolphinscheduler:dolphinscheduler \
  /opt/seatunnel/jobs/http_api_to_doris/run.sh

chmod 750 \
  /opt/seatunnel/jobs/http_api_to_doris/run.sh
```

## 8.4 关于日志和任务锁

日志文件保存在：

```text
/opt/seatunnel/jobs/http_api_to_doris/logs/
```

任务锁文件：

```text
/opt/seatunnel/jobs/http_api_to_doris/run.lock
```

任务运行期间通过 `flock` 防止同一案例被重复并发执行。

---

# 9. 单机完整测试

在接入 DolphinScheduler 之前，先以实际调度用户执行完整链路。

## 9.1 切换用户

```bash
su - dolphinscheduler
```

## 9.2 执行任务

```bash
bash /opt/seatunnel/jobs/http_api_to_doris/run.sh
```

## 9.3 预期执行过程

```text
==================================================
iPaaS API -> SeaTunnel -> Doris
任务开始
==================================================

========== STEP 1: FETCH API ==========

API 获取记录数量：200
JSONL 写入记录数量：200
JSONL 文件写入成功

========== STEP 2: SEATUNNEL ==========

SeaTunnel 启动
LocalFile Source 读取数据
Doris Sink 写入数据

==================================================
任务执行成功
==================================================
```

具体日志以实际版本输出为准。

## 9.4 检查退出状态

```bash
echo $?
```

返回：

```text
0
```

表示 Shell 脚本执行成功。

但最终还需要检查 Doris 数据，不能仅凭 Shell 返回码判断数据完整性。

---

# 10. DolphinScheduler 工作流配置

## 10.1 工作流设计

本案例只需要一个 Shell Task。

工作流名称建议：

```text
WF_IPAAS_HTTP_TO_DORIS
```

节点名称：

```text
SHELL_SEATUNNEL_HTTP_TO_DORIS
```

工作流结构：

```text
START
  |
  v
SHELL_SEATUNNEL_HTTP_TO_DORIS
  |
  v
END
```

## 10.2 创建工作流

进入 DolphinScheduler：

```text
http://dsp.keentech-xm.com:12345/dolphinscheduler/ui/home
```

进入项目空间，创建工作流定义。

建议参数：

| 配置项 | 内容 |
|---|---|
| 工作流名称 | WF_IPAAS_HTTP_TO_DORIS |
| 工作流说明 | iPaaS 门禁事件 API 同步 Doris |
| 执行策略 | 默认 |
| 运行用户 | dolphinscheduler 对应的 DolphinScheduler 租户 |

## 10.3 创建 Shell Task

拖入一个 Shell 节点。

节点名称：

```text
SHELL_SEATUNNEL_HTTP_TO_DORIS
```

Shell 脚本内容：

```bash
#!/bin/bash

bash /opt/seatunnel/jobs/http_api_to_doris/run.sh

exit $?
```

不需要配置 API 返回参数。

不需要配置：

```text
${HTTP_POST_API.response}
```

也不需要在 DolphinScheduler 中定义大 JSON 变量。

## 10.4 Shell Task 参数

本案例无需自定义 IN 参数和 OUT 参数。

| 参数 | 是否需要 |
|---|---|
| API URL | 不需要 |
| API Response | 不需要 |
| JSON 字符串 | 不需要 |
| JSONL 路径 | 已在 Shell 脚本配置 |
| SeaTunnel 配置路径 | 已在 Shell 脚本配置 |
| Doris 连接信息 | 已在 SeaTunnel 配置文件配置 |

## 10.5 保存并上线

操作顺序：

1. 保存工作流定义。
2. 配置 START。
3. 配置 Shell Task。
4. 配置 END。
5. 建立节点依赖关系。
6. 保存工作流。
7. 上线工作流。
8. 执行一次手动测试。

---

# 11. DolphinScheduler 租户及执行权限

## 11.1 执行用户

Linux 执行用户：

```text
dolphinscheduler
```

需要确保该用户可以：

- 执行 Python。
- 访问 iPaaS API。
- 读取 SeaTunnel 安装目录。
- 读取 SeaTunnel 配置文件。
- 写入项目 data 目录。
- 写入 logs 目录。
- 创建和使用 run.lock。

## 11.2 检查权限

```bash
id dolphinscheduler
```

```bash
ls -ld /opt/seatunnel
```

```bash
ls -ld /opt/seatunnel/jobs/http_api_to_doris
```

```bash
ls -l /opt/seatunnel/jobs/http_api_to_doris
```

## 11.3 DolphinScheduler 租户

建议为数据同步任务建立专用租户，例如：

```text
etl
```

但需要注意：

DolphinScheduler 租户名称和 Linux 实际执行用户需要正确映射。

如果当前工作流配置使用 `dolphinscheduler` 租户，则应确保其映射的 Linux 用户就是实际具有目录访问权限的 `dolphinscheduler` 用户。

不要只创建租户名称而忽略 Linux 用户映射。

---

# 12. Doris 数据验证

任务执行成功后，连接 Doris。

## 12.1 检查数据总量

```sql
SELECT COUNT(*) AS total_count
FROM demo_dw.dwd_access_event;
```

## 12.2 检查最新事件

```sql
SELECT
    event_id,
    event_name,
    event_time,
    person_name,
    org_name,
    door_name
FROM demo_dw.dwd_access_event
ORDER BY event_time DESC
LIMIT 20;
```

## 12.3 检查组织路径长度

```sql
SELECT
    event_id,
    org_name,
    LENGTH(org_name) AS org_name_bytes
FROM demo_dw.dwd_access_event
ORDER BY org_name_bytes DESC
LIMIT 20;
```

## 12.4 检查重复事件

由于目标表使用 Unique Key(event_id)，可以检查事件主键是否为空：

```sql
SELECT COUNT(*) AS null_event_id_count
FROM demo_dw.dwd_access_event
WHERE event_id IS NULL;
```

## 12.5 检查数据时间范围

```sql
SELECT
    MIN(event_time) AS min_event_time,
    MAX(event_time) AS max_event_time,
    COUNT(*) AS total_count
FROM demo_dw.dwd_access_event;
```

---

# 13. 常见问题处理

## 13.1 DolphinScheduler 参数无法传递大 JSON

现象：

```text
${HTTP_POST_API.response}
```

在下游 Shell Task 中没有被正确替换，或者响应内容受到参数长度限制。

原因：

不适合通过 DolphinScheduler 节点参数传递大量 API JSON。

处理：

本案例改为 Shell 直接执行 Python：

```text
DolphinScheduler
    |
    v
Shell Task
    |
    v
run.sh
    |
    v
fetch_api.py
```

不再使用 HTTP Task 的 Response 参数传递 JSON。

## 13.2 API 返回双层 JSON

现象：

```json
{
  "success": true,
  "body": "{\"code\":0,\"msg\":\"success\"}"
}
```

原因：

外层 `body` 是 JSON 字符串。

处理：

Python 分两步解析：

```python
outer = json.loads(raw.decode("utf-8"))

body = outer.get("body")

business_data = (
    json.loads(body)
    if isinstance(body, str)
    else body
)
```

## 13.3 Doris DATA_QUALITY_ERROR

现象：

```text
DATA_QUALITY_ERROR
Encountered unqualified data, stop processing.
```

处理：

首先查看 Doris 返回的错误日志地址：

```text
http://DORIS_BE_IP:8040/api/_load_error_log?file=...
```

根据错误详情判断：

- 字段长度不足。
- 字段类型不匹配。
- 时间格式不正确。
- 必填字段为空。
- 数据格式不符合目标表定义。

不要直接提高 `max_filter_ratio` 来掩盖数据错误。

## 13.4 org_name 字段长度超限

本次实际错误：

```text
column_name[org_name]
schema length: 256
actual length: 268
```

原因：

Doris 原字段为：

```sql
org_name VARCHAR(256)
```

实际组织路径长度为 268 字节。

处理：

```sql
ALTER TABLE demo_dw.dwd_access_event
MODIFY COLUMN org_name VARCHAR(1024);
```

验证：

```sql
DESC demo_dw.dwd_access_event;
```

确认：

```text
org_name VARCHAR(1024)
```

然后重新执行 DolphinScheduler 工作流。

## 13.5 中文乱码或出现问号

检查 Linux 环境：

```bash
env | grep -E '^(LANG|LANGUAGE|LC_)'
```

```bash
locale
```

当前已检查到：

```text
LANG=en_US.UTF-8
LC_CTYPE=en_US.UTF-8
```

该环境支持 UTF-8，不需要为了中文数据强制修改为中文 locale。

检查 JSONL：

```bash
python3 - <<'PY'
import json

path = "/opt/seatunnel/jobs/http_api_to_doris/data/access_event.jsonl"

with open(path, "r", encoding="utf-8") as f:
    row = json.loads(f.readline())

for key in ["event_name", "org_name", "door_name"]:
    print(key, "=", repr(row.get(key)))
PY
```

如果 Python 输出已经是：

```text
'??????'
```

说明文件内容本身已经是问号，而不是终端显示问题。

如果出现：

```text
廈門新凱複材�
```

其中 `�` 是 Unicode 替换字符，需要进一步检查 API 原始响应字节、响应编码及上游数据。

注意：

扩大 Doris 字段长度不能修复字符编码问题。

---

# 14. 运行日志与运维

## 14.1 日志目录

```text
/opt/seatunnel/jobs/http_api_to_doris/logs/
```

查看最近日志：

```bash
ls -ltr /opt/seatunnel/jobs/http_api_to_doris/logs/
```

查看最新日志：

```bash
LATEST_LOG=$(ls -t /opt/seatunnel/jobs/http_api_to_doris/logs/*.log | head -1)

tail -100 "$LATEST_LOG"
```

## 14.2 手动执行

```bash
su - dolphinscheduler

bash /opt/seatunnel/jobs/http_api_to_doris/run.sh
```

## 14.3 检查 SeaTunnel 进程

```bash
jps -l
```

SeaTunnel Local 是任务进程，不是需要长期启动的独立服务。

任务结束后，SeaTunnel 进程正常退出。

## 14.4 数据文件管理

当前案例使用固定文件：

```text
data/access_event.jsonl
```

每次 Python 执行成功后，使用临时文件写入，再通过 `os.replace()` 替换正式文件。

这样可以避免 API 获取过程中生成半成品 JSONL。

正式环境如需保留每次 API 原始快照，应另行增加按日期归档策略，并制定保留期限。

---

# 15. 本案例端到端执行流程

```text
START
  |
  v
DolphinScheduler 工作流启动
  |
  v
SHELL_SEATUNNEL_HTTP_TO_DORIS
  |
  v
run.sh
  |
  v
检查执行用户、目录和配置
  |
  v
获取任务锁
  |
  v
fetch_api.py
  |
  v
HTTP POST 调用 iPaaS API
  |
  v
解析外层 JSON
  |
  v
解析内层 JSON
  |
  v
检查 success / code
  |
  v
提取 data.list
  |
  v
字段映射、时间处理
  |
  v
生成 access_event.jsonl
  |
  v
检查 JSONL 文件
  |
  v
启动 SeaTunnel Local
  |
  v
LocalFile Source
  |
  v
Doris Sink
  |
  v
Stream Load 写入 Doris
  |
  v
任务返回执行状态
  |
  v
DolphinScheduler 记录任务结果
  |
  v
END
```

---

# 16. DEMO 验收清单

## 16.1 环境准备

- [ ] Rocky Linux 9.9 环境正常。
- [ ] DolphinScheduler 3.4.3 正常运行。
- [ ] SeaTunnel 3.1.0 安装完成。
- [ ] SeaTunnel Local 模式可执行。
- [ ] Python 3 可正常执行。
- [ ] dolphinscheduler 用户具备执行权限。

## 16.2 API 数据获取

- [ ] iPaaS API 网络连通。
- [ ] POST 请求成功。
- [ ] 外层 JSON 解析成功。
- [ ] 内层 JSON 解析成功。
- [ ] 业务 code 检查成功。
- [ ] data.list 数据提取成功。
- [ ] JSONL 文件生成成功。
- [ ] 中文编码检查通过。

## 16.3 SeaTunnel 数据同步

- [ ] LocalFile Source 读取成功。
- [ ] Schema 与 JSONL 字段匹配。
- [ ] 时间字段转换成功。
- [ ] Doris Sink 连接成功。
- [ ] Stream Load 执行成功。
- [ ] Doris 没有 DATA_QUALITY_ERROR。

## 16.4 DolphinScheduler 调度

- [ ] 工作流创建完成。
- [ ] Shell Task 配置完成。
- [ ] 工作流上线成功。
- [ ] 手动执行成功。
- [ ] 任务日志可查看。
- [ ] 失败状态能正确返回。
- [ ] 可以配置定时调度。

## 16.5 Doris 数据验证

- [ ] 目标数据库存在。
- [ ] 目标表存在。
- [ ] 数据成功写入。
- [ ] 数据量符合预期。
- [ ] 事件主键正常。
- [ ] 时间字段正常。
- [ ] 组织路径完整。
- [ ] 中文内容正常。

---

# 17. 后续生产化改进方向

当前 DEMO 使用 API 全量返回、JSONL 文件中转和 SeaTunnel Local 模式，适合验证接口集成及调度链路。

后续正式生产化时，建议逐步考虑：

1. **增量同步**：根据 API 支持情况增加时间窗口或游标参数，避免每次全量拉取。
2. **分页处理**：当前接口测试返回 200 条，正式运行前确认分页规则及总记录数处理方式。
3. **幂等控制**：利用事件 ID 和 Doris Unique Key 处理重复数据。
4. **数据质量校验**：记录 API 返回数量、JSONL 记录数量、Doris 写入数量。
5. **异常补偿**：API 获取失败、文件生成失败、Doris 写入失败时明确处理策略。
6. **日志归档**：增加日志保留周期和历史执行记录。
7. **安全管理**：API 凭据和 Doris 密码不应长期明文写在普通配置文件中，正式环境应采用统一凭据管理。
8. **监控告警**：将 DolphinScheduler 任务失败、API 异常和 Doris 写入异常纳入告警。

---

# 18. 最终架构总结

本 DEMO 形成了一个可复用的数据同步模式：

| 层次 | 组件 | 职责 |
|---|---|---|
| 数据接口层 | 企业 iPaaS API | 提供业务数据 |
| 数据预处理层 | Python | API 请求、JSON 解包、字段映射 |
| 数据交换层 | JSONL | 保存标准化中间数据 |
| 数据同步层 | SeaTunnel | 文件读取、数据解析、Doris 写入 |
| 数据存储层 | Doris | 数据仓库存储 |
| 任务调度层 | DolphinScheduler | 工作流、定时调度、执行监控 |

**最终执行入口：**

```bash
bash /opt/seatunnel/jobs/http_api_to_doris/run.sh
```

**DolphinScheduler 只需要执行上述入口，不需要直接处理 API JSON。**

本案例可以作为后续其他企业系统 API 数据同步的基础模板，例如 OA、HR、MES、APS、IoT、海康平台及其他 iPaaS API 数据接入 Doris。
