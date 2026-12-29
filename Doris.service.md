 可以。我们把 Doris FE、BE 正式纳入 systemd 管理，以后统一使用：
systemctl start doris-fe
systemctl stop doris-fe
systemctl restart doris-fe
systemctl status doris-fe

systemctl start doris-be
systemctl stop doris-be
systemctl restart doris-be
systemctl status doris-be


按照目前三节点的部署约定，三台机器都使用相同的 Service 文件，不需要按 IP 分别编写。
- FE：/opt/doris/fe
- BE：/opt/doris/be
- FE 数据：/data/doris/fe/doris-meta
- BE 数据：/data/doris/be/storage
- 运行用户：doris:doris
- 启动方式：官方启动脚本加 --daemon
这里采用 Type=oneshot 配合 RemainAfterExit=yes，因为 Doris 启动脚本使用 --daemon，启动命令完成后 Java 进程会在后台运行。
一、创建 FE Service
三台机器都执行：

```bash
cat >/etc/systemd/system/doris-fe.service <<'EOF'
[Unit]
Description=Apache Doris Frontend (FE)
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes

User=doris
Group=doris
WorkingDirectory=/opt/doris/fe

ExecStartPre=/usr/bin/test -x /opt/doris/fe/bin/start_fe.sh
ExecStart=/opt/doris/fe/bin/start_fe.sh --daemon
ExecStop=/opt/doris/fe/bin/stop_fe.sh

TimeoutStartSec=300
TimeoutStopSec=300

LimitNOFILE=262144
LimitNPROC=65536
TasksMax=infinity

[Install]
WantedBy=multi-user.target
EOF
```

二、创建 BE Service
三台机器都执行：
```bash
cat >/etc/systemd/system/doris-be.service <<'EOF'
[Unit]
Description=Apache Doris Backend (BE)
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes

User=doris
Group=doris
WorkingDirectory=/opt/doris/be

ExecStartPre=/usr/bin/test -x /opt/doris/be/bin/start_be.sh
ExecStart=/opt/doris/be/bin/start_be.sh --daemon
ExecStop=/opt/doris/be/bin/stop_be.sh

TimeoutStartSec=300
TimeoutStopSec=300

LimitNOFILE=262144
LimitNPROC=65536
TasksMax=infinity

[Install]
WantedBy=multi-user.target
EOF
```

三、加载并检查 Service
三台机器执行：
systemctl daemon-reload


检查文件：
systemctl cat doris-fe
systemctl cat doris-be


四、检查旧的开机启动配置
之前曾经使用过 /opt/doris/fe/start.sh 和 /etc/rc.d/rc.local 启动 FE。

先检查：
grep -nEi 'doris|start_fe|start_be' /etc/rc.d/rc.local


如果存在旧的 FE/BE 启动命令，需要避免与 systemd 重复启动。确认后再清理旧配置。
五、启用开机自启动
先只设置开机自启动，不立即启动：
systemctl enable doris-fe
systemctl enable doris-be


检查：
systemctl is-enabled doris-fe
systemctl is-enabled doris-be


预期：
enabled
enabled


六、迁移现有进程到 systemd 管理
因为当前 FE/BE 可能已经在运行，不要直接执行 systemctl start，以免启动脚本重复启动进程。

建议先完成 Service 文件部署，再逐节点迁移。

以 dw-03 为例，先停止原有 FE：
su - doris -c '/opt/doris/fe/bin/stop_fe.sh'


确认旧进程退出：
pgrep -af 'PaloFe|fe.conf'


然后通过 systemd 启动：
systemctl start doris-fe
systemctl status doris-fe --no-pager


BE 同理：
su - doris -c '/opt/doris/be/bin/stop_be.sh'

systemctl start doris-be
systemctl status doris-be --no-pager


注意：上面是迁移示例，实际执行仍然按三节点滚动顺序进行，先恢复一台、验证正常，再操作下一台。
七、以后日常管理
操作	FE	BE
启动	systemctl start doris-fe	systemctl start doris-be
停止	systemctl stop doris-fe	systemctl stop doris-be
重启	systemctl restart doris-fe	systemctl restart doris-be
状态	systemctl status doris-fe	systemctl status doris-be
开机启动	systemctl enable doris-fe	systemctl enable doris-be
取消开机启动	systemctl disable doris-fe	systemctl disable doris-be
补充说明： 这种 oneshot 模式下，systemctl status 显示 active (exited) 是正常的，它表示启动脚本执行成功，并不代表 systemd 正在直接监控 Doris Java 进程。Doris 进程是否真正存活，还要结合 pgrep、日志和集群状态检查。

建议下一步先在 dw-01 创建两个 Service 文件并检查，不要三台同时迁移。等确认启动、停止都正常后，再按同样方式部署到 dw-02、dw-03。
