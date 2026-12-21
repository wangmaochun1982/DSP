文件名：DolphinScheduler_3.4.3_功能验证_DEMO.md

环境约定：
- 系统：Rocky Linux 9.9
- 主机：dw-etl01
- DolphinScheduler：3.4.3
- 软件目录：/opt/dolphinscheduler-dist
- 运行账号：dolphinscheduler
- DEMO 工作目录：/data/dolphinscheduler/demo
- /opt/dolphinscheduler：暂时保留，不移动现有安装文件。
- /data/dolphinscheduler：用于后续持久化数据规划。


# DolphinScheduler 3.4.3 数据调度平台功能验证 DEMO

## 1. DEMO 目标

通过一个简单的订单数据处理案例，验证 DolphinScheduler 的基础调度功能。

本次主要验证：

| 序号 | 功能 | 验证内容 |
|---|---|---|
| 1 | 项目管理 | 创建调度项目 |
| 2 | 工作流管理 | 创建工作流 |
| 3 | Shell 任务 | 执行 Linux Shell 脚本 |
| 4 | 任务依赖 | 验证多个任务的执行顺序 |
| 5 | 参数传递 | 验证任务参数 |
| 6 | 日志管理 | 查看任务执行日志 |
| 7 | 失败处理 | 验证失败及重试 |
| 8 | 定时调度 | 验证周期性任务 |
| 9 | 执行记录 | 查看工作流历史实例 |

本次不连接生产数据库，不涉及生产数据。

## 2. 当前服务器环境

| 项目 | 配置 |
|---|---|
| 主机 | dw-etl01 |
| 操作系统 | Rocky Linux 9.9 |
| DolphinScheduler | 3.4.3 |
| 安装目录 | /opt/dolphinscheduler-dist |
| 管理目录 | /opt/dolphinscheduler |
| 数据目录 | /data/dolphinscheduler |
| 运行账号 | dolphinscheduler |
| 任务类型 | Shell |

说明：

1. 不修改当前 DolphinScheduler 安装目录。
2. 不移动已经运行的服务文件。
3. 不修改当前 Java 环境。
4. DEMO 数据和脚本独立存放在 `/data/dolphinscheduler/demo`。
5. 本案例不要求额外安装数据库驱动。

## 3. DEMO 业务场景

模拟 ERP 系统订单数据处理。

假设每天从 ERP 导出订单 CSV 文件，调度平台自动完成数据生成、检查、统计和归档。

工作流：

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
      统计订单数据
        |
        v
  04_archive_data
      归档处理结果
        |
        v
       结束
```

## 4. 创建 DEMO 目录

使用 root 执行：

```bash
mkdir -p /data/dolphinscheduler/demo/{scripts,data,archive,logs}

chown -R dolphinscheduler:dolphinscheduler /data/dolphinscheduler

chmod -R 755 /data/dolphinscheduler/demo
```

目录结构：

```text
/data/dolphinscheduler/
└── demo/
    ├── scripts/
    │   ├── generate_data.sh
    │   ├── check_data.sh
    │   ├── analyze_data.sh
    │   └── archive_data.sh
    ├── data/
    ├── archive/
    └── logs/
```

## 5. 创建 Shell 脚本

切换运行用户：

```bash
su - dolphinscheduler
```

### 5.1 生成订单数据

创建：

`/data/dolphinscheduler/demo/scripts/generate_data.sh`

```bash
#!/bin/bash
set -e

BASE_DIR="/data/dolphinscheduler/demo"
DATA_FILE="${BASE_DIR}/data/orders.csv"

mkdir -p "${BASE_DIR}/data"

cat > "${DATA_FILE}" <<EOF
order_id,product,quantity,amount
ORD001,Helmet,10,5000
ORD002,Tennis_Racket,3,6000
ORD003,CarbonFiber,5,15000
ORD004,Helmet,20,10000
ORD005,Tennis_Racket,2,4000
EOF

echo "================================"
echo "订单数据生成完成"
echo "文件：${DATA_FILE}"
echo "================================"

