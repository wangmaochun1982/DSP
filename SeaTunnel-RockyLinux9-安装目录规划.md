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



# Apache SeaTunnel 3.1.0 部署手册

## 1. 部署基本信息

### 1.1 服务器环境

| 项目 | 配置 |
|---|---|
| 主机名 | dw-etl01 |
| 操作系统 | Rocky Linux 9.9 |
| Java 版本 | OpenJDK 17.0.21 |
| JAVA_HOME | /usr/lib/jvm/java-17-openjdk |
| 安装目录 | /opt/seatunnel |
| 部署用户 | seatunnel |
| 安装方式 | Apache Binary 二进制安装包 |
| SeaTunnel 版本 | 3.1.0 |

### 1.2 部署目标

在 Rocky Linux 9.9 上部署 Apache SeaTunnel，作为企业大数据平台的数据集成组件。

主要用于：

- Oracle 数据抽取。
- MySQL 数据抽取。
- 业务系统数据同步。
- SeaTunnel → Apache Doris 数据入仓。
- 后续由 Apache DolphinScheduler 统一调度 ETL 任务。

### 1.3 组件规划

| 组件 | 安装目录 |
|---|---|
| Apache Doris | 按现有部署规划 |
| Apache SeaTunnel | `/opt/seatunnel` |
| Apache DolphinScheduler | `/opt/dolphinscheduler` |

---

## 2. 系统环境检查

以下是已经确认的服务器信息。

| 检查项 | 当前结果 | 状态 |
|---|---|---|
| Rocky Linux | 9.9 | 已确认 |
| Java | OpenJDK 17.0.21 | 已确认 |
| JAVA_HOME | /usr/lib/jvm/java-17-openjdk | 已确认 |
| /opt 可用空间 | 145GB | 已确认 |
| wget | 已安装 | 已确认 |
| curl | 已安装 | 已确认 |
| tar | GNU tar 1.34 | 已确认 |

如需重新检查：

```bash
cat /etc/redhat-release
java -version
echo $JAVA_HOME
df -h /opt
which wget
which curl
tar --version
```

---

## 3. 下载 SeaTunnel 安装包

### 3.1 版本信息

| 项目 | 内容 |
|---|---|
| 软件 | Apache SeaTunnel |
| 版本 | 3.1.0 |
| 安装包 | apache-seatunnel-3.1.0-bin.tar.gz |
| 类型 | Binary |
| 官方下载地址 | https://archive.apache.org/dist/seatunnel/3.1.0/ |

注意：

必须下载 `bin.tar.gz`，不要下载 `src.tar.gz`。

### 3.2 下载 Binary 安装包

```bash
cd /opt

wget -c https://archive.apache.org/dist/seatunnel/3.1.0/apache-seatunnel-3.1.0-bin.tar.gz
```

### 3.3 下载 SHA512 校验文件

```bash
wget https://archive.apache.org/dist/seatunnel/3.1.0/apache-seatunnel-3.1.0-bin.tar.gz.sha512
```

### 3.4 校验安装包

```bash
sha512sum -c apache-seatunnel-3.1.0-bin.tar.gz.sha512
```

预期结果：

```text
apache-seatunnel-3.1.0-bin.tar.gz: OK
```

### 3.5 查看下载文件

```bash
ls -lh /opt/apache-seatunnel-3.1.0-bin.tar.gz*
```

---

## 4. 解压及安装

### 4.1 解压安装包

```bash
cd /opt

tar -xzf apache-seatunnel-3.1.0-bin.tar.gz
```

### 4.2 查看解压目录

```bash
ls -lah /opt/apache-seatunnel-3.1.0
```

### 4.3 整理安装目录

如果 `/opt/seatunnel` 尚不存在：

```bash
mkdir -p /opt/seatunnel

cp -a /opt/apache-seatunnel-3.1.0/. /opt/seatunnel/
```

注意：如果 `/opt/seatunnel` 已经存在且包含其他文件，先检查，不要直接覆盖。

### 4.4 检查安装目录

```bash
ls -lah /opt/seatunnel

ls -lah /opt/seatunnel/bin

ls -lah /opt/seatunnel/config
```

---

## 5. 配置目录规划

SeaTunnel 安装完成后，保留官方原始目录结构。

自定义任务统一存放在 jobs 目录。

