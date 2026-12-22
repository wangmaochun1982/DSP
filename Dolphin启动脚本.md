这个脚本支持：

```bash
dolphinscheduler-daemon.sh start master-server
dolphinscheduler-daemon.sh start worker-server
dolphinscheduler-daemon.sh start api-server
dolphinscheduler-daemon.sh start alert-server

```

停止也支持对应的 stop 命令。

建议不要再使用之前的 start-all.sh 配置，改为 systemd 直接调用这个守护脚本。

1. 先确认运行目录权限
执行：
```bash
chown -R dolphinscheduler:dolphinscheduler /opt/dolphinscheduler-dist
```

注意：如果目录内有你特意设置的其他属主文件，先检查再执行递归修改。你目前顶层目录已经属于 dolphinscheduler，通常不需要再次递归 chown。

检查 PID 文件：
```bash
ls -l /opt/dolphinscheduler-dist/{master-server,worker-server,api-server,alert-server}/pid
```

2. 创建 systemd 服务
使用 root 执行：
```bash
cat > /etc/systemd/system/dolphinscheduler.service <<'EOF'
[Unit]
Description=Apache DolphinScheduler 3.4.3
After=network-online.target zookeeper.service
Wants=network-online.target
Requires=zookeeper.service

[Service]
Type=oneshot
RemainAfterExit=yes

User=dolphinscheduler
Group=dolphinscheduler
WorkingDirectory=/opt/dolphinscheduler-dist

ExecStart=/bin/bash -c '\
/opt/dolphinscheduler-dist/bin/dolphinscheduler-daemon.sh start master-server && \
/opt/dolphinscheduler-dist/bin/dolphinscheduler-daemon.sh start worker-server && \
/opt/dolphinscheduler-dist/bin/dolphinscheduler-daemon.sh start api-server && \
/opt/dolphinscheduler-dist/bin/dolphinscheduler-daemon.sh start alert-server'

ExecStop=/bin/bash -c '\
/opt/dolphinscheduler-dist/bin/dolphinscheduler-daemon.sh stop alert-server; \
/opt/dolphinscheduler-dist/bin/dolphinscheduler-daemon.sh stop api-server; \
/opt/dolphinscheduler-dist/bin/dolphinscheduler-daemon.sh stop worker-server; \
/opt/dolphinscheduler-dist/bin/dolphinscheduler-daemon.sh stop master-server'

TimeoutStartSec=180
TimeoutStopSec=180

[Install]
WantedBy=multi-user.target
EOF

```
3. 重新加载 systemd

```bash
systemctl daemon-reload

systemctl enable dolphinscheduler.service
```

4. 当前进程切换注意事项
你现在 API 和 Worker 是 root 启动的，不能直接执行 systemctl start，否则可能发生 PID 文件冲突。

先安排维护窗口，确认没有正在运行的工作流任务，然后执行：
```bash
systemctl stop dolphinscheduler.service

```
由于之前的服务不是由 systemd 启动的，这条命令可能不会清理原有进程。

检查：
```bash
jps -l
```

确认四个 DolphinScheduler 服务进程全部退出后，再启动：
```bash
systemctl start dolphinscheduler.service
```

5. 验证结果
```bash
systemctl status dolphinscheduler.service

jps -l
```
ps -eo user:20,pid,args | grep -E \
'MasterServer|WorkerServer|ApiApplicationServer|AlertServer' | grep -v grep


四个服务都应该由 dolphinscheduler 用户运行。
