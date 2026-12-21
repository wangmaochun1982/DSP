# DolphinScheduler Nginx 反向代理部署文档

## 1. 部署规划

### 1.1 服务器信息

| 项目 | 配置 |
|---|---|
| 服务器 IP | 10.2.1.139 |
| 操作系统 | Rocky Linux 9.x |
| DolphinScheduler | 3.4.3 |
| DolphinScheduler 安装目录 | `/opt/dolphinscheduler-dist` |
| DolphinScheduler 访问端口 | 12345 |
| Nginx 访问端口 | 80 |
| 访问域名 | `dsp.keentech-xm.com` |

### 1.2 部署架构

```text
浏览器
  |
  | http://dsp.keentech-xm.com
  |
  v
10.2.1.139
  |
  +---- Nginx :80
          |
          | 反向代理
          |
          v
     127.0.0.1:12345
          |
          v
     DolphinScheduler
```

### 1.3 访问地址

部署完成后：

| 访问地址 | 用途 |
|---|---|
| `http://dsp.keentech-xm.com` | 系统首页 |
| `http://dsp.keentech-xm.com/dolphinscheduler/ui/` | DolphinScheduler 页面 |
| `http://10.2.1.139:12345/dolphinscheduler/ui/` | 原始直连地址 |

说明：初期先使用 HTTP 验证反向代理，HTTPS 后续配置正式证书。

---

## 2. 部署前检查

以下操作在 `10.2.1.139` 上使用 root 用户执行。

### 2.1 检查操作系统

```bash
cat /etc/redhat-release
```

### 2.2 检查 DolphinScheduler 端口

```bash
ss -lntp | grep 12345
```

正常情况下应看到 12345 端口处于 LISTEN 状态。

### 2.3 检查 DolphinScheduler 页面

```bash
curl -I http://127.0.0.1:12345/dolphinscheduler/ui/
```

如果本机访问失败，先检查 DolphinScheduler API Server，不要继续配置 Nginx。

### 2.4 检查 80 端口

```bash
ss -lntp | grep ':80 '
```

如果已有其他服务占用 80 端口，需要先确认用途。

---

## 3. 安装 Nginx

### 3.1 安装 EPEL 仓库

```bash
dnf install -y epel-release
```

### 3.2 安装 Nginx

```bash
dnf install -y nginx
```

### 3.3 查看版本

```bash
nginx -v
```

### 3.4 设置开机启动

```bash
systemctl enable nginx
```

暂时先不启动，完成配置后再统一启动。

---

## 4. 配置 Nginx 反向代理

### 4.1 创建配置文件

```bash
vi /etc/nginx/conf.d/dolphinscheduler.conf
```

写入以下配置：

```nginx
server {
    listen 80;
    server_name dsp.keentech-xm.com;

    # 日志
    access_log /var/log/nginx/dolphinscheduler_access.log;
    error_log  /var/log/nginx/dolphinscheduler_error.log;

    # 首页自动跳转
    location = / {
        return 302 /dolphinscheduler/ui/;
    }

    # DolphinScheduler 反向代理
    location /dolphinscheduler/ {

        proxy_pass http://127.0.0.1:12345;

        # 请求头
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;

        # HTTP 代理协议
        proxy_http_version 1.1;

        # WebSocket 支持
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";

        # 超时配置
        proxy_connect_timeout 60s;
        proxy_send_timeout 300s;
        proxy_read_timeout 300s;

        # 上传文件大小
        client_max_body_size 100m;
    }
}
```

注意：

`proxy_pass http://127.0.0.1:12345;` 后面不加额外路径，保留原始 `/dolphinscheduler/` 请求路径。

例如：

```text
外部请求：
http://dsp.keentech-xm.com/dolphinscheduler/ui/

内部转发：
http://127.0.0.1:12345/dolphinscheduler/ui/
```

这样不会破坏 DolphinScheduler 原有的页面和 API 路径。

### 4.2 检查配置

```bash
nginx -t
```

正常应显示：

```text
syntax is ok
test is successful
```

---

## 5. SELinux 配置

Rocky Linux 默认可能启用 SELinux。

查看状态：

```bash
getenforce
```

如果返回 `Enforcing`，执行：

```bash
setsebool -P httpd_can_network_connect 1
```

该设置允许 Nginx 连接本机后端服务。

不建议为了配置反向代理直接关闭 SELinux。

---

## 6. 启动 Nginx

### 6.1 启动服务

```bash
systemctl start nginx
```

### 6.2 设置开机启动