```text
/opt/seatunnel/
├── bin/
│   ├── seatunnel.sh
│   └── install-plugin.sh
├── config/
│   ├── seatunnel.yaml
│   ├── hazelcast.yaml
│   ├── plugin_config
│   └── 官方案例配置
├── connectors/
├── lib/
└── jobs/
    ├── test/
    ├── ods/
    ├── dwd/
    ├── dws/
    └── ads/
```

说明：

- bin：启动脚本。
- config：官方配置及任务配置。
- connectors：连接器插件。
- lib：运行依赖。
- jobs：企业自定义 ETL 任务。

注意：具体目录和文件以实际 Binary 包内容为准，不要为了符合示意结构而移动官方文件。

### 5.1 创建自定义任务目录

```bash
mkdir -p /opt/seatunnel/jobs/{test,ods,dwd,dws,ads}
```

---

## 6. 配置 Java 环境变量

### 6.1 创建环境变量文件

```bash
cat > /etc/profile.d/seatunnel.sh <<'EOF'
export JAVA_HOME=/usr/lib/jvm/java-17-openjdk
export SEATUNNEL_HOME=/opt/seatunnel
export PATH=$JAVA_HOME/bin:$SEATUNNEL_HOME/bin:$PATH
EOF
```

### 6.2 加载环境变量

```bash
source /etc/profile.d/seatunnel.sh
```

### 6.3 验证环境变量

```bash
echo $JAVA_HOME
echo $SEATUNNEL_HOME
java -version
```

预期：

```text
/usr/lib/jvm/java-17-openjdk
/opt/seatunnel
```

---

## 7. 创建运行用户及授权

生产环境建议使用独立运行用户，不建议长期使用 root 运行。

### 7.1 创建用户

```bash
useradd -r -m -s /sbin/nologin seatunnel
```

如果用户已经存在，可跳过。

### 7.2 设置目录权限

```bash
chown -R seatunnel:seatunnel /opt/seatunnel
```

### 7.3 检查权限

```bash
ls -ld /opt/seatunnel
```

预期：

```text
seatunnel seatunnel
```

注意：后续如果使用 DolphinScheduler Worker 执行 SeaTunnel，需要确保 Worker 运行用户对 SeaTunnel 安装目录、任务目录及临时目录有必要的访问权限。

---

## 8. 安装连接器插件

### 8.1 连接器说明

SeaTunnel 从 2.2.0-beta 开始，Binary 安装包不再默认包含全部连接器依赖。

需要根据实际业务安装对应插件。

### 8.2 检查插件安装脚本

```bash
ls -l /opt/seatunnel/bin/install-plugin.sh
```

### 8.3 查看连接器映射文件

```bash
find /opt/seatunnel -name 'plugins-mapping.properties' -o -name 'plugin-mapping.properties'
```

### 8.4 配置测试连接器

编辑：

```bash
vim /opt/seatunnel/config/plugin_config
```

测试阶段配置：

```text
--seatunnel-connectors--
connector-fake
connector-console
--end--
```

### 8.5 安装测试连接器

```bash
cd /opt/seatunnel

sh bin/install-plugin.sh 3.1.0
```

说明：

正式版本插件安装脚本会通过 HTTPS 下载连接器及校验文件。

需要具备：

- curl
- mktemp
- sha512sum 或其他支持的校验工具

如果网络无法访问官方 Maven 仓库，需要配置可用的 Maven 兼容镜像。

---

## 9. 运行官方默认测试案例

### 9.1 检查官方案例

```bash
ls -l /opt/seatunnel/config/
```

查找官方示例：

```bash
find /opt/seatunnel/config -maxdepth 2 -type f
```

### 9.2 运行本地测试

官方 SeaTunnel Engine Quick Start 使用 FakeSource → FieldMapper → Console 流程。

如果使用官方提供的 `v2.batch.config.template`：

```bash
cd /opt/seatunnel

./bin/seatunnel.sh \
  --config ./config/v2.batch.config.template \
  -m local
```

注意：

该模板是否能直接运行，取决于对应版本的配置格式和插件安装情况。首次验证也可以按照 3.1.0 官方 Quick Start 使用对应的 FakeSource、FieldMapper 和 Console 配置。

### 9.3 测试成功标准

- SeaTunnel 正常启动。
- FakeSource 成功生成模拟数据。
- Console 正常输出数据。
- 任务正常结束。
- 日志没有插件加载异常。

---

## 10. Oracle / MySQL / Doris 连接器规划

完成官方测试后，再安装实际业务连接器。

