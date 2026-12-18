# Apache SeaTunnel 安装目录规划

## 1. 基本信息

| 项目 | 规划 |
|---|---|
| 软件名称 | Apache SeaTunnel |
| 操作系统 | Rocky Linux 9 |
| 安装目录 | `/opt/seatunnel` |
| Java 版本 | JDK 17 |
| 环境变量 | `SEATUNNEL_HOME` |
| 部署方式 | 官方 Binary 二进制安装包 |
| 运行用户 | seatunnel（建议独立系统用户） |

## 2. 目录结构

SeaTunnel 统一安装在 `/opt/seatunnel`，官方配置及案例保留在原有 `config` 目录，自定义 ETL 任务单独存放在 `jobs` 目录。

```text
/opt/seatunnel/
├── bin/                         # 启动脚本
├── config/                      # 官方配置及案例
│   ├── seatunnel.yaml
│   ├── hazelcast.yaml
│   └── v2.batch.config.template
├── connectors/                  # 连接器（按发行包实际结构）
├── lib/                         # 依赖包（按发行包实际结构）
└── jobs/                        # 企业自定义 ETL 任务
    ├── test/                    # 测试任务
    ├── ods/                     # ODS 原始数据层
    ├── dwd/                     # DWD 明细数据层
    ├── dws/                     # DWS 汇总数据层
    └── ads/                     # ADS 应用数据层
```

说明：

- `config/`：保留官方默认配置和测试案例，不直接修改官方模板。
- `connectors/`：存放实际安装的连接器，具体位置以对应版本发行包为准。
- `lib/`：存放运行依赖。
- `jobs/`：存放企业自定义的数据同步及 ETL 配置文件。
- `jobs/` 下按照数仓分层管理任务，便于后续维护和调度。

## 3. 创建目录

```bash
mkdir -p /opt/seatunnel/jobs/{test,ods,dwd,dws,ads}
```

## 4. 配置环境变量

创建环境变量配置文件：

```bash
cat > /etc/profile.d/seatunnel.sh <<'EOF'
export SEATUNNEL_HOME=/opt/seatunnel
export PATH=$SEATUNNEL_HOME/bin:$PATH
EOF
```

加载环境变量：

```bash
source /etc/profile.d/seatunnel.sh
```

验证：

```bash
echo $SEATUNNEL_HOME
```

预期输出：

```text
/opt/seatunnel
```

## 5. 权限规划

建议创建独立运行用户，不使用 root 长期运行 SeaTunnel。

```bash
useradd -r -m -s /sbin/nologin seatunnel

chown -R seatunnel:seatunnel /opt/seatunnel
```

如果需要由其他调度服务调用 SeaTunnel，应根据实际执行用户配置相应的目录访问权限。

## 6. 官方默认案例

官方默认案例保留在：

```text
/opt/seatunnel/config/v2.batch.config.template
```

执行本地测试：

```bash
cd /opt/seatunnel

./bin/seatunnel.sh \
  --config ./config/v2.batch.config.template \
  -m local
```

该案例使用模拟数据源生成数据，并输出到 Console，用于验证 SeaTunnel 基本运行环境。

## 7. 企业级数据同步任务规划

后续结合 Apache Doris 建设企业数据仓库，建议按照以下目录组织 ETL 任务：

| 目录 | 数据层 | 主要用途 |
|---|---|---|
| `jobs/test/` | 测试 | 数据源及连接器测试 |
| `jobs/ods/` | ODS | Oracle、MySQL 等业务数据抽取 |
| `jobs/dwd/` | DWD | 数据清洗、标准化及明细加工 |
| `jobs/dws/` | DWS | 主题数据汇总 |
| `jobs/ads/` | ADS | 面向 BI 报表及业务应用的数据集 |

## 8. 与 DolphinScheduler 集成

后续 Apache DolphinScheduler 统一安装在：

```text
/opt/dolphinscheduler
```

由 DolphinScheduler 负责任务调度，调用 SeaTunnel 执行数据同步任务。

整体数据处理流程：

```text
Oracle / MySQL / ERP / MES
           |
           v
    Apache SeaTunnel
           |
           v
      Apache Doris
           |
           v
       FineReport
```

任务调度流程：

```text
Apache DolphinScheduler
           |
           v
      SeaTunnel Job
           |
           v
       Apache Doris
```

## 9. 部署约定

| 组件 | 安装目录 |
|---|---|
| Apache Doris | 按现有部署规划 |
| Apache SeaTunnel | `/opt/seatunnel` |
| Apache DolphinScheduler | `/opt/dolphinscheduler` |

**目录规划原则：**

1. 软件安装目录统一放在 `/opt`。
2. 官方配置和模板尽量保留原样。
3. 企业自定义 ETL 任务统一放在 `jobs/`。
4. 不同数仓层级分别管理任务。
5. 调度、数据集成和数据存储组件职责分离。
6. 生产环境使用独立运行用户及最小权限原则。
