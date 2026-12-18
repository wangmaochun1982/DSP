# Apache Doris 数仓测试案例

**文档名称：** Apache Doris 数仓测试案例  
**数据库名称：** `dw_test`  
**测试场景：** 制造业 MES 生产数据仓库  
**数据架构：** ODS → DWD → DWS → ADS  
**适用范围：** Doris 部署验证、数仓建模、SQL 开发、数据同步、BI 报表  
**测试数据日期：** 2026-12-17 至 2026-12-18

---

# 1. 项目目标

本案例以制造业 MES 生产数据为基础，建立一套完整的数仓测试环境，验证 Apache Doris 在企业数据仓库中的应用能力。

主要目标：

1. 验证 Doris 数据库、表结构、分区、分桶及数据存储。
2. 建立 ODS、DWD、DWS、ADS 四层数仓架构。
3. 模拟 MES 生产报工数据。
4. 实现原始数据清洗、维度关联及汇总计算。
5. 建立生产日报、车间产量、产品良率等分析查询。
6. 为后续 SeaTunnel 数据同步、DolphinScheduler 任务调度及 FineReport BI 报表提供基础。

# 2. 数仓总体架构

```text
             业务数据来源
     ┌────────┬────────┬────────┐
     │  MES   │  ERP   │  APS   │
     └────────┴────────┴────────┘
                  |
                  v
          Apache SeaTunnel
             数据抽取
                  |
                  v
    ┌───────────────────────────┐
    │          ODS              │
    │       原始数据层           │
    │                           │
    │  ods_mes_production       │
    └───────────────────────────┘
                  |
                  v
    ┌───────────────────────────┐
    │          DWD              │
    │       明细数据层           │
    │                           │
    │  dwd_production_detail    │
    └───────────────────────────┘
                  |
                  v
    ┌───────────────────────────┐
    │          DWS              │
    │       汇总数据层           │
    │                           │
    │  dws_workshop_daily       │
    └───────────────────────────┘
                  |
                  v
    ┌───────────────────────────┐
    │          ADS              │
    │       应用数据层           │
    │                           │
    │  生产日报                 │
    │  车间产量分析             │
    │  产品良率分析             │
    │  工厂生产分析             │
    └───────────────────────────┘
                  |
                  v
             FineReport
               BI报表
```

## 2.1 各层职责

| 分层 | 名称 | 主要职责 |
|---|---|---|
| ODS | 原始数据层 | 保存业务系统抽取的原始数据 |
| DWD | 明细数据层 | 数据清洗、标准化、维度关联 |
| DWS | 汇总数据层 | 按日期、车间、产品等维度汇总 |
| ADS | 应用数据层 | 面向 BI、管理驾驶舱及业务分析 |

# 3. 创建测试数据库

## 3.1 创建数据库

```sql
CREATE DATABASE IF NOT EXISTS dw_test;

USE dw_test;
```

## 3.2 测试环境规划

| 项目 | 配置 |
|---|---|
| 数据库 | dw_test |
| 存储引擎 | OLAP |
| 测试副本数 | 1 |
| 测试分桶数 | 4 |
| 数据范围 | 2026 年 12 月 |
| 存储模型 | DUPLICATE KEY |
| 分区方式 | RANGE |

说明：

- 副本数为 1 适用于单 BE 测试环境。
- 生产环境应根据 BE 节点数量及高可用要求配置副本。
- 分桶数量应结合数据量、BE 节点数量及查询并发进行规划。
- 本案例使用 DUPLICATE KEY，适合保存明细数据，但不会自动去重。

# 4. ODS 原始数据层

ODS 负责保存从 MES 等业务系统抽取的原始数据。

## 4.1 创建 MES 生产原始数据表

表名称：`ods_mes_production`

```sql
CREATE TABLE IF NOT EXISTS ods_mes_production
(
    event_id          BIGINT NOT NULL,
    production_date   DATE NOT NULL,

    work_order_no     VARCHAR(50),
    product_id        INT,
    workshop_id       INT,

    production_time   DATETIME,

    plan_qty          INT,
    good_qty          INT,
    defect_qty        INT,

    operator_id       VARCHAR(50),
    source_system     VARCHAR(30),
    create_time       DATETIME
)
ENGINE=OLAP
DUPLICATE KEY(event_id, production_date)
PARTITION BY RANGE(production_date)
(
    PARTITION p202612 VALUES
    [('2026-12-01'), ('2027-01-01'))
)
DISTRIBUTED BY HASH(event_id) BUCKETS 4
PROPERTIES
(
    "replication_num" = "1"
);
```

