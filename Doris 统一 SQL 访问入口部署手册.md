# Doris 统一 SQL 访问入口部署手册
## 第一阶段：Nginx 官方 Stable 安装与环境准备

### 1. 部署目标

在 Doris 三节点部署 Nginx，为后续 Keepalived VIP 漂移和 Doris FE SQL 连接代理做好准备。

| 项目 | 配置 |
|---|---|
| 操作系统 | Rocky Linux 9.9 |
| Nginx 来源 | nginx.org 官方 Stable RPM |
| Nginx 模式 | Stream TCP 代理 |
| Keepalived | 2.2.8（保留现有版本） |
| VIP | 10.2.1.136 |
| Doris SQL 端口 | 9030 |
| 网卡 | ens192 |

### 2. 节点规划

| 主机名 | IP 地址 | Keepalived 优先级 |
|---|---|---:|
| dw-01 | 10.2.1.137 | 150 |
| dw-02 | 10.2.1.138 | 140 |
| dw-03 | 10.2.1.139 | 130 |

统一访问地址：

`10.2.1.136:9030`

域名规划：

`doris.topkey.com.tw`

### 3. 配置 Nginx 官方 Stable 仓库

以下操作分别在 dw-01、dw-02、dw-03 执行。

创建仓库文件：

```bash
cat > /etc/yum.repos.d/nginx.repo <<'EOF'
[nginx-stable]
name=nginx stable repo
baseurl=https://nginx.org/packages/centos/$releasever/$basearch/
gpgcheck=1
enabled=1
gpgkey=https://nginx.org/keys/nginx_signing.key
module_hotfixes=true

[nginx-mainline]
name=nginx mainline repo
baseurl=https://nginx.org/packages/mainline/centos/$releasever/$basearch/
gpgcheck=1
enabled=0
gpgkey=https://nginx.org/keys/nginx_signing.key
module_hotfixes=true
EOF
```

刷新仓库：

```bash
dnf clean all
dnf makecache
```

### 4. 查询可安装版本

```bash
dnf --showduplicates list nginx
```

查询 Stable 仓库最新版本：

```bash
dnf repoquery --repoid=nginx-stable --latest-limit=5 nginx
```

检查仓库来源：

```bash
dnf repoquery --repoid=nginx-stable --info nginx
```

**注意：先查询版本，不要直接安装。**

三台机器的查询结果应一致或确认采用相同版本。

### 5. 检查现有 Nginx

```bash
rpm -qa | grep -i nginx

nginx -v 2>&1

nginx -V 2>&1

systemctl status nginx --no-pager
```

如果原来安装过 Nginx，先备份配置：

```bash
mkdir -p /root/backup/nginx-$(date +%F)

cp -a /etc/nginx \
  /root/backup/nginx-$(date +%F)/
```

不要直接删除旧配置。

### 6. 安装前确认 Stream 模块

Nginx 官方 RPM 的 Stream 模块打包方式可能与 Rocky 系统仓库不同。

需要根据实际查询结果确定安装包，不能直接假定存在 `nginx-mod-stream`。

查询相关包：

```bash
dnf repoquery --repoid=nginx-stable '*stream*'
```

查询 Nginx 包信息：

```bash
dnf repoquery --repoid=nginx-stable --info nginx
```

安装时确保 Nginx 主程序与模块来自同一官方仓库、同一版本构建。

### 7. Keepalived 检查

当前 Keepalived 2.2.8 可以继续使用，无须为了本项目升级。

```bash
keepalived --version

systemctl status keepalived --no-pager
```

检查网卡：

```bash
ip -br addr
```

确认三台均使用 `ens192`。

### 8. 内核参数准备

开启非本地 IP 绑定，方便 Nginx 在尚未持有 VIP 时提前监听 VIP 地址。

```bash
cat > /etc/sysctl.d/99-doris-ha.conf <<'EOF'
net.ipv4.ip_nonlocal_bind = 1
EOF

sysctl --system
```

验证：

```bash
sysctl net.ipv4.ip_nonlocal_bind
```

预期：

```text
net.ipv4.ip_nonlocal_bind = 1
```

### 9. Nginx Stream 配置目录准备

在三台机器执行：

```bash
mkdir -p /etc/nginx/stream.d
```

检查主配置：

```bash
nginx -T 2>&1 | head -100
```

后续需要在 `nginx.conf` 的主配置层级增加 Stream 配置引用，具体位置根据官方 RPM 实际配置结构确定。

### 10. 第一阶段验收标准

| 检查项 | 验收要求 |
|---|---|
| Nginx 官方仓库 | nginx-stable 已配置 |
| Nginx 版本 | 三台最终统一 |
| Stream 模块 | 确认可用 |
| Keepalived | 2.2.8 可正常运行 |
| 网卡 | ens192 |
| VIP | 确认 10.2.1.136 未被占用 |
| 内核参数 | ip_nonlocal_bind=1 |
| 配置备份 | 已完成 |

### 11. 本阶段暂不执行

- 暂不配置 Nginx Stream upstream。
- 暂不启动 Keepalived 高可用。
- 暂不绑定 VIP。
- 暂不修改 DNS。
- 暂不开放生产客户端访问。

### 12. 下一阶段

第二阶段：配置 Nginx Stream TCP 代理。

代理目标：

```text
10.2.1.136:9030
       |
       v
Nginx Stream
       |
       +---- 10.2.1.137:9030
       |
       +---- 10.2.1.138:9030
       |
       +---- 10.2.1.139:9030
```

第三阶段：部署 Keepalived 三节点 VRRP，实现 VIP 高可用漂移。

第四阶段：验证 SQL 连接、故障切换、FE 后端健康状态及客户端重连。


