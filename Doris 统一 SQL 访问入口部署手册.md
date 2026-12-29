# Doris 统一 SQL 访问入口部署手册

## 第一阶段：安装 Nginx Stream + Keepalived

### 1. 部署目标

在现有 Doris 三节点 FE + BE 集群上部署 Nginx Stream 和 Keepalived，为 Doris 提供统一 SQL 访问入口。

本阶段仅完成软件安装及基础环境准备，不修改 Doris FE/BE 配置。

### 1.1 现有服务器规划

| 主机 | IP 地址 | 网卡 | 部署组件 |
|---|---|---|---|
| dw-01 | 10.2.1.137 | ens192 | Nginx + Keepalived |
| dw-02 | 10.2.1.138 | ens192 | Nginx + Keepalived |
| dw-03 | 10.2.1.139 | ens192 | Nginx + Keepalived |

### 1.2 VIP 规划

| 项目 | 配置 |
|---|---|
| VIP | 10.2.1.136 |
| 网卡 | ens192 |
| 子网掩码 | 255.255.255.0 |
| 网关 | 10.2.1.254 |
| 统一域名 | doris.topkey.com.tw |
| SQL 端口 | 9030 |

VIP 已确认未被占用。

### 1.3 整体架构

```text
                 业务应用 / 数据分析工具
                           |
                           |
                 doris.topkey.com.tw
                    10.2.1.136:9030
                           |
                           |
                    Keepalived VIP
                           |
                    Nginx Stream
                           |
                 Doris FE TCP 代理
                    /     |     \
                   /      |      \
                  v       v       v
                FE-01   FE-02   FE-03
                137     138     139
```

---

# 2. 第一阶段实施范围

本阶段完成以下工作：

1. 三台服务器安装 Nginx。
2. 安装 Nginx Stream 模块。
3. 安装 Keepalived。
4. 检查 Nginx Stream 模块。
5. 创建 Stream 配置目录。
6. 配置 VIP 非本地绑定。
7. 验证三台环境一致性。

本阶段暂不执行：

- 不配置 Nginx Doris 代理。
- 不配置 Keepalived VRRP。
- 不添加 VIP。
- 不启动 Keepalived。
- 不修改 Doris FE/BE 配置。
- 不修改 Doris 原有端口。

---

# 3. 安装软件

以下操作在三台服务器分别执行。

## 3.1 安装 Nginx、Stream 和 Keepalived

```bash
dnf install -y nginx nginx-mod-stream keepalived
```

说明：

| 软件包 | 用途 |
|---|---|
| nginx | Nginx 主程序 |
| nginx-mod-stream | Nginx TCP/UDP Stream 模块 |
| keepalived | VIP 高可用管理 |

## 3.2 检查软件版本

```bash
nginx -v

keepalived --version
```

检查安装的软件包：

```bash
rpm -qa | grep -E '^nginx|^keepalived'
```

确认三个软件包均已安装。

## 3.3 检查 Stream 模块文件

```bash
ls -l /usr/share/nginx/modules/
```

检查 Stream 模块配置：

```bash
ls -l /usr/share/nginx/modules/mod-stream.conf
```

如果存在，说明动态模块配置文件已经安装。

---

# 4. 配置 Nginx Stream 模块加载

## 4.1 检查 Nginx 主配置

```bash
grep -n "include.*modules" /etc/nginx/nginx.conf
```

如果已经存在：

```nginx
include /usr/share/nginx/modules/*.conf;
```

则无需重复添加。

如果不存在，在 `/etc/nginx/nginx.conf` 最前面的全局配置区域添加：

```nginx
include /usr/share/nginx/modules/*.conf;
```

注意：

- 必须放在 `http {}`、`events {}`、`stream {}` 等配置块之外。
- 不要重复添加。
- 不要修改现有 HTTP 服务配置。

## 4.2 创建 Stream 配置目录

```bash
mkdir -p /etc/nginx/stream.d
```

后续 Doris TCP 代理配置统一放在：

```text
/etc/nginx/stream.d/doris.conf
```

本阶段暂时不创建代理配置文件。

---

# 5. 配置 VIP 非本地绑定

由于三台服务器都需要提前启动 Nginx，但 VIP 同一时间只属于一台服务器，因此需要允许 Nginx 绑定尚未配置在本机网卡上的 VIP。

三台服务器分别执行：

## 5.1 创建 sysctl 配置

```bash
cat > /etc/sysctl.d/99-doris-vip.conf <<'EOF'
net.ipv4.ip_nonlocal_bind = 1
EOF
```

## 5.2 应用配置

```bash
sysctl --system
```

## 5.3 检查配置

```bash
sysctl net.ipv4.ip_nonlocal_bind
```

预期结果：

```text
net.ipv4.ip_nonlocal_bind = 1
```

说明：

该参数允许应用程序绑定非本地 IP 地址。

后续 Nginx 可以提前监听：

```text
10.2.1.136:9030
```

即使当前服务器尚未持有 VIP，也可以正常启动 Nginx。

---

# 6. 暂不启动 Keepalived

本阶段不启动 Keepalived。

暂时不要执行：

```bash
systemctl start keepalived
```

也不要配置 VIP。

待下一阶段完成 Nginx TCP 代理配置后，再统一配置 Keepalived。

---

# 7. 第一阶段验收

三台服务器分别执行以下命令：

## 7.1 软件版本

```bash
nginx -v

keepalived --version
```

## 7.2 软件包

```bash
rpm -qa | grep -E '^nginx|^keepalived'
```

## 7.3 Stream 模块

```bash
ls -l /usr/share/nginx/modules/

grep -n "include.*modules" /etc/nginx/nginx.conf
```

## 7.4 VIP 绑定参数

```bash
sysctl net.ipv4.ip_nonlocal_bind
```

## 7.5 配置目录

```bash
ls -ld /etc/nginx/stream.d
```

---

# 8. 第一阶段验收标准

| 检查项目 | 验收要求 |
|---|---|
| Nginx | 安装成功 |
| Stream 模块 | 模块文件存在 |
| Stream 加载配置 | 已加载或确认无需重复配置 |
| Keepalived | 安装成功 |
| Stream 目录 | `/etc/nginx/stream.d` 已创建 |
| VIP 非本地绑定 | `ip_nonlocal_bind = 1` |
| Doris FE | 原有服务正常 |
| Doris BE | 原有服务正常 |
| Keepalived | 暂不启动 |

---

# 9. 下一阶段规划

第一阶段验收完成后，进入第二阶段：

**Nginx Stream Doris TCP 代理配置**

主要工作：

1. 配置三个 FE 的 TCP 后端。
2. 配置 Nginx 监听 `10.2.1.136:9030`。
3. 配置连接超时及负载均衡。
4. 检查 Nginx 配置。
5. 启动 Nginx。
6. 验证代理服务。

后续再进入第三阶段：

**Keepalived 三节点 VIP 高可用配置**

最终实现：

```text
统一访问地址：

doris.topkey.com.tw:9030

VIP：

10.2.1.136

后端 FE：

10.2.1.137:9030
10.2.1.138:9030
10.2.1.139:9030
```