## 4.2 插入模拟 MES 数据

```sql
INSERT INTO ods_mes_production
(
    event_id,
    production_date,
    work_order_no,
    product_id,
    workshop_id,
    production_time,
    plan_qty,
    good_qty,
    defect_qty,
    operator_id,
    source_system,
    create_time
)
VALUES
(1001,'2026-12-17','MO202612001',101,1,'2026-12-17 08:00:00',100,95,5,'U001','MES','2026-12-17 08:30:00'),
(1002,'2026-12-17','MO202612002',101,1,'2026-12-17 09:00:00',200,190,10,'U002','MES','2026-12-17 09:30:00'),
(1003,'2026-12-17','MO202612003',102,2,'2026-12-17 10:00:00',150,145,5,'U003','MES','2026-12-17 10:30:00'),
(1004,'2026-12-17','MO202612004',103,2,'2026-12-17 11:00:00',120,110,10,'U004','MES','2026-12-17 11:30:00'),
(1005,'2026-12-18','MO202612005',101,1,'2026-12-18 08:00:00',300,290,10,'U001','MES','2026-12-18 08:30:00'),
(1006,'2026-12-18','MO202612006',102,2,'2026-12-18 09:00:00',200,195,5,'U003','MES','2026-12-18 09:30:00'),
(1007,'2026-12-18','MO202612007',103,3,'2026-12-18 10:00:00',180,170,10,'U005','MES','2026-12-18 10:30:00'),
(1008,'2026-12-18','MO202612008',104,3,'2026-12-18 11:00:00',250,240,10,'U006','MES','2026-12-18 11:30:00');
```

## 4.3 验证数据

```sql
SELECT *
FROM ods_mes_production
ORDER BY production_date,event_id;
```

统计数据：

```sql
SELECT
    production_date,
    COUNT(*) AS record_count,
    SUM(plan_qty) AS plan_qty,
    SUM(good_qty) AS good_qty,
    SUM(defect_qty) AS defect_qty
FROM ods_mes_production
GROUP BY production_date
ORDER BY production_date;
```

# 5. 建立维度表

维度表用于描述业务对象，方便后续进行多维度数据分析。

## 5.1 产品维度表

表名称：`dim_product`

```sql
CREATE TABLE dim_product
(
    product_id        INT NOT NULL,
    product_code      VARCHAR(50),
    product_name      VARCHAR(100),
    product_category  VARCHAR(50),
    product_type      VARCHAR(50)
)
ENGINE=OLAP
DUPLICATE KEY(product_id)
DISTRIBUTED BY HASH(product_id) BUCKETS 4
PROPERTIES
(
    "replication_num" = "1"
);
```

插入测试数据：

```sql
INSERT INTO dim_product VALUES
(101,'CF001','碳纤维球拍','运动器材','球拍'),
(102,'CF002','碳纤维头盔','安全防护','头盔'),
(103,'CF003','碳纤维自行车架','运动器材','车架'),
(104,'CF004','碳纤维羽毛球拍','运动器材','球拍');
```

## 5.2 车间维度表

表名称：`dim_workshop`

```sql
CREATE TABLE dim_workshop
(
    workshop_id     INT NOT NULL,
    workshop_code   VARCHAR(50),
    workshop_name   VARCHAR(100),
    factory_name    VARCHAR(100),
    country         VARCHAR(50)
)
ENGINE=OLAP
DUPLICATE KEY(workshop_id)
DISTRIBUTED BY HASH(workshop_id) BUCKETS 4
PROPERTIES
(
    "replication_num" = "1"
);
```

插入测试数据：

```sql
INSERT INTO dim_workshop VALUES
(1,'WS001','碳纤维成型车间','厦门工厂','中国'),
(2,'WS002','产品加工车间','厦门工厂','中国'),
(3,'WS003','组装车间','越南工厂','越南');
```

# 6. DWD 明细数据层

DWD 负责数据清洗、标准化及业务维度关联。

## 6.1 创建生产明细表

表名称：`dwd_production_detail`