| 数据源 | 连接器 | 用途 |
|---|---|---|
| Oracle | connector-jdbc | Oracle 数据读取 |
| MySQL | connector-jdbc 或专用 MySQL Connector | MySQL 数据读取 |
| Doris | connector-doris | Doris 数据写入 |
| Fake | connector-fake | 模拟数据测试 |
| Console | connector-console | 控制台输出 |

注意：

1. Oracle JDBC 驱动可能需要单独准备。
2. MySQL 驱动需要根据连接器要求准备。
3. Doris Connector 需要匹配 SeaTunnel 版本。
4. 实际插件名称以对应版本的官方映射文件为准。
5. 不要在插件尚未安装时直接运行数据库同步任务。

---

## 11. 企业 ETL 任务目录规范

后续任务按照数仓分层进行管理。

```text
/opt/seatunnel/jobs/
├── test/
│   └── test_fake_to_console.conf
├── ods/
│   ├── oracle_to_doris_ods.conf
│   └── mysql_to_doris_ods.conf
├── dwd/
│   └── dwd_data_clean.conf
├── dws/
│   └── dws_data_summary.conf
└── ads/
    └── ads_bi_data.conf
```

| 层级 | 说明 |
|---|---|
| ODS | 原始业务数据同步 |
| DWD | 数据清洗、标准化 |
| DWS | 主题汇总及分析 |
| ADS | BI 报表及应用数据 |

---

## 12. DolphinScheduler 集成规划

后续 DolphinScheduler 安装目录：

```text
/opt/dolphinscheduler
```

调度关系：

```text
DolphinScheduler
       |
       v
   ETL 任务调度
       |
       v
 Apache SeaTunnel
       |
       v
   Apache Doris
       |
       v
   FineReport BI
```

集成要求：

1. DolphinScheduler Worker 能够访问 SeaTunnel。
2. Worker 能够调用 SeaTunnel 启动脚本。
3. Worker 运行环境能够读取任务配置。
4. Worker 能够访问 Oracle、MySQL 和 Doris。
5. 配置任务失败重试及执行日志。
6. 任务之间配置合理的依赖关系。

---

## 13. 常见问题排查

### 13.1 Java 环境异常

```bash
java -version
echo $JAVA_HOME
```

### 13.2 插件下载失败

```bash
curl -I https://repo.maven.apache.org/maven2/
```

检查网络、DNS、代理及 Maven 仓库访问情况。

### 13.3 插件找不到

```bash
find /opt/seatunnel/connectors -type f
```

确认对应 Connector JAR 是否存在。

### 13.4 日志排查

```bash
find /opt/seatunnel -type f -name '*.log'
```

结合实际启动方式检查控制台输出及日志文件。

---

## 14. 部署完成验收清单

完成一项勾选一项。

- [ ] Rocky Linux 9.9 环境检查通过
- [ ] Java 17 环境检查通过
- [ ] SeaTunnel Binary 安装包下载完成
- [ ] SHA512 校验通过
- [ ] 安装目录 `/opt/seatunnel` 创建完成
- [ ] 官方文件解压完成
- [ ] 自定义 jobs 目录创建完成
- [ ] JAVA_HOME 配置完成
- [ ] SEATUNNEL_HOME 配置完成
- [ ] seatunnel 运行用户创建完成
- [ ] 目录权限配置完成
- [ ] FakeSource Connector 安装完成
- [ ] Console Connector 安装完成
- [ ] 官方案例运行成功
- [ ] Oracle Connector 安装完成
- [ ] MySQL Connector 安装完成
- [ ] Doris Connector 安装完成
- [ ] 数据源连接测试通过
- [ ] Doris 数据写入测试通过

---

## 15. 官方参考资料

1. SeaTunnel 官方下载页面  
   https://seatunnel.apache.org/download

2. SeaTunnel 3.1.0 部署文档  
   https://seatunnel.apache.org/docs/3.1.0/getting-started/locally/deployment/

3. SeaTunnel 3.1.0 官方 Quick Start  
   https://seatunnel.apache.org/docs/3.1.0/engines/zeta/quick-start/

4. SeaTunnel 官方连接器文档  
   https://seatunnel.apache.org/docs/3.1.0/connectors/

5. Apache SeaTunnel 官方 GitHub  
   https://github.com/apache/seatunnel

---

**文档版本：** V1.0  
**适用系统：** Rocky Linux 9.9  
**SeaTunnel 版本：** 3.1.0  
**安装目录：** /opt/seatunnel

**部署原则：** 按照章节顺序执行，每个阶段自行检查并确认结果后，再进入下一阶段。
