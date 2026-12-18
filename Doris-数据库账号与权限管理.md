# Apache Doris 数据库账号与权限管理

## 1. 管理目标

为 Apache Doris 数仓环境建立统一的账号及权限管理规范。

主要目标：

1. 设置 Doris root 管理员密码。
2. 创建数仓开发账号。
3. 创建 SeaTunnel 数据同步账号。
4. 创建 FineReport BI 查询账号。
5. 实现账号权限隔离，避免所有应用共用 root。
6. 为后续生产环境部署建立账号管理基础。

## 2. 设置 root 管理员密码

### 2.1 连接 Doris

Doris FE 默认 MySQL 协议端口为 9030。

```bash
mysql -h 127.0.0.1 -P 9030 -uroot
```

### 2.2 设置 root 密码

```sql
SET PASSWORD FOR 'root' = PASSWORD('Password123@doris');
```

说明：

- `root` 为 Doris 默认管理员账号。
- `PASSWORD()` 用于生成 Doris 兼容的密码认证值。
- 示例密码仅供测试，正式环境请使用独立强密码。

### 2.3 验证 root 密码

退出当前连接：

```sql
EXIT;
```

重新登录：

```bash
mysql -h 127.0.0.1 -P 9030 -uroot -p
```

输入刚才设置的密码。

能够正常登录即表示设置成功。

## 3. 创建数仓开发账号

账号名称：`dw_user`

用途：

- 数仓数据库及表结构开发。
- ODS、DWD、DWS、ADS 数据加工。
- SQL 查询及数据验证。
- 测试环境数据维护。

### 3.1 创建账号

```sql
CREATE USER 'dw_user'@'%'
IDENTIFIED BY 'DwUser@2026';
```

### 3.2 授权

```sql
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, DROP, ALTER
ON dw_test.*
TO 'dw_user'@'%';
```

### 3.3 验证账号

```bash
mysql -h 127.0.0.1 -P 9030 -udw_user -p
```

查看数据库：

```sql
SHOW DATABASES;
```

切换数据库：

```sql
USE dw_test;
```

## 4. 创建 SeaTunnel 数据同步账号

账号名称：`seatunnel`

用途：

- 从 Oracle、MySQL、SQL Server 等业务系统抽取数据。
- 将业务数据写入 Doris ODS 层。
- 执行数据同步及增量写入。

### 4.1 创建账号

```sql
CREATE USER 'seatunnel'@'%'
IDENTIFIED BY 'SeaTunnel@2026';
```

### 4.2 授权

```sql
GRANT SELECT, INSERT, DELETE
ON dw_test.*
TO 'seatunnel'@'%';
```

说明：

- `SELECT`：用于读取目标表数据及必要的数据校验。
- `INSERT`：用于写入同步数据。
- `DELETE`：仅在需要执行目标数据清理或重算时使用。
- 如果使用 Stream Load、Routine Load 等不同导入方式，应根据具体导入方式及 Doris 版本进一步核对所需权限。

如果只做追加写入，可以不授予 DELETE 权限。

## 5. 创建 FineReport BI 查询账号

账号名称：`finereport`

用途：

- FineReport 连接 Doris。
- 查询 ADS 应用层数据。
- 查询 DWS 汇总数据。
- 制作生产日报、良率分析及管理驾驶舱。

### 5.1 创建账号

```sql
CREATE USER 'finereport'@'%'
IDENTIFIED BY 'FineReport@2026';
```

### 5.2 授权

```sql
GRANT SELECT
ON dw_test.*
TO 'finereport'@'%';
```

FineReport 仅需要查询权限，不需要授予 INSERT、UPDATE、DELETE 等数据修改权限。

## 6. 账号权限规划

| 账号 | 使用场景 | 权限范围 |
|---|---|---|
| root | Doris 管理 | 管理员权限 |
| dw_user | 数仓开发 | dw_test 数据库开发及读写 |
| seatunnel | 数据同步 | dw_test 数据写入及必要清理 |
| finereport | BI 报表 | dw_test 数据查询 |

## 7. 查看账号及权限

### 7.1 查看用户

```sql
SHOW ALL USERS;
```

### 7.2 查看用户授权

```sql
SHOW GRANTS FOR 'dw_user'@'%';
```

```sql
SHOW GRANTS FOR 'seatunnel'@'%';
```