```sql
CREATE TABLE dwd_production_detail
(
    event_id          BIGINT NOT NULL,
    production_date   DATE NOT NULL,

    work_order_no     VARCHAR(50),
    production_time   DATETIME,

    product_id        INT,
    product_code      VARCHAR(50),
    product_name      VARCHAR(100),
    product_category  VARCHAR(50),

    workshop_id       INT,
    workshop_name     VARCHAR(100),
    factory_name      VARCHAR(100),
    country           VARCHAR(50),

    plan_qty          INT,
    good_qty          INT,
    defect_qty        INT,

    operator_id       VARCHAR(50)
)
ENGINE=OLAP
DUPLICATE KEY(event_id, production_date)
PARTITION BY RANGE(production_date)
(
    PARTITION p202612 VALUES
    [('2026-12-01'), ('2027-01-01'))
)
DISTRIBUTED BY HASH(event_id) BUCKETS 4
PROPERTIES
(
    "replication_num" = "1"
);
```

## 6.2 执行数据清洗及维度关联

```sql
INSERT INTO dwd_production_detail
SELECT
    a.event_id,
    a.production_date,

    a.work_order_no,
    a.production_time,

    a.product_id,
    b.product_code,
    b.product_name,
    b.product_category,

    a.workshop_id,
    c.workshop_name,
    c.factory_name,
    c.country,

    a.plan_qty,
    a.good_qty,
    a.defect_qty,

    a.operator_id

FROM ods_mes_production a

LEFT JOIN dim_product b
    ON a.product_id = b.product_id

LEFT JOIN dim_workshop c
    ON a.workshop_id = c.workshop_id;
```

## 6.3 验证 DWD 数据

```sql
SELECT *
FROM dwd_production_detail
ORDER BY production_date,event_id;
```

# 7. DWS 汇总数据层

DWS 用于对 DWD 明细数据进行预汇总，降低 BI 报表查询时的计算压力。

## 7.1 创建每日车间生产汇总表

表名称：`dws_workshop_daily`

```sql
CREATE TABLE dws_workshop_daily
(
    production_date   DATE NOT NULL,
    workshop_id       INT NOT NULL,
    product_id        INT NOT NULL,

    workshop_name     VARCHAR(100),
    factory_name      VARCHAR(100),
    product_name      VARCHAR(100),

    plan_qty          BIGINT,
    good_qty          BIGINT,
    defect_qty        BIGINT,
    total_qty         BIGINT,

    yield_rate        DECIMAL(10,4)
)
ENGINE=OLAP
DUPLICATE KEY(production_date, workshop_id, product_id)
PARTITION BY RANGE(production_date)
(
    PARTITION p202612 VALUES
    [('2026-12-01'), ('2027-01-01'))
)
DISTRIBUTED BY HASH(workshop_id) BUCKETS 4
PROPERTIES
(
    "replication_num" = "1"
);
```

## 7.2 汇总每日生产数据

```sql
INSERT INTO dws_workshop_daily
SELECT
    production_date,
    workshop_id,
    product_id,

    workshop_name,
    factory_name,
    product_name,

    SUM(plan_qty),
    SUM(good_qty),
    SUM(defect_qty),
    SUM(good_qty + defect_qty),

    CASE
        WHEN SUM(good_qty + defect_qty) = 0 THEN 0
        ELSE ROUND(
            SUM(good_qty) * 1.0 /
            SUM(good_qty + defect_qty),
            4
        )
    END

FROM dwd_production_detail

GROUP BY
    production_date,
    workshop_id,
    product_id,
    workshop_name,
    factory_name,
    product_name;
```

## 7.3 验证 DWS 数据

```sql
SELECT *
FROM dws_workshop_daily
ORDER BY production_date,workshop_id,product_id;
```

# 8. ADS 应用数据层

ADS 面向 BI 报表及业务应用。

本案例先使用 SQL 查询作为应用层验证，后续可以根据报表性能需求创建物理汇总表或物化视图。

## 8.1 每日生产日报

```sql
SELECT
    production_date,
    factory_name,

    SUM(plan_qty) AS plan_qty,
    SUM(total_qty) AS actual_qty,
    SUM(good_qty) AS good_qty,
    SUM(defect_qty) AS defect_qty,

    ROUND(
        SUM(good_qty) * 100.0 /
        NULLIF(SUM(total_qty), 0),
        2
    ) AS yield_rate

FROM dws_workshop_daily

GROUP BY
    production_date,
    factory_name

ORDER BY
    production_date,
    factory_name;
```

## 8.2 各车间生产排名

```sql
SELECT
    workshop_name,
    factory_name,

    SUM(total_qty) AS total_qty,
    SUM(good_qty) AS good_qty,
    SUM(defect_qty) AS defect_qty,

    ROUND(
        SUM(good_qty) * 100.0 /
        NULLIF(SUM(total_qty), 0),
        2
    ) AS yield_rate

FROM dws_workshop_daily

GROUP BY
    workshop_name,
    factory_name

ORDER BY total_qty DESC;
```

