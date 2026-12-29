# Doris 三节点统一 SQL 访问入口高可用部署手册

**部署方案：Nginx Stream + Keepalived VRRP**

**操作系统：Rocky Linux 9.9**

**Doris 版本：Apache Doris 4.1.5**

---

# 1. 项目目标

## 1.1 建设目标

为 Doris 三节点 FE 集群建立统一 SQL 访问入口，实现：

- 统一数据库连接地址。
- Nginx Stream 提供 TCP 代理。
- 三台 Doris FE 作为代理后端。
- Keepalived 实现 VIP 自动漂移。
- 单台服务器故障时，VIP 自动切换至其他节点。
- 避免业务客户端直接依赖单台 FE IP。

## 1.2 最终访问地址

| 项目 | 配置 |
|---|---|
| VIP | 10.2.1.136 |
| 域名 | doris.topkey.com.tw |
| SQL 端口 | 9030 |
| 协议 | MySQL TCP |
| 代理组件 | Nginx Stream |
| 高可用组件 | Keepalived |

客户端统一使用：

```text
doris.topkey.com.tw:9030
```

JDBC：

```text
jdbc:mysql://doris.topkey.com.tw:9030/数据库名
```

# 2. 集群节点规划

## 2.1 节点信息

| 主机名 | IP 地址 | 网卡 | Keepalived 优先级 |
|---|---|---|---:|
| dw-01 | 10.2.1.137 | ens192 | 150 |
| dw-02 | 10.2.1.138 | ens192 | 140 |
| dw-03 | 10.2.1.139 | ens192 | 130 |

统一 VIP：

```text
10.2.1.136/24
```

默认网关：

```text
10.2.1.254
```

VRRP ID：

```text
136
```

## 2.2 端口规划

| 组件 | 端口 | 用途 |
|---|---:|---|
| Nginx | 9030 | 统一 SQL TCP 入口 |
| Doris FE | 9030 | MySQL 协议 |
| Doris FE | 8030 | HTTP |
| Doris FE | 9010 | EditLog |
| Doris FE | 9020 | RPC |
| Keepalived | VRRP 协议 112 | VIP 漂移 |

# 3. 实施前检查

以下操作在三台 Doris 节点执行。

## 3.1 确认操作系统和网络

```bash
cat /etc/rocky-release
hostname
ip -br addr
ip route
```

确认：

- 操作系统为 Rocky Linux 9.x。
- 主机名分别为 dw-01、dw-02、dw-03。
- 网卡名称为 ens192。
- 三台服务器能够互相通信。

## 3.2 确认 VIP 未被使用

在任意一台节点执行：

```bash
ping -c 4 10.2.1.136
```

检查 ARP：

```bash
ip neigh show 10.2.1.136
```

也可在网络设备侧确认 IP 地址未被分配。

注意：Ping 不通不能单独证明 IP 未被占用，应结合网络设备 ARP 表确认。

## 3.3 确认 Doris FE 正常

```bash
ss -lntp | grep 9030
```

从每台节点分别测试：

```bash
mysql -h 10.2.1.137 -P 9030 -u root -p
mysql -h 10.2.1.138 -P 9030 -u root -p
mysql -h 10.2.1.139 -P 9030 -u root -p
```

执行：

```sql
SELECT VERSION();
SHOW FRONTENDS;
```

确保三台 FE 正常。

# 4. 旧版 Nginx 检查、备份与卸载

本项目使用 nginx.org 官方 Stable RPM。

如果原先安装的是 Rocky Linux 自带 Nginx，可以根据实际情况选择卸载或升级。

## 4.1 查看现有 Nginx

```bash
rpm -qa | grep -i nginx

nginx -v 2>&1

nginx -V 2>&1

systemctl status nginx --no-pager

nginx -T
```

检查 Nginx 是否被其他业务使用：

```bash
ss -lntp | grep nginx
```

如果有其他业务使用，先确认影响范围，不要直接卸载。

## 4.2 备份原有配置

