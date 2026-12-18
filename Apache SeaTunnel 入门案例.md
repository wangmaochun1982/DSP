# Apache SeaTunnel 入门案例

## 1. 案例说明

### 1.1 案例目标

通过一个最简单的 ETL 案例，熟悉 Apache SeaTunnel 的基本使用方式。

本案例使用 SeaTunnel 自带的模拟数据源生成数据，通过字段转换组件处理数据，最后输出到控制台。

### 1.2 案例流程

```text
FakeSource
    |
    | 生成16条模拟数据
    v
FieldMapper
    |
    | 字段映射、字段重命名
    v
Console
    |
    | 输出处理后的数据
    v
控制台
```

### 1.3 案例环境

| 项目 | 配置 |
|---|---|
| 操作系统 | Rocky Linux 9.9 |
| Java | JDK 17 |
| SeaTunnel | 3.1.0 |
| 安装目录 | `/opt/seatunnel` |
| 运行模式 | Local Mode |
| 任务类型 | BATCH |
| 数据源 | FakeSource |
| 数据转换 | FieldMapper |
| 数据输出 | Console |

---

## 2. 安装案例所需连接器

本案例需要两个连接器：

| 连接器 | 功能 |
|---|---|
| connector-fake | 生成模拟数据 |
| connector-console | 输出数据到控制台 |

### 2.1 编辑插件配置文件

```bash
vim /opt/seatunnel/config/plugin_config
```

配置内容：

```text
--seatunnel-connectors--
connector-fake
connector-console
--end--
```

注意：如果文件中已有其他连接器配置，请根据实际需要保留，不要直接覆盖。

### 2.2 执行连接器安装

```bash
cd /opt/seatunnel

sh bin/install-plugin.sh
```

### 2.3 检查连接器

```bash
ls /opt/seatunnel/connectors/
```

确认存在 FakeSource 和 Console 对应的 Connector JAR。

也可以执行：

```bash
ls /opt/seatunnel/connectors/ | grep -E 'fake|console'
```

---

## 3. 创建入门案例配置文件

### 3.1 创建案例目录

```bash
mkdir -p /opt/seatunnel/jobs/test
```

### 3.2 创建配置文件

文件名称：

```text
/opt/seatunnel/jobs/test/fake_to_console.conf
```

创建文件：

```bash
vim /opt/seatunnel/jobs/test/fake_to_console.conf
```

配置内容：

```hocon
env {
    parallelism = 1
    job.mode = "BATCH"
}

source {
    FakeSource {
        plugin_output = "fake"
        row.num = 16

        schema = {
            fields {
                name = "string"
                age = "int"
            }
        }
    }
}

transform {
    FieldMapper {
        plugin_input = "fake"
        plugin_output = "fake1"

        field_mapper = {
            age = age
            name = new_name
        }
    }
}

sink {
    Console {
        plugin_input = "fake1"
    }
}
```

### 3.3 配置说明

#### env：任务运行环境

```hocon
env {
    parallelism = 1
    job.mode = "BATCH"
}
```

| 参数 | 说明 |
|---|---|
| parallelism | 并行度，设置为 1 |
| job.mode | 批处理模式 |

#### source：数据源

```hocon
source {
    FakeSource {
        plugin_output = "fake"
        row.num = 16

        schema = {
            fields {
                name = "string"
                age = "int"
            }
        }
    }
}
```

说明：

- FakeSource：模拟数据源。
- plugin_output：定义数据输出名称。
- row.num：生成 16 条数据。
- name：字符串字段。
- age：整数类型字段。

#### transform：数据转换

```hocon
transform {
    FieldMapper {
        plugin_input = "fake"
        plugin_output = "fake1"

        field_mapper = {
            age = age
            name = new_name
        }
    }
}
```

说明：

- plugin_input：接收 FakeSource 输出的数据。
- plugin_output：转换后输出的数据名称。
- age = age：保留 age 字段名称。
- name = new_name：将 name 字段重命名为 new_name。

#### sink：数据输出

```hocon
sink {
    Console {
        plugin_input = "fake1"
    }
}
```

说明：

Console 接收 FieldMapper 转换后的数据，并输出到控制台。