## 8.3 产品生产统计

```sql
SELECT
    product_name,

    SUM(plan_qty) AS plan_qty,
    SUM(total_qty) AS actual_qty,
    SUM(good_qty) AS good_qty,
    SUM(defect_qty) AS defect_qty,

    ROUND(
        SUM(total_qty) * 100.0 /
        NULLIF(SUM(plan_qty), 0),
        2
    ) AS plan_completion_rate

FROM dws_workshop_daily

GROUP BY product_name

ORDER BY actual_qty DESC;
```

## 8.4 工厂良率分析

```sql
SELECT
    factory_name,
    SUM(total_qty) AS total_qty,
    SUM(good_qty) AS good_qty,
    SUM(defect_qty) AS defect_qty,

    ROUND(
        SUM(good_qty) * 100.0 /
        NULLIF(SUM(total_qty), 0),
        2
    ) AS yield_rate

FROM dws_workshop_daily

GROUP BY factory_name

ORDER BY yield_rate DESC;
```

## 8.5 按日期查询生产趋势

```sql
SELECT
    production_date,
    SUM(total_qty) AS total_qty,
    SUM(good_qty) AS good_qty,
    SUM(defect_qty) AS defect_qty

FROM dws_workshop_daily

GROUP BY production_date

ORDER BY production_date;
```

# 9. Doris 数据库管理及验证

## 9.1 查看数据库

```sql
SHOW DATABASES;
```

## 9.2 查看所有数据表

```sql
SHOW TABLES FROM dw_test;
```

## 9.3 查看表结构

```sql
DESC ods_mes_production;
```

## 9.4 查看表分区

```sql
SHOW PARTITIONS FROM ods_mes_production;
```

## 9.5 查看数据分布

```sql
SHOW TABLETS FROM dw_test.ods_mes_production;
```

## 9.6 查看 BE 节点

```sql
SHOW BACKENDS;
```

## 9.7 查看 FE 节点

```sql
SHOW FRONTENDS;
```

## 9.8 查看执行计划

```sql
EXPLAIN
SELECT
    workshop_name,
    SUM(good_qty)
FROM dwd_production_detail
GROUP BY workshop_name;
```

## 9.9 查看数据量

```sql
SELECT 'ODS' AS layer, COUNT(*) AS records
FROM ods_mes_production

UNION ALL

SELECT 'DWD', COUNT(*)
FROM dwd_production_detail

UNION ALL

SELECT 'DWS', COUNT(*)
FROM dws_workshop_daily;
```

# 10. 数据重复与幂等处理

本案例使用 DUPLICATE KEY 存储模型。

需要特别注意：

1. DUPLICATE KEY 不会根据 Key 自动去重。
2. 重复执行 INSERT 会产生重复记录。
3. ODS 应保留原始抽取记录及来源信息。
4. DWD 应设计业务主键、数据版本及数据清洗规则。
5. DWS 汇总任务应支持按业务日期删除后重新计算，或使用其他幂等写入方案。

例如，测试环境重新计算 2026-12-17 的 DWS 数据：

```sql
DELETE FROM dws_workshop_daily
WHERE production_date = '2026-12-17';
```

重新执行该日期的汇总 INSERT 时，应增加：

```sql
WHERE production_date = '2026-12-17'
```

并保留原有 GROUP BY 逻辑。

生产环境还需要考虑事务一致性、并发重算、数据版本及任务失败恢复。

# 11. 后续数据平台集成规划

完成 Doris 数仓测试后，继续接入其他大数据组件。

## 11.1 SeaTunnel 数据同步

负责从业务数据库抽取数据并写入 Doris。

计划接入：

| 来源系统 | 数据库 | 同步内容 |
|---|---|---|
| MES | Oracle / MySQL | 生产报工、工单、产品 |
| ERP | Oracle / SQL Server | 订单、物料、采购 |
| APS | MySQL / Oracle | 生产计划、排程 |
| WMS | MySQL | 入库、出库、库存 |
| OA | MySQL | 组织、人员、流程 |

重点验证：

- JDBC 数据源连接。
- 全量数据抽取。
- 增量数据同步。
- 时间戳及主键增量策略。
- Doris Stream Load 或 Connector 写入。
- 同步失败重试。
- 数据量及数据一致性校验。

## 11.2 DolphinScheduler 任务调度

负责数仓 ETL 任务调度。