```sql
SHOW GRANTS FOR 'finereport'@'%';
```

### 7.3 查看数据库

```sql
SHOW DATABASES;
```

### 7.4 查看数据库表

```sql
SHOW TABLES FROM dw_test;
```

## 8. 修改账号密码

例如修改 SeaTunnel 密码：

```sql
SET PASSWORD FOR 'seatunnel'@'%' =
PASSWORD('NewSeaTunnel@2026');
```

修改 FineReport 密码：

```sql
SET PASSWORD FOR 'finereport'@'%' =
PASSWORD('NewFineReport@2026');
```

修改数仓开发账号密码：

```sql
SET PASSWORD FOR 'dw_user'@'%' =
PASSWORD('NewDwUser@2026');
```

## 9. 删除账号

如需删除测试账号：

```sql
DROP USER 'finereport'@'%';
```

```sql
DROP USER 'seatunnel'@'%';
```

```sql
DROP USER 'dw_user'@'%';
```

注意：删除账号前，应确认没有其他应用正在使用该账号。

## 10. 安全管理建议

### 10.1 账号管理

- root 仅用于 Doris 管理操作。
- SeaTunnel、FineReport 等应用使用独立账号。
- 不同应用禁止共用管理员账号。
- 测试及生产环境使用不同密码。
- 定期检查账号及授权范围。

### 10.2 网络访问控制

建议仅开放必要端口：

| 端口 | 用途 | 建议访问范围 |
|---|---|---|
| 8030 | FE HTTP 服务 | 管理网、运维网 |
| 9030 | FE MySQL 协议 | SeaTunnel、FineReport、管理终端 |
| 8040 | BE HTTP 服务 | 管理网及必要节点通信 |
| 9050 | BE 内部通信 | Doris 集群节点 |
| 9060 | BE Thrift 服务 | FE 与 BE 节点 |

实际开放端口以当前 Doris 部署配置为准。

### 10.3 密码管理

- 密码不要直接写入 Git 仓库。
- 应用连接密码放在独立配置文件或密钥管理系统中。
- 限制配置文件读取权限。
- 正式环境使用复杂且唯一的密码。
- 定期进行账号权限审计。

## 11. 初始化执行顺序

建议首次部署按以下顺序执行：

```text
1. 连接 Doris
       |
       v
2. 设置 root 管理员密码
       |
       v
3. 创建 dw_test 数据库
       |
       v
4. 创建 dw_user 数仓开发账号
       |
       v
5. 创建 seatunnel 数据同步账号
       |
       v
6. 创建 finereport BI 查询账号
       |
       v
7. 分别验证账号登录
       |
       v
8. 检查账号授权范围
       |
       v
9. 开始数仓表结构及数据开发
```

## 12. 初始化 SQL 汇总脚本

以下脚本适用于首次测试环境初始化。请使用 root 管理员账号执行。

```sql
-- =========================================
-- Apache Doris 测试环境初始化
-- Database: dw_test
-- =========================================

-- 1. 设置 root 密码
SET PASSWORD FOR 'root' =
PASSWORD('Password123@doris');

-- 2. 创建测试数据库
CREATE DATABASE IF NOT EXISTS dw_test;

-- 3. 创建数仓开发账号
CREATE USER 'dw_user'@'%'
IDENTIFIED BY 'DwUser@2026';

GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, DROP, ALTER
ON dw_test.*
TO 'dw_user'@'%';

-- 4. 创建 SeaTunnel 数据同步账号
CREATE USER 'seatunnel'@'%'
IDENTIFIED BY 'SeaTunnel@2026';

GRANT SELECT, INSERT, DELETE
ON dw_test.*
TO 'seatunnel'@'%';

-- 5. 创建 FineReport 查询账号
CREATE USER 'finereport'@'%'
IDENTIFIED BY 'FineReport@2026';

GRANT SELECT
ON dw_test.*
TO 'finereport'@'%';

-- 6. 检查用户授权
SHOW GRANTS FOR 'dw_user'@'%';
SHOW GRANTS FOR 'seatunnel'@'%';
SHOW GRANTS FOR 'finereport'@'%';

-- 7. 查看数据库
SHOW DATABASES;
```

**注意：** 汇总脚本中的密码是测试示例。执行前应替换为实际密码。若账号已存在，`CREATE USER` 可能报错，应先检查现有用户，不要直接重复初始化。
