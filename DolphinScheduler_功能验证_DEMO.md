# DolphinScheduler 3.4.3 数据调度平台功能验证 DEMO

## 1. 验证目标

通过一个简单的数据处理工作流，验证 DolphinScheduler 平台的基本功能。

本次 DEMO 不连接生产业务系统，不修改现有业务数据。

验证以下功能：

| 序号 | 验证项目 | 验证内容 |
|---|---|---|
| 1 | 项目管理 | 创建项目 |
| 2 | 工作流定义 | 创建工作流及任务节点 |
| 3 | Shell 任务 | 执行 Linux Shell 脚本 |
| 4 | 任务依赖 | 验证任务先后执行关系 |
| 5 | 参数传递 | 验证工作流参数 |
| 6 | 日志管理 | 查看任务执行日志 |
| 7 | 失败处理 | 验证任务失败及重试 |
| 8 | 定时调度 | 验证定时任务 |
| 9 | 执行记录 | 查看工作流执行历史 |

## 2. 当前环境

| 项目 | 配置 |
|---|---|
| 操作系统 | Rocky Linux 9.9 |
| 主机 | dw-etl01 |
| DolphinScheduler | 3.4.3 |
| 安装目录 | /opt/dolphinscheduler-dist |
| 运行账号 | dolphinscheduler |
| Java | 沿用当前已部署的 Java 环境 |
| 任务类型 | Shell |
| DEMO 目录 | /opt/dolphinscheduler-demo |

## 3. DEMO 业务场景

模拟一个简单的生产订单数据处理流程。

假设每天从 ERP 系统导出一份订单 CSV 文件，经过数据检查、统计后，生成处理结果。

工作流设计：

```text
       开始
        |
        v
  01_generate_data
     生成订单数据
        |
        v
   02_check_data
     检查订单数据
        |
        v
  03_analyze_data
     统计订单数量及金额
        |
        v
  04_archive_data
     归档处理结果
        |
        v
       结束
```

## 4. 创建 DEMO 目录

使用 root 用户执行：

```bash
mkdir -p /opt/dolphinscheduler-demo/{scripts,data,archive,logs}

chown -R dolphinscheduler:dolphinscheduler /opt/dolphinscheduler-demo

chmod -R 755 /opt/dolphinscheduler-demo
```

目录结构：

```text
/opt/dolphinscheduler-demo/
├── scripts/
│   ├── generate_data.sh
│   ├── check_data.sh
│   ├── analyze_data.sh
│   └── archive_data.sh
├── data/
├── archive/
└── logs/
```

## 5. 编写 Shell 脚本

以下操作切换到 dolphinscheduler 用户执行。

```bash
su - dolphinscheduler
```

### 5.1 生成订单数据

创建脚本：

`/opt/dolphinscheduler-demo/scripts/generate_data.sh`

```bash
#!/bin/bash
set -e

BASE_DIR="/opt/dolphinscheduler-demo"
DATA_FILE="${BASE_DIR}/data/orders.csv"

mkdir -p "${BASE_DIR}/data"

echo "order_id,product,quantity,amount" > "${DATA_FILE}"

echo "ORD001,Helmet,10,5000" >> "${DATA_FILE}"
echo "ORD002,Tennis,Racket,3,6000" >> "${DATA_FILE}"
echo "ORD003,CarbonFiber,5,15000" >> "${DATA_FILE}"
echo "ORD004,Helmet,20,10000" >> "${DATA_FILE}"
echo "ORD005,Tennis,Racket,2,4000" >> "${DATA_FILE}"

echo "================================"
echo "订单数据生成完成"
echo "文件：${DATA_FILE}"
echo "================================"

cat "${DATA_FILE}"
```

注意：以上第二条记录的 CSV 字段数量不正确，应使用下面这条修正后的记录替换：

```bash
echo "ORD002,Tennis Racket,3,6000" >> "${DATA_FILE}"
```

最终 CSV 共包含 5 笔订单。

### 5.2 检查订单数据

创建脚本：

`/opt/dolphinscheduler-demo/scripts/check_data.sh`

```bash
#!/bin/bash
set -e

DATA_FILE="/opt/dolphinscheduler-demo/data/orders.csv"

echo "开始检查订单数据..."

if [ ! -f "${DATA_FILE}" ]; then
    echo "ERROR: 数据文件不存在"
    exit 1
fi

HEADER=$(head -n 1 "${DATA_FILE}")

if [ "${HEADER}" != "order_id,product,quantity,amount" ]; then
    echo "ERROR: CSV 表头不正确"
    exit 1
fi

TOTAL=$(tail -n +2 "${DATA_FILE}" | wc -l)

if [ "${TOTAL}" -eq 0 ]; then
    echo "ERROR: 没有订单数据"
    exit 1
fi

echo "数据检查成功"
echo "订单笔数：${TOTAL}"
```