```bash
mkdir -p /root/backup/nginx-$(date +%F-%H%M%S)

cp -a /etc/nginx \
  /root/backup/nginx-$(date +%F-%H%M%S)/
```

生产环境还应备份相关证书、日志及其他业务配置。

## 4.3 停止旧版 Nginx

确认没有其他业务依赖后执行：

```bash
systemctl disable --now nginx
```

## 4.4 卸载 Rocky 自带 Nginx

先查看卸载计划：

```bash
dnf remove nginx nginx-core nginx-filesystem nginx-mod-stream
```

确认卸载清单不包含其他业务依赖包后，再执行确认。

注意：如果其他业务仍在使用 Nginx，不执行此步骤，改为安排迁移或维护窗口。

## 4.5 检查卸载结果

```bash
rpm -qa | grep -i nginx
```

确认旧版相关 RPM 已卸载。

# 5. 配置 Nginx 官方 Stable 仓库

以下操作在三台 Doris 节点执行。

## 5.1 创建官方仓库文件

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

本项目使用 Stable，不使用 Mainline。

## 5.2 刷新仓库

```bash
dnf clean all
dnf makecache
```

## 5.3 查询 Nginx 版本

```bash
dnf --showduplicates list nginx
```

查询最新版本：

```bash
dnf repoquery --repoid=nginx-stable --latest-limit=5 nginx
```

查询详细信息：

```bash
dnf repoquery --repoid=nginx-stable --info nginx
```

三台节点应统一安装相同版本。

# 6. 安装 Nginx 和 Stream 模块

## 6.1 查询 Stream 相关软件包

```bash
dnf repoquery --repoid=nginx-stable '*stream*'
```

查询 Nginx 包信息：

```bash
dnf repoquery --repoid=nginx-stable --info nginx
```

Nginx Stream 可能以内置功能或动态模块形式提供。

不要直接假定官方仓库存在 Rocky 系统仓库中的 `nginx-mod-stream` 包。

## 6.2 安装 Nginx

如果确认官方 Stable 仓库提供所需 Nginx 包：

```bash
dnf install -y nginx
```

如果 Stream 为独立动态模块，则按照官方仓库查询结果安装对应模块包。

确保 Nginx 主程序与动态模块来自同一官方仓库及兼容版本。

## 6.3 验证 Nginx

```bash
nginx -v

nginx -V 2>&1

rpm -qa | grep -i nginx
```

检查 Stream 编译参数：

```bash
nginx -V 2>&1 | grep -oE -- '--with-stream[^ ]*'
```

如果显示 `--with-stream=dynamic`，还需确认动态模块文件及加载配置。

## 6.4 检查 Stream 模块文件

```bash
rpm -ql nginx | grep -i stream
```

如果 Stream 模块来自独立 RPM：

```bash
rpm -qa | grep -i stream
```

根据实际安装包确认模块路径。

## 6.5 启动 Nginx

确认模块和配置正常后：

```bash
nginx -t

systemctl enable --now nginx

systemctl status nginx --no-pager
```

# 7. 配置 Nginx Stream TCP 代理

三台节点使用相同配置。

## 7.1 备份主配置

```bash
cp -a /etc/nginx/nginx.conf \
  /etc/nginx/nginx.conf.bak.$(date +%F-%H%M%S)
```

## 7.2 检查主配置

```bash
cat /etc/nginx/nginx.conf
```

如果 Stream 是动态模块，先根据模块实际路径，在主配置最顶部加载模块，例如：

```nginx
load_module modules/ngx_stream_module.so;
```

注意：以上路径仅为示例，必须以实际模块安装路径为准；如果 Stream 已内置，不需要加载。

## 7.3 创建 Stream 配置目录

```bash
mkdir -p /etc/nginx/stream.d
```

在主配置文件最外层，与 `http {}` 同级增加：

```nginx
stream {
    include /etc/nginx/stream.d/*.conf;
}
```

不能将 `stream {}` 放入 `http {}` 内部。

## 7.4 创建 Doris 代理配置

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

配置说明：