cat "${DATA_FILE}"
```

### 5.2 检查订单数据

创建：

`/data/dolphinscheduler/demo/scripts/check_data.sh`

```bash
#!/bin/bash
set -e

DATA_FILE="/data/dolphinscheduler/demo/data/orders.csv"

echo "开始检查订单数据"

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

创建：

`/data/dolphinscheduler/demo/scripts/analyze_data.sh`

```bash
#!/bin/bash
set -e

BASE_DIR="/data/dolphinscheduler/demo"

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

创建：

`/data/dolphinscheduler/demo/scripts/archive_data.sh`

```bash
#!/bin/bash
set -e

BASE_DIR="/data/dolphinscheduler/demo"

ARCHIVE_DIR="${BASE_DIR}/archive/$(date +%Y%m%d_%H%M%S)"

mkdir -p "${ARCHIVE_DIR}"

cp "${BASE_DIR}/data/orders.csv" "${ARCHIVE_DIR}/"

cp "${BASE_DIR}/data/summary.txt" "${ARCHIVE_DIR}/"

echo "数据归档完成"
echo "归档目录：${ARCHIVE_DIR}"

ls -lh "${ARCHIVE_DIR}"
```

## 6. 设置脚本权限

使用 dolphinscheduler 用户执行：

```bash
chmod +x /data/dolphinscheduler/demo/scripts/*.sh

ls -lh /data/dolphinscheduler/demo/scripts/
```

## 7. 手动测试 Shell 脚本

在 Linux 终端执行：

```bash
cd /data/dolphinscheduler/demo/scripts

./generate_data.sh

./check_data.sh

./analyze_data.sh

./archive_data.sh
```

检查统计结果：

```bash
cat /data/dolphinscheduler/demo/data/summary.txt
```

预期结果：

```text
订单笔数：5
商品总数量：40
订单总金额：40000.00
```

确认 Linux 手动执行成功，再进入 DolphinScheduler Web 平台配置工作流。

## 8. DolphinScheduler 创建项目

登录 DolphinScheduler Web 管理页面。

创建项目：

```text
项目名称：DATA_DEMO

项目描述：
DolphinScheduler 数据调度功能验证
```

## 9. 创建工作流

创建工作流定义：

```text
工作流名称：订单数据处理_DEMO

工作流描述：
模拟 ERP 订单数据生成、检查、统计及归档
```

### 9.1 添加任务一：生成订单数据

```text
任务名称：01_generate_data

任务类型：Shell
```

Shell 内容：

```bash
bash /data/dolphinscheduler/demo/scripts/generate_data.sh
```

### 9.2 添加任务二：检查订单数据

```text
任务名称：02_check_data

任务类型：Shell
```

Shell 内容：

```bash
bash /data/dolphinscheduler/demo/scripts/check_data.sh
```

### 9.3 添加任务三：统计订单数据

```text
任务名称：03_analyze_data

任务类型：Shell
```

Shell 内容：

```bash
bash /data/dolphinscheduler/demo/scripts/analyze_data.sh
```

### 9.4 添加任务四：归档处理结果

```text
任务名称：04_archive_data

任务类型：Shell
```

Shell 内容：

```bash
bash /data/dolphinscheduler/demo/scripts/archive_data.sh
```

### 9.5 设置任务依赖

按以下顺序连接：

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

保存工作流定义。

## 10. 工作流运行验证

在工作流定义页面执行：

1. 保存工作流。
2. 上线工作流。
3. 点击运行。
4. 选择正常运行。
5. 提交执行。

预期结果：

| 任务 | 预期状态 |
|---|---|
| 01_generate_data | 成功 |
| 02_check_data | 成功 |
| 03_analyze_data | 成功 |
| 04_archive_data | 成功 |
| 工作流 | 成功 |

## 11. 查看运行日志

进入 DolphinScheduler 工作流实例页面。

查看：

- 工作流执行状态。
- 每个任务的执行状态。
- 任务开始时间。
- 任务结束时间。
- 任务运行日志。
- 任务执行耗时。

重点确认每个 Shell 任务的输出日志是否正确。

## 12. 验证失败及重试

为了测试失败处理，可以临时备份检查脚本：

```bash
cp /data/dolphinscheduler/demo/scripts/check_data.sh \
/data/dolphinscheduler/demo/scripts/check_data.sh.bak
```

临时修改检查脚本：

```bash
cat > /data/dolphinscheduler/demo/scripts/check_data.sh <<'EOF'
#!/bin/bash

echo "模拟任务执行失败"

exit 1
EOF

chmod +x /data/dolphinscheduler/demo/scripts/check_data.sh
```

重新运行工作流。

预期：

1. 生成订单数据成功。
2. 检查订单数据失败。
3. 统计及归档任务不执行。
4. 工作流显示失败。
5. 能够在日志中看到失败原因。

恢复原始脚本：

```bash
mv /data/dolphinscheduler/demo/scripts/check_data.sh.bak \
/data/dolphinscheduler/demo/scripts/check_data.sh
```

然后在任务节点的重试配置中设置：

```text
失败重试次数：2
失败重试间隔：1 分钟
```

再次测试任务失败后的自动重试行为。

## 13. 验证定时调度

手动运行验证成功后，再创建定时调度。

建议测试配置：

```text
调度名称：订单数据处理_DEMO

调度周期：每天

执行时间：09:00
```

验证：

1. 创建调度。
2. 配置调度起止时间。
3. 保存调度。
4. 上线调度。
5. 查看调度列表。
6. 检查是否按计划生成工作流实例。
7. 查看任务执行日志。

测试完成后暂停或下线调度。

## 14. DEMO 功能验收清单

| 序号 | 验证项目 | 验收标准 | 结果 |
|---|---|---|---|
| 1 | 项目管理 | 能创建项目 | 待验证 |
| 2 | 工作流管理 | 能创建工作流 | 待验证 |
| 3 | Shell 任务 | 能正常执行脚本 | 待验证 |
| 4 | 任务依赖 | 能按顺序执行 | 待验证 |
| 5 | 数据处理 | 能生成及统计 CSV | 待验证 |
| 6 | 日志管理 | 能查看任务日志 | 待验证 |
| 7 | 失败处理 | 能识别任务失败 | 待验证 |
| 8 | 任务重试 | 能按配置自动重试 | 待验证 |
| 9 | 定时调度 | 能按周期自动执行 | 待验证 |
| 10 | 执行记录 | 能查询历史实例 | 待验证 |

## 15. 后续数据平台集成规划

完成 DolphinScheduler 基础功能验证后，继续验证 SeaTunnel 和 Doris 的数据集成能力。

建议分阶段实施：

| 阶段 | 验证内容 | 组件 |
|---|---|---|
| 第一阶段 | Shell 工作流调度 | DolphinScheduler |
| 第二阶段 | PostgreSQL 数据抽取 | DolphinScheduler + PostgreSQL |
| 第三阶段 | MySQL 数据抽取 | DolphinScheduler + MySQL |
| 第四阶段 | 数据同步 | SeaTunnel |
| 第五阶段 | 数据写入数仓 | SeaTunnel + Doris |
| 第六阶段 | 多任务依赖调度 | DolphinScheduler |
| 第七阶段 | 数仓 ETL 流程 | DolphinScheduler + SeaTunnel + Doris |
| 第八阶段 | BI 数据分析 | Doris + FineReport |

最终架构：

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
    任务调度
        |
        v
   FineReport
    数据分析
```

## 16. 本阶段完成标准

完成以下项目，即可认为 DolphinScheduler 基础功能验证通过：

- [ ] Web 管理平台正常访问。
- [ ] 能够创建项目。
- [ ] 能够创建工作流。
- [ ] 能够创建 Shell 任务。
- [ ] 能够配置任务依赖。
- [ ] 能够成功执行完整工作流。
- [ ] 能够查看任务运行日志。
- [ ] 能够验证失败处理。
- [ ] 能够验证自动重试。
- [ ] 能够创建定时调度。
- [ ] 能够查询历史执行记录。

**本阶段重点：验证 DolphinScheduler 的任务编排和调度管理能力。**

完成后，下一阶段进入 PostgreSQL → Doris 数据同步 DEMO。