### 5.3 统计订单数据

创建脚本：

`/opt/dolphinscheduler-demo/scripts/analyze_data.sh`

```bash
#!/bin/bash
set -e

BASE_DIR="/opt/dolphinscheduler-demo"
DATA_FILE="${BASE_DIR}/data/orders.csv"
RESULT_FILE="${BASE_DIR}/data/summary.txt"

if [ ! -f "${DATA_FILE}" ]; then
    echo "ERROR: 找不到订单文件"
    exit 1
fi

TOTAL=$(tail -n +2 "${DATA_FILE}" | wc -l)

AMOUNT=$(awk -F',' 'NR>1 {sum += $4} END {printf "%.2f", sum}' "${DATA_FILE}")

QUANTITY=$(awk -F',' 'NR>1 {sum += $3} END {print sum+0}' "${DATA_FILE}")

cat > "${RESULT_FILE}" <<EOF
================================
订单数据统计结果
================================
统计时间：$(date '+%Y-%m-%d %H:%M:%S')
订单笔数：${TOTAL}
商品总数量：${QUANTITY}
订单总金额：${AMOUNT}
================================
EOF

cat "${RESULT_FILE}"
```

### 5.4 归档处理结果

创建脚本：

`/opt/dolphinscheduler-demo/scripts/archive_data.sh`

```bash
#!/bin/bash
set -e

BASE_DIR="/opt/dolphinscheduler-demo"

ARCHIVE_DIR="${BASE_DIR}/archive/$(date +%Y%m%d_%H%M%S)"

mkdir -p "${ARCHIVE_DIR}"

cp "${BASE_DIR}/data/orders.csv" "${ARCHIVE_DIR}/"

cp "${BASE_DIR}/data/summary.txt" "${ARCHIVE_DIR}/"

echo "数据归档完成"
echo "归档目录：${ARCHIVE_DIR}"

ls -lh "${ARCHIVE_DIR}"
```

### 5.5 设置脚本权限

```bash
chmod +x /opt/dolphinscheduler-demo/scripts/*.sh
```

### 5.6 手动测试脚本

在 Linux 终端执行：

```bash
cd /opt/dolphinscheduler-demo/scripts

./generate_data.sh

./check_data.sh

./analyze_data.sh

./archive_data.sh
```

确认所有脚本均正常执行后，再进入 DolphinScheduler 创建工作流。

## 6. DolphinScheduler 平台配置

### 6.1 登录平台

打开 DolphinScheduler Web 页面，使用已配置的管理员账号登录。

### 6.2 创建项目

创建项目：

```text
项目名称：DATA_DEMO
项目描述：DolphinScheduler 数据调度功能验证
```

### 6.3 创建工作流

创建工作流定义：

```text
工作流名称：订单数据处理 DEMO
工作流描述：模拟 ERP 订单数据生成、检查、统计和归档
```

### 6.4 添加任务节点

创建以下 4 个 Shell 任务。

**任务一：生成订单数据**

```text
任务名称：01_generate_data
任务类型：Shell
```

Shell 内容：

```bash
bash /opt/dolphinscheduler-demo/scripts/generate_data.sh
```

**任务二：检查订单数据**

```text
任务名称：02_check_data
任务类型：Shell
```

Shell 内容：

```bash
bash /opt/dolphinscheduler-demo/scripts/check_data.sh
```

**任务三：统计订单数据**

```text
任务名称：03_analyze_data
任务类型：Shell
```

Shell 内容：

```bash
bash /opt/dolphinscheduler-demo/scripts/analyze_data.sh
```

**任务四：归档处理结果**

```text
任务名称：04_archive_data
任务类型：Shell
```

Shell 内容：

```bash
bash /opt/dolphinscheduler-demo/scripts/archive_data.sh
```

### 6.5 设置任务依赖

按照以下顺序连接任务：

```text
01_generate_data
       |
       v
02_check_data
       |
       v
03_analyze_data
       |
       v
04_archive_data
```

保存并上线工作流定义。

## 7. 手动运行验证

在工作流列表中找到订单数据处理 DEMO。

执行：

```text
操作：运行
运行方式：正常运行
```

观察工作流运行状态。

预期结果：

| 任务 | 预期状态 |
|---|---|
| 01_generate_data | 成功 |
| 02_check_data | 成功 |
| 03_analyze_data | 成功 |
| 04_archive_data | 成功 |
| 整个工作流 | 成功 |