建议调度流程：

```text
MES 数据同步
      |
      v
ODS 数据入库
      |
      v
DWD 明细加工
      |
      v
DWS 数据汇总
      |
      v
ADS 数据生成
      |
      v
BI 数据更新
```

建议调度频率：

| 任务 | 执行频率 |
|---|---|
| MES 增量同步 | 每 5 分钟 |
| ERP 增量同步 | 每 15 分钟 |
| DWD 数据加工 | 每 5 分钟或按批次 |
| DWS 日汇总 | 每日定时及按需重算 |
| ADS 数据更新 | 每日定时及按需更新 |

以上为初始测试规划，实际频率应根据业务数据量和报表时效要求调整。

## 11.3 FineReport BI

通过 Doris JDBC 数据源连接数仓，建立以下报表：

| 报表名称 | 数据来源 | 分析内容 |
|---|---|---|
| 生产日报 | DWS | 每日计划、实际产量 |
| 车间产量分析 | DWS | 各车间产量排名 |
| 产品良率分析 | DWS | 产品合格率及不良率 |
| 工厂生产对比 | DWS | 中国、越南工厂对比 |
| 生产趋势分析 | DWS | 每日生产趋势 |

# 12. 测试验收清单

| 序号 | 测试项目 | 验证内容 | 状态 |
|---|---|---|---|
| 1 | 数据库创建 | dw_test 创建成功 | 待测试 |
| 2 | ODS 表创建 | 原始生产表创建成功 | 待测试 |
| 3 | ODS 数据导入 | 模拟数据写入成功 | 待测试 |
| 4 | 维度表创建 | 产品、车间维度表创建成功 | 待测试 |
| 5 | DWD 数据加工 | 维度关联成功 | 待测试 |
| 6 | DWS 数据汇总 | 按日期、车间、产品汇总成功 | 待测试 |
| 7 | ADS 数据查询 | 生产日报查询正确 | 待测试 |
| 8 | 分区验证 | 分区查询及数据分布正常 | 待测试 |
| 9 | SQL 执行计划 | EXPLAIN 正常 | 待测试 |
| 10 | SeaTunnel 同步 | 外部数据写入 Doris | 待测试 |
| 11 | DolphinScheduler | ETL 调度成功 | 待测试 |
| 12 | FineReport | BI 报表连接成功 | 待测试 |

# 13. 后续数仓建设建议

测试案例完成后，建议逐步扩展为正式制造业数据仓库。

## 13.1 数仓主题域规划

| 主题域 | 业务内容 | 来源系统 |
|---|---|---|
| 生产主题 | 工单、报工、产量、良率 | MES |
| 计划主题 | 生产计划、排程、达成率 | APS |
| 销售主题 | 销售订单、出货、客户 | ERP |
| 采购主题 | 采购订单、供应商、到货 | ERP |
| 库存主题 | 入库、出库、库存余额 | WMS |
| 品质主题 | 检验、不良、异常 | MES / QMS |
| 人力主题 | 人员、出勤、工时 | HR |
| 设备主题 | 设备状态、运行、稼动率 | IoT / MES |

## 13.2 企业数仓命名规范

| 类型 | 命名规则 | 示例 |
|---|---|---|
| ODS | ods_业务系统_业务对象 | ods_mes_production |
| DWD | dwd_主题_业务明细 | dwd_production_detail |
| DWS | dws_主题_统计粒度 | dws_workshop_daily |
| ADS | ads_业务应用名称 | ads_production_report |
| DIM | dim_维度名称 | dim_product |

## 13.3 建议的最终技术架构

```text
              企业业务系统
 ┌──────┬──────┬──────┬──────┬──────┐
 │ MES  │ ERP  │ APS  │ WMS  │ HR   │
 └──────┴──────┴──────┴──────┴──────┘
                   |
                   v
             Apache SeaTunnel
                   |
                   v
              Apache Doris
                   |
          ┌────────┴────────┐
          |                 |
         ODS               DIM
          |                 |
          └────────┬────────┘
                   |
                  DWD
                   |
                  DWS
                   |
                  ADS
                   |
                   v
             FineReport BI

         Apache DolphinScheduler
            负责任务调度
```

---

**本案例完成标准：**

能够独立完成 Doris 数据库创建、ODS 原始数据导入、DWD 明细加工、DWS 汇总计算及 ADS 业务查询。

后续通过 SeaTunnel、DolphinScheduler、FineReport 串联，形成一套完整的企业级制造业数据仓库测试平台。