# Doris 统一 SQL 访问入口部署手册
## 第二阶段：Nginx Stream TCP 代理配置

### 1. 本阶段目标

配置 Nginx Stream，实现 Doris FE MySQL 协议 TCP 代理。

架构：

```text
客户端
  |
  | TCP 9030
  v
Nginx Stream
  |
  +---- Doris FE 10.2.1.137:9030
  |
  +---- Doris FE 10.2.1.138:9030
  |
  +---- Doris FE 10.2.1.139:9030
```

### 2. Doris FE 节点信息

| 节点 | IP | SQL 端口 |
|---|---|---:|
| dw-01 | 10.2.1.137 | 9030 |
| dw-02 | 10.2.1.138 | 9030 |
| dw-03 | 10.2.1.139 | 9030 |

### 3. 确认 Nginx Stream 模块

在三台节点执行：

```bash
nginx -V 2>&1
```

检查是否包含：

```text
--with-stream
```

如果显示：

```text
--with-stream=dynamic
```

还需要确认动态模块已正确安装并加载。

检查配置：

```bash
nginx -T 2>&1 | grep -n stream
```

如果 Stream 模块不可用，先停止后续配置，确认官方 RPM 对应模块包及加载方式。

### 4. 创建 Stream 配置目录

三台节点执行：

```bash
mkdir -p /etc/nginx/stream.d
```

### 5. 修改 Nginx 主配置

备份配置：

```bash
cp -a /etc/nginx/nginx.conf \
  /etc/nginx/nginx.conf.bak.$(date +%F-%H%M%S)
```

检查配置文件：

```bash
cat /etc/nginx/nginx.conf
```

在主配置文件最外层（与 `http {}` 同级）增加：

```nginx
stream {
    include /etc/nginx/stream.d/*.conf;
}
```

注意：

- `stream {}` 不能放进 `http {}` 内部。
- 不要重复创建多个 `stream {}`。
- 如果 Stream 模块采用动态加载，必须先在主配置顶部正确加载模块。

### 6. 创建 Doris TCP 代理配置

三台节点配置保持一致：

```bash
cat > /etc/nginx/stream.d/doris.conf <<'EOF'
upstream doris_fe_sql {
    least_conn;

    server 10.2.1.137:9030 max_fails=3 fail_timeout=10s;
    server 10.2.1.138:9030 max_fails=3 fail_timeout=10s;
    server 10.2.1.139:9030 max_fails=3 fail_timeout=10s;
}

server {
    listen 9030;

    proxy_connect_timeout 3s;
    proxy_timeout 3600s;

    proxy_pass doris_fe_sql;
}
EOF
```

说明：

| 配置 | 作用 |
|---|---|
| least_conn | 优先转发到当前连接数较少的 FE |
| max_fails | 被动失败计数阈值 |
| fail_timeout | 被动失败统计和临时剔除时间窗口 |
| proxy_connect_timeout | 后端连接超时时间 |
| proxy_timeout | TCP 代理连接空闲超时时间 |
| proxy_pass | 转发到 Doris FE 集群 |

注意：`max_fails` 和 `fail_timeout` 属于被动失败检测，不代表主动健康检查。后续高可用阶段还需要补充 FE 健康检查机制。

### 7. 检查 Nginx 配置

```bash
nginx -t
```

预期：

```text
syntax is ok
test is successful
```

查看最终配置：

```bash
nginx -T | grep -A30 -B5 doris_fe_sql
```

### 8. 启动 Nginx

确认没有其他程序占用 9030 端口：

```bash
ss -lntp | grep ':9030'
```

启动：

```bash
systemctl enable nginx
systemctl restart nginx
```

检查：

```bash
systemctl status nginx --no-pager
```

### 9. 验证代理

由于当前尚未部署 VIP，先使用每台 Nginx 节点的真实 IP 测试。

例如在 dw-01：

```bash
mysql -h 10.2.1.137 -P 9030 -u root -p
```

在 dw-02：

```bash
mysql -h 10.2.1.138 -P 9030 -u root -p
```

在 dw-03：

```bash
mysql -h 10.2.1.139 -P 9030 -u root -p
```

成功连接后执行：

```sql
SELECT VERSION();
SHOW FRONTENDS;
```

确认 Doris FE 集群正常。

### 10. 注意事项

1. Nginx 代理后端必须使用三台 FE 的真实 IP。
2. 禁止把 VIP `10.2.1.136` 写入 upstream，避免代理循环。
3. TCP 代理是按连接分发，不是按 SQL 语句分发。
4. 已建立的数据库连接在 Nginx 故障或 VIP 切换时可能中断，客户端需要具备重连机制。
5. 三台 Nginx 配置必须保持一致。
6. 9030 端口仅允许可信业务网段访问，生产环境应配置防火墙访问控制。

### 11. 本阶段验收标准

| 检查项 | 要求 |
|---|---|
| Stream 模块 | 可正常加载 |
| Stream 配置 | nginx -t 通过 |
| Doris upstream | 三台 FE 配置正确 |
| Nginx 服务 | 三台正常运行 |
| TCP 9030 | 三台均能连接 |
| Doris SQL | 能执行 SELECT VERSION() |
| 配置一致性 | 三台配置一致 |

### 12. 下一阶段

第三阶段：Keepalived 三节点 VRRP 高可用配置。

目标：

```text
                 VIP
             10.2.1.136
                  |
           Keepalived VRRP
                  |
          当前 MASTER 节点
                  |
             Nginx Stream
                  |
          Doris FE 三节点
```

通过 VRRP 实现 VIP 在三台服务器之间自动漂移。