| 参数 | 说明 |
|---|---|
| least_conn | 优先选择连接数较少的后端 |
| max_fails | 被动失败计数阈值 |
| fail_timeout | 失败统计时间窗口及临时不可用时间 |
| proxy_connect_timeout | 后端 TCP 连接超时 |
| proxy_timeout | 代理连接空闲超时 |
| proxy_pass | 转发至 Doris FE 集群 |

注意：

- upstream 必须使用三台 FE 的真实 IP。
- 不得将 VIP 10.2.1.136 配置为 upstream。
- TCP 代理按连接分发，不是 SQL 语句级负载均衡。
- 长连接会一直使用建立时选定的 FE。

## 7.5 检查 Nginx 配置

```bash
nginx -t
```

检查 Stream 配置：

```bash
nginx -T 2>&1 | grep -A30 -B5 doris_fe_sql
```

## 7.6 启动 Nginx

```bash
systemctl enable nginx

systemctl restart nginx

systemctl status nginx --no-pager
```

检查监听：

```bash
ss -lntp | grep 9030
```

## 7.7 三节点分别验证代理

在 dw-01：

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

执行：

```sql
SELECT VERSION();
SHOW FRONTENDS;
```

确认通过 Nginx 代理能够正常连接 Doris。

# 8. Keepalived 环境检查

## 8.1 检查 Keepalived 版本

```bash
keepalived --version
```

当前 Keepalived 2.2.8 可以继续使用。

## 8.2 检查服务

```bash
systemctl status keepalived --no-pager
```

如果尚未安装：

```bash
dnf install -y keepalived
```

## 8.3 检查网卡

```bash
ip -br addr
```

确认网卡名称：

```text
ens192
```

## 8.4 配置内核参数

三台节点执行：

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

## 8.5 配置防火墙

确认三台服务器之间允许 VRRP 协议（IP 协议号 112）通信。

VRRP 不是 TCP/UDP 端口 112。

同时确认业务客户端到 VIP 的 TCP 9030 可以访问。

具体防火墙规则应根据当前 firewalld、网络 ACL 和安全区域制定，不要直接关闭防火墙。

# 9. Keepalived 健康检查脚本

仅检查 Nginx 进程不能保证 Doris FE 后端正常。

本项目至少需要检查：

- Nginx 服务是否正常。
- Nginx 配置是否通过。
- 本机是否能访问 Doris FE 后端。

创建脚本：

```bash
cat > /etc/keepalived/check_doris_nginx.sh <<'EOF'
#!/bin/bash

systemctl is-active --quiet nginx || exit 1

nginx -t >/dev/null 2>&1 || exit 1

for ip in 10.2.1.137 10.2.1.138 10.2.1.139
do
    timeout 2 bash -c ":</dev/tcp/${ip}/9030" \
        >/dev/null 2>&1 && exit 0
done

exit 1
EOF

chmod 750 /etc/keepalived/check_doris_nginx.sh
```

该脚本表示至少有一台 FE 的 TCP 端口可连接。

注意：TCP 可连接不代表 Doris FE 已完全健康。生产环境建议进一步增加 Doris FE HTTP 健康状态检查，并结合后端实际可用节点进行检查。

# 10. Keepalived 三节点配置

采用 VRRP 单播模式，避免依赖组播网络。

三台配置的 VRID、认证信息、VIP 和单播对端必须一致。

以下示例中的认证密码应替换为现场专用随机密码。

## 10.1 dw-01 配置

文件：

`/etc/keepalived/keepalived.conf`

```conf
global_defs {
    router_id DW_DORIS_01
    enable_script_security
    script_user root
}

vrrp_script chk_doris_nginx {
    script "/etc/keepalived/check_doris_nginx.sh"
    interval 3
    timeout 3
    fall 2
    rise 2
    weight -60
}

vrrp_instance VI_DORIS {
    state BACKUP
    interface ens192
    virtual_router_id 136
    priority 150
    advert_int 1

    nopreempt

    authentication {
        auth_type PASS
        auth_pass ChangeMe123
    }

    unicast_src_ip 10.2.1.137

    unicast_peer {
        10.2.1.138
        10.2.1.139
    }

    virtual_ipaddress {
        10.2.1.136/24 dev ens192
    }

    track_script {
        chk_doris_nginx
    }
}
```