```bash
systemctl enable nginx
```

### 6.3 查看运行状态

```bash
systemctl status nginx
```

### 6.4 检查监听端口

```bash
ss -lntp | grep ':80 '
```

---

## 7. 防火墙配置

查看 firewalld 状态：

```bash
systemctl status firewalld
```

如果防火墙正在运行，开放 HTTP 端口：

```bash
firewall-cmd --permanent --add-service=http
firewall-cmd --reload
```

检查规则：

```bash
firewall-cmd --list-services
```

初期不要关闭 DolphinScheduler 原来的 12345 端口，等反向代理验证成功后，再考虑限制该端口的外部访问范围。

---

## 8. DNS 域名配置

在企业 DNS 中配置：

| 记录类型 | 主机记录 | 记录值 |
|---|---|---|
| A | dsp | 10.2.1.139 |

最终域名：

```text
dsp.keentech-xm.com
```

检查 DNS 解析：

```bash
nslookup dsp.keentech-xm.com
```

预期解析地址：

```text
10.2.1.139
```

如果 DNS 已经正确指向该 IP，不需要重复修改。

---

## 9. 访问测试

### 9.1 本机测试 Nginx

```bash
curl -I http://127.0.0.1/
```

预期返回：

```text
HTTP/1.1 302 Moved Temporarily
Location: /dolphinscheduler/ui/
```

### 9.2 测试反向代理

```bash
curl -I http://127.0.0.1/dolphinscheduler/ui/
```

### 9.3 测试域名

```bash
curl -I http://dsp.keentech-xm.com/
```

### 9.4 浏览器访问

```text
http://dsp.keentech-xm.com
```

正常情况下会自动跳转到：

```text
http://dsp.keentech-xm.com/dolphinscheduler/ui/
```

并显示 DolphinScheduler 登录页面。

---

## 10. 日常维护

### 10.1 检查 Nginx

```bash
systemctl status nginx
```

### 10.2 重载 Nginx 配置

修改配置后：

```bash
nginx -t && systemctl reload nginx
```

### 10.3 重启 Nginx

```bash
systemctl restart nginx
```

### 10.4 查看访问日志

```bash
tail -f /var/log/nginx/dolphinscheduler_access.log
```

### 10.5 查看错误日志

```bash
tail -f /var/log/nginx/dolphinscheduler_error.log
```

### 10.6 查看 Nginx 服务日志

```bash
journalctl -u nginx -f
```

---

## 11. 故障排查

| 现象 | 排查方向 |
|---|---|
| 502 Bad Gateway | 检查 DolphinScheduler 是否监听 12345 |
| 403 Forbidden | 检查 Nginx 配置、文件权限及 SELinux |
| 404 Not Found | 检查 `/dolphinscheduler/` 路径是否保留 |
| 页面能打开但接口报错 | 检查浏览器 F12 Network 请求路径及返回状态 |
| 域名无法访问 | 检查 DNS、防火墙及 80 端口 |
| Nginx 启动失败 | 执行 `nginx -t` 并查看错误日志 |

### 502 排查命令

```bash
curl -I http://127.0.0.1:12345/dolphinscheduler/ui/

ss -lntp | grep 12345

tail -n 100 /var/log/nginx/dolphinscheduler_error.log
```

---

## 12. 后续 HTTPS 规划

当前先完成 HTTP 反向代理。

后续取得正式 SSL 证书后，再增加：

```text
https://dsp.keentech-xm.com
```

Nginx HTTPS 入口规划：

| 项目 | 配置 |
|---|---|
| HTTPS 端口 | 443 |
| 域名 | dsp.keentech-xm.com |
| SSL 证书 | 企业正式证书 |
| 后端服务 | 127.0.0.1:12345 |

证书文件建议统一存放：

```text
/etc/nginx/ssl/
```

证书配置完成后，再将 HTTP 访问重定向至 HTTPS。

---

## 13. 最终部署结果

| 项目 | 最终配置 |
|---|---|
| Nginx | 已安装 |
| Nginx 配置目录 | `/etc/nginx/conf.d/` |
| Nginx 日志目录 | `/var/log/nginx/` |
| DolphinScheduler | 保持原有部署 |
| 后端端口 | 12345 |
| 代理端口 | 80 |
| 访问域名 | `dsp.keentech-xm.com` |
| HTTPS | 后续配置 |

**本阶段原则：只增加 Nginx 反向代理，不调整 DolphinScheduler 原有安装目录、数据库、Java 环境及服务端口。**