---

## 4. 执行入门案例

### 4.1 进入安装目录

```bash
cd /opt/seatunnel
```

### 4.2 执行任务

```bash
./bin/seatunnel.sh \
  --config /opt/seatunnel/jobs/test/fake_to_console.conf \
  -m local
```

说明：

| 参数 | 说明 |
|---|---|
| --config | 指定 ETL 配置文件 |
| -m local | 使用本地模式运行 |
| fake_to_console.conf | 当前入门案例 |

### 4.3 预期执行结果

任务运行成功后，控制台会出现类似以下信息：

```text
ConsoleSinkWriter - output rowType:
new_name<STRING>, age<INT>

ConsoleSinkWriter - subtaskIndex=0
rowIndex=1: SeaTunnelRow ... CpiOd, 8520946

ConsoleSinkWriter - subtaskIndex=0
rowIndex=2: SeaTunnelRow ... eQqTs, 1256802974
```

说明：

1. SeaTunnel 成功启动。
2. FakeSource 成功生成模拟数据。
3. FieldMapper 成功完成字段映射。
4. Console 成功输出处理后的数据。
5. 共输出 16 条数据，批处理任务正常结束。

模拟数据每次运行可能不同，不要求与示例中的内容一致。

---

## 5. 案例运行结果验证

| 验证项目 | 预期结果 |
|---|---|
| SeaTunnel 启动 | 成功 |
| FakeSource | 正常生成数据 |
| 数据数量 | 16 条 |
| FieldMapper | 正常完成字段映射 |
| name 字段 | 转换为 new_name |
| age 字段 | 保留 |
| Console | 正常输出 |
| 任务状态 | 正常结束 |

---

## 6. 常见问题

### 6.1 找不到 Connector

错误示例：

```text
Plugin not found
```

检查：

```bash
ls -lah /opt/seatunnel/connectors/
```

如果没有对应插件，检查：

```bash
cat /opt/seatunnel/config/plugin_config
```

重新执行：

```bash
cd /opt/seatunnel

sh bin/install-plugin.sh
```

### 6.2 Java 环境异常

检查：

```bash
java -version

echo $JAVA_HOME
```

### 6.3 配置文件解析失败

检查配置文件：

```bash
cat /opt/seatunnel/jobs/test/fake_to_console.conf
```

重点检查：

- 大括号是否成对。
- 参数名称是否正确。
- 字符串是否使用双引号。
- source、transform、sink 的数据名称是否一致。

### 6.4 插件下载失败

检查 Maven 仓库访问：

```bash
curl -I https://repo.maven.apache.org/maven2/
```

确认服务器可以访问 Maven 仓库，再重新执行插件安装。

---

## 7. 后续进阶案例规划

完成本案例后，可以逐步开展以下实践。

| 阶段 | 案例 | 数据流向 |
|---|---|---|
| 入门 | FakeSource → Console | 模拟数据 → 控制台 |
| 第一阶段 | MySQL → Console | MySQL → 控制台 |
| 第二阶段 | MySQL → Doris | MySQL → Doris |
| 第三阶段 | Oracle → Doris | Oracle → Doris |
| 第四阶段 | MySQL → Doris（多表） | 多业务表 → Doris |
| 第五阶段 | Doris 数据分层加工 | ODS → DWD → DWS → ADS |
| 第六阶段 | DolphinScheduler 调度 | 定时执行 ETL 任务 |

---

## 8. 官方参考文档

- [Apache SeaTunnel 3.1.0 入门案例](https://seatunnel.apache.org/zh-CN/docs/3.1.0/getting-started/locally/run-your-first-job/)
- [Apache SeaTunnel 配置文件说明](https://seatunnel.apache.org/docs/3.1.0/introduction/concepts/config/)
- [FakeSource Connector](https://seatunnel.apache.org/docs/3.1.0/connectors/source/FakeSource/)

---

**文档版本：** V1.0

**适用版本：** Apache SeaTunnel 3.1.0

**案例名称：** FakeSource → FieldMapper → Console

**案例目的：** 熟悉 SeaTunnel 数据源、数据转换、数据输出三个核心环节。