## 10.2 dw-02 配置

```conf
global_defs {
    router_id DW_DORIS_02
    enable_script_security
    script_user root
}

vrrp_script chk_doris_nginx {
    script "/etc/keepalived/check_doris_nginx.sh"
    interval 3
    timeout 3
    fall 2
    rise 2
    weight -60
}

vrrp_instance VI_DORIS {
    state BACKUP
    interface ens192
    virtual_router_id 136
    priority 140
    advert_int 1

    nopreempt

    authentication {
        auth_type PASS
        auth_pass ChangeMe123
    }

    unicast_src_ip 10.2.1.138

    unicast_peer {
        10.2.1.137
        10.2.1.139
    }

    virtual_ipaddress {
        10.2.1.136/24 dev ens192
    }

    track_script {
        chk_doris_nginx
    }
}
```

## 10.3 dw-03 配置

```conf
global_defs {
    router_id DW_DORIS_03
    enable_script_security
    script_user root
}

vrrp_script chk_doris_nginx {
    script "/etc/keepalived/check_doris_nginx.sh"
    interval 3
    timeout 3
    fall 2
    rise 2
    weight -60
}

vrrp_instance VI_DORIS {
    state BACKUP
    interface ens192
    virtual_router_id 136
    priority 130
    advert_int 1

    nopreempt

    authentication {
        auth_type PASS
        auth_pass ChangeMe123
    }

    unicast_src_ip 10.2.1.139

    unicast_peer {
        10.2.1.137
        10.2.1.138
    }

    virtual_ipaddress {
        10.2.1.136/24 dev ens192
    }

    track_script {
        chk_doris_nginx
    }
}
```

说明：

1. 三台均设置为 BACKUP。
2. 通过优先级确定正常情况下的主节点。
3. 使用 `nopreempt`，避免恢复后自动抢占 VIP。
4. `weight -60` 用于 Nginx/FE 检查失败时降低节点优先级。
5. 三台节点的认证密码必须相同。
6. VRRP 单播对端只配置另外两台节点。

注意：以上配置属于初始模板。正式上线前应在隔离测试窗口验证 Keepalived 版本对 `nopreempt`、健康检查权重和单播配置的行为，并确认优先级变化能够触发预期切换。

# 11. 启动 Keepalived

## 11.1 检查配置

三台分别执行：

```bash
keepalived -t -f /etc/keepalived/keepalived.conf
```

如果当前版本不支持该检查参数，使用服务日志和配置校验方式确认。

## 11.2 启动服务

建议先启动 dw-01，再启动 dw-02、dw-03。

```bash
systemctl enable keepalived

systemctl restart keepalived

systemctl status keepalived --no-pager
```

## 11.3 检查 VIP

三台执行：

```bash
ip addr show ens192
```

正常情况下只有一台机器存在：

```text
10.2.1.136/24
```

查看状态：

```bash
journalctl -u keepalived -n 100 --no-pager
```

# 12. 配置 DNS

在企业 DNS 管理平台增加：

| 记录类型 | 主机记录 | 记录值 |
|---|---|---|
| A | doris | 10.2.1.136 |

完整域名：

```text
doris.topkey.com.tw
```

验证：

```bash
nslookup doris.topkey.com.tw
```

应解析到：

```text
10.2.1.136
```

# 13. 高可用测试

## 13.1 正常连接测试

客户端执行：

```bash
mysql -h 10.2.1.136 -P 9030 -u root -p
```

或者：

```bash
mysql -h doris.topkey.com.tw -P 9030 -u root -p
```

执行：

```sql
SELECT VERSION();
SHOW FRONTENDS;
```

## 13.2 VIP 漂移测试

确认 dw-01 当前持有 VIP。

在 dw-01 执行：

```bash
systemctl stop keepalived
```

在其他节点检查：

```bash
ip addr show ens192
```

预期 VIP 漂移至 dw-02。

恢复：

```bash
systemctl start keepalived
```