## 8. 验证数据处理结果

在 Linux 终端执行：

```bash
cat /opt/dolphinscheduler-demo/data/orders.csv

cat /opt/dolphinscheduler-demo/data/summary.txt

find /opt/dolphinscheduler-demo/archive -type f
```

预期统计结果：

| 统计项目 | 预期结果 |
|---|---:|
| 订单笔数 | 5 |
| 商品总数量 | 40 |
| 订单总金额 | 40000 |

## 9. 验证任务失败与重试

为了验证 DolphinScheduler 的失败处理机制，可以人为制造一次失败。

临时修改 `check_data.sh`：

```bash
#!/bin/bash

echo "模拟任务执行失败"

exit 1
```

重新运行工作流。

观察：

1. 检查数据任务执行失败。
2. 后续统计及归档任务不应继续执行。
3. 工作流执行状态显示失败。
4. 查看任务实例日志，确认失败原因。

然后恢复原始 `check_data.sh` 脚本。

在任务节点配置中设置：

```text
失败重试次数：2
失败重试间隔：1 分钟
```

再次测试失败重试行为。

注意：重试次数和重试间隔应在任务节点的实际配置页面设置。

## 10. 验证定时调度

手动运行验证通过后，创建定时调度。

建议测试配置：

```text
调度名称：订单数据处理 DEMO
调度周期：每天
执行时间：09:00
```

验证内容：

1. 创建调度。
2. 配置起止时间。
3. 保存调度。
4. 上线调度。
5. 查看调度列表。
6. 检查定时触发后的工作流实例。
7. 查看执行日志及最终归档结果。

测试完成后可以暂停或下线调度，避免持续产生 DEMO 数据。

## 11. DolphinScheduler 功能验收清单

| 序号 | 验证项目 | 验收标准 | 结果 |
|---|---|---|---|
| 1 | 项目管理 | 能够创建项目 | 待验证 |
| 2 | 工作流定义 | 能够创建工作流 | 待验证 |
| 3 | Shell 任务 | 能够执行 Shell 脚本 | 待验证 |
| 4 | 任务依赖 | 能够按依赖顺序执行 | 待验证 |
| 5 | 数据处理 | 能够生成及统计 CSV 数据 | 待验证 |
| 6 | 任务日志 | 能够查看任务执行日志 | 待验证 |
| 7 | 失败处理 | 能够识别失败任务 | 待验证 |
| 8 | 任务重试 | 能够按配置进行重试 | 待验证 |
| 9 | 定时调度 | 能够按照调度周期执行 | 待验证 |
| 10 | 执行记录 | 能够查看历史实例 | 待验证 |

## 12. 后续扩展方向

完成基础功能验证后，建议逐步扩展为企业数据集成与数仓调度平台。

建议实施顺序：

| 阶段 | DEMO 内容 | 涉及组件 |
|---|---|---|
| 第一阶段 | Shell 数据调度 | DolphinScheduler |
| 第二阶段 | PostgreSQL 数据抽取 | DolphinScheduler + PostgreSQL |
| 第三阶段 | MySQL 数据抽取 | DolphinScheduler + MySQL |
| 第四阶段 | SeaTunnel 数据同步 | DolphinScheduler + SeaTunnel |
| 第五阶段 | Doris 数据入仓 | SeaTunnel + Doris |
| 第六阶段 | 多任务依赖及定时调度 | DolphinScheduler |
| 第七阶段 | 数据仓库分层及 ETL | Doris + SeaTunnel + DolphinScheduler |

最终形成：

```text
ERP / OA / MES / HR
        |
        v
    SeaTunnel
   数据抽取与同步
        |
        v
      Doris
    数据仓库
        |
        v
 DolphinScheduler
   任务调度管理
        |
        v
   BI / FineReport
     数据分析
```

## 13. 本次验证完成标准

完成以下内容即可认为 DolphinScheduler 基础功能验证通过：

- [ ] 能够正常登录管理平台。
- [ ] 能够创建项目。
- [ ] 能够创建工作流。
- [ ] 能够创建并执行 Shell 任务。
- [ ] 能够配置任务依赖关系。
- [ ] 能够查看任务执行日志。
- [ ] 能够识别任务失败。
- [ ] 能够验证任务重试。
- [ ] 能够创建并上线定时调度。
- [ ] 能够查看工作流历史执行记录。

**本次 DEMO 的重点是验证 DolphinScheduler 调度能力，不是验证 SeaTunnel 或 Doris。**

完成后再进入下一阶段：PostgreSQL → Doris 数据同步 DEMO。