由于配置了 `nopreempt`，恢复后的 dw-01 不应自动抢回 VIP。

## 13.3 Nginx 故障测试

在当前 MASTER 节点执行：

```bash
systemctl stop nginx
```

观察 Keepalived 健康检查和 VIP 是否切换。

恢复：

```bash
systemctl start nginx
```

## 13.4 FE 后端故障测试

在维护窗口模拟单台 FE 不可用，验证代理是否能够将新连接转发到其他正常 FE。

注意：

- Nginx 默认 `max_fails` 是被动失败检测。
- 已建立 TCP 连接不会自动迁移。
- 客户端必须具备断线重连能力。
- 应进一步验证全部 FE 不可用时 VIP 是否能够按预期处理。

## 13.5 验收记录

| 测试项目 | 预期结果 | 实际结果 |
|---|---|---|
| 三节点 Nginx 启动 | 全部正常 | |
| Stream TCP 代理 | SQL 可连接 | |
| VIP 正常绑定 | 仅一台持有 | |
| MASTER 故障 | VIP 自动漂移 | |
| Nginx 故障 | 健康检查触发切换 | |
| 单台 FE 故障 | 新连接可用 | |
| DNS 解析 | 指向 VIP | |
| SQL 查询 | 正常返回 | |
| 恢复后行为 | 符合 nopreempt 策略 | |

# 14. 运维常用命令

## 14.1 Nginx

```bash
nginx -v
nginx -V
nginx -t
nginx -T

systemctl status nginx
systemctl restart nginx
systemctl reload nginx

journalctl -u nginx -n 100 --no-pager
```

## 14.2 Keepalived

```bash
keepalived --version

systemctl status keepalived
systemctl restart keepalived
systemctl stop keepalived
systemctl start keepalived

journalctl -u keepalived -n 100 --no-pager
```

## 14.3 VIP

```bash
ip addr show ens192

ip route

ss -lntp | grep 9030
```

## 14.4 TCP 连通性

```bash
nc -zv 10.2.1.137 9030
nc -zv 10.2.1.138 9030
nc -zv 10.2.1.139 9030
nc -zv 10.2.1.136 9030
```

# 15. 生产上线注意事项

1. Nginx 三节点版本必须统一。
2. Stream 模块必须与 Nginx 主程序版本兼容。
3. Keepalived 三节点配置必须一致，除节点 IP、router_id、priority 外，不得出现不一致。
4. VIP 必须确保没有被其他设备占用。
5. VRRP 协议 112 必须在网络中放行。
6. 客户端仅开放必要的 TCP 9030 访问权限。
7. 不建议将 Doris FE HTTP、RPC、EditLog 端口通过此 VIP 暴露给普通业务客户端。
8. 数据库账号应遵循最小权限原则。
9. 不建议使用 root 账号作为生产业务连接账号。
10. Nginx Stream 是 TCP 连接级代理，不是 SQL 语句级负载均衡。
11. VIP 漂移只能解决入口节点故障，不能替代 Doris FE 集群自身的高可用能力。
12. 建议生产 JDBC 配置连接超时、Socket 超时和断线重连策略。
13. 应将 Nginx、Keepalived 日志纳入企业统一日志平台。

---

# 16. 最终架构

```text
                  业务系统
                     |
                     |
             doris.topkey.com.tw
                     |
              VIP 10.2.1.136
                     |
             Keepalived VRRP
                     |
          +----------+----------+
          |          |          |
        dw-01      dw-02      dw-03
      10.2.1.137 10.2.1.138 10.2.1.139
          |          |          |
       Nginx       Nginx      Nginx
       Stream      Stream     Stream
          |          |          |
          +----------+----------+
                     |
              Doris FE SQL
                     |
          +----------+----------+
          |          |          |
         FE         FE         FE
          |          |          |
         BE         BE         BE
```

**建设完成标准：**

业务系统统一使用 `doris.topkey.com.tw:9030` 连接 Doris；入口节点通过 Keepalived 实现高可用，Nginx Stream 将 TCP 连接分发至 Doris FE 集群。
