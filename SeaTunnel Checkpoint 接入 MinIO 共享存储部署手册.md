# SeaTunnel Checkpoint 接入 MinIO 共享存储（RPM 安装版）

## 01. 环境规划

### 1.1 SeaTunnel 节点

| IP | SeaTunnel 角色 |
|---|---|
| 10.2.1.137 | Master01 |
| 10.2.1.138 | Master02、Worker01 |
| 10.2.1.139 | Worker02 |

### 1.2 MinIO 节点

| IP | MinIO 数据目录 | API | Console |
|---|---|---|---|
| 10.2.1.137 | /data/minio | 9000 | 9001 |
| 10.2.1.138 | /data/minio | 9000 | 9001 |
| 10.2.1.139 | /data/minio | 9000 | 9001 |

每台服务器一块独立数据盘。

### 1.3 软件安装方式

MinIO 使用 RPM 安装，不使用 `/opt/minio`。

| 项目 | 路径 |
|---|---|
| MinIO 可执行文件 | 通过 `which minio` 确认 |
| RPM 文件清单 | `rpm -ql minio` |
| systemd 服务 | 通过 `systemctl cat minio` 确认 |
| MinIO 环境配置 | `/etc/default/minio` |
| MinIO 数据 | `/data/minio` |
| 策略文件 | `/etc/minio/seatunnel-policy.json` |
| SeaTunnel 配置 | `/opt/seatunnel/config/seatunnel.yaml` |

---

## 02. 检查 MinIO 安装情况

三台服务器分别执行。

### 2.1 查看版本

```bash
minio --version
```

### 2.2 查看程序路径

```bash
which minio
```

### 2.3 查看 RPM 文件

```bash
rpm -ql minio
```

### 2.4 查看 systemd 服务

```bash
systemctl cat minio
```

### 2.5 查看环境配置

```bash
ls -l /etc/default/minio
```

注意：如果 RPM 安装包使用了不同的服务文件或环境配置路径，以 `rpm -ql minio` 和 `systemctl cat minio` 的结果为准。

---

## 03. 检查 MinIO 数据目录

三台服务器分别执行：

```bash
lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS
df -hT /data
ls -ld /data/minio
```

确认 `/data` 已挂载到实际数据盘。

确认 MinIO 运行用户：

```bash
systemctl cat minio
```

查看服务中的 `User` 和 `Group` 配置，再检查目录权限：

```bash
ls -ld /data/minio
```

不要未经检查就修改 MinIO 数据目录所有者。

---

## 04. 检查 MinIO 集群

先确认三台 MinIO 已按照有效的分布式拓扑启动。

注意：三台服务器各自安装 RPM，不代表已经组成一个 MinIO 集群。

需要使用 MinIO Client（mc）。

检查：

```bash
mc --version
```

如果尚未安装 `mc`，需要单独安装 MinIO Client。

在 137 配置访问别名：

```bash
mc alias set minio \
  http://10.2.1.137:9000 \
  admin \
  '你的MinIO管理员密码'
```

查看集群状态：

```bash
mc admin info minio
```

确认实际节点、磁盘和在线状态。

**重要：三节点单盘方案的纠删码集合、读写仲裁和节点故障容错必须实际验证。不能因为三台服务都启动就认定具备 HA 能力。**

---

## 05. 创建 Checkpoint Bucket

在 137 执行。

### 5.1 查看 Bucket

```bash
mc ls minio/
```

### 5.2 创建 Bucket

```bash
mc mb minio/seatunnel-checkpoint
```

如果 Bucket 已存在，不需要重复创建。

### 5.3 检查

```bash
mc ls minio/
```

预期存在：

```text
seatunnel-checkpoint/
```

---

## 06. 创建 SeaTunnel 专用账号

不建议长期使用 MinIO 管理员账号访问 Checkpoint。

### 6.1 创建账号

```bash
mc admin user add minio seatunnel '替换为强密码'
```

账号规划：

```text
Access Key: seatunnel
Secret Key: 自定义强密码
```

### 6.2 创建策略文件

先创建策略目录：

```bash
mkdir -p /etc/minio
```

创建策略：

```bash
vi /etc/minio/seatunnel-policy.json
```

内容：

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": [
        "s3:ListBucket",
        "s3:GetBucketLocation"
      ],
      "Resource": [
        "arn:aws:s3:::seatunnel-checkpoint"
      ]
    },
    {
      "Effect": "Allow",
      "Action": [
        "s3:PutObject",
        "s3:GetObject",
        "s3:DeleteObject"
      ],
      "Resource": [
        "arn:aws:s3:::seatunnel-checkpoint/*"
      ]
    }
  ]
}
```



### 6.3 创建策略

```bash
mc admin policy create minio seatunnel-checkpoint-rw \
  /etc/minio/seatunnel-policy.json
```

### 6.4 绑定账号

```bash
mc admin policy attach minio seatunnel-checkpoint-rw \
  --user seatunnel
```

### 6.5 检查账号

```bash
mc admin user info minio seatunnel
```

---

## 07. 测试 MinIO 对象读写

配置 SeaTunnel 专用账号别名：

```bash
mc alias set seatunnel-minio \
  http://10.2.1.137:9000 \
  seatunnel \
  'SeaTunnel账号密码'
```

创建测试文件：

```bash
echo "SeaTunnel MinIO Checkpoint Test" \
  > /tmp/minio-test.txt
```

上传：

```bash
mc cp /tmp/minio-test.txt \
  seatunnel-minio/seatunnel-checkpoint/test/minio-test.txt
```

查看：

```bash
mc ls seatunnel-minio/seatunnel-checkpoint/test/
```

下载：

```bash
mc cp \
  seatunnel-minio/seatunnel-checkpoint/test/minio-test.txt \
  /tmp/minio-test-download.txt
```

验证：

```bash
cat /tmp/minio-test-download.txt
```

删除测试对象：

```bash
mc rm \
  seatunnel-minio/seatunnel-checkpoint/test/minio-test.txt
```

---

## 08. 检查 SeaTunnel S3A 依赖

三台 SeaTunnel 节点分别执行：

```bash
ls -lh /opt/seatunnel/lib/ | grep -Ei 'hadoop|aws|s3'
```

检查 Hadoop S3A 相关依赖。

常见组件：

```text
hadoop-common
hadoop-aws
aws-java-sdk-bundle
```

实际版本必须与当前 SeaTunnel 发行包兼容。

不要随意混入不同 Hadoop 版本的 JAR。

---

## 09. 配置 SeaTunnel Checkpoint

配置文件：

```bash
vi /opt/seatunnel/config/seatunnel.yaml
```

参考配置：

```yaml
seatunnel:
  engine:
    checkpoint:
      interval: 10000
      timeout: 60000
      storage:
        type: hdfs
        max-retained: 3
        plugin-config:
          namespace: /seatunnel/checkpoint/
          storage.type: s3
          s3.bucket: s3a://seatunnel-checkpoint

          fs.s3a.endpoint: http://10.2.1.137:9000
          fs.s3a.path.style.access: true

          fs.s3a.access.key: seatunnel
          fs.s3a.secret.key: YOUR_SECRET_KEY

          fs.s3a.aws.credentials.provider: org.apache.hadoop.fs.s3a.SimpleAWSCredentialsProvider
```


```yaml

seatunnel:
  engine:
    classloader-cache-mode: true
    history-job-expire-minutes: 1440
    backup-count: 1
    queue-type: blockingqueue
    print-execution-info-interval: 60
    print-job-metrics-info-interval: 60

    slot-service:
      dynamic-slot: true

    checkpoint:
      interval: 10000
      timeout: 60000
      storage:
        type: hdfs
        max-retained: 3
        plugin-config:
          namespace: /seatunnel/checkpoint/
          storage.type: s3
          s3.bucket: s3a://seatunnel-checkpoint
          fs.s3a.endpoint: http://10.2.1.137:9000
          fs.s3a.path.style.access: true
          fs.s3a.access.key: seatunnel
          fs.s3a.secret.key: YOUR_MINIO_SECRET_KEY
          fs.s3a.aws.credentials.provider: org.apache.hadoop.fs.s3a.SimpleAWSCredentialsProvider

    telemetry:
      metric:
        enabled: false
      logs:
        scheduled-deletion-enable: true

    http:
      enable-http: true
      port: 8080
      enable-dynamic-port: false
      # enable-basic-auth: true
      # basic-auth-username: admin
      # basic-auth-password: CHANGE_THIS_PASSWORD
```

注意：

1. 以上是配置参考，正式使用前必须核对当前 SeaTunnel 版本的官方配置结构。
2. 不要覆盖原有 Master、Worker、Hazelcast 等配置。
3. 三台节点需要使用一致的 Checkpoint 配置。
4. Secret Key 不要提交到 Git。
5. Endpoint 暂时使用 137 进行测试，不具备故障自动切换能力。

---

## 10. 三台 SeaTunnel 配置同步

先备份原配置。

在 137 执行：

```bash
cp /opt/seatunnel/config/seatunnel.yaml \
   /opt/seatunnel/config/seatunnel.yaml.bak
```

同步到另外两台：

```bash
scp /opt/seatunnel/config/seatunnel.yaml \
  root@10.2.1.138:/opt/seatunnel/config/

scp /opt/seatunnel/config/seatunnel.yaml \
  root@10.2.1.139:/opt/seatunnel/config/
```

检查三台配置一致。

---

## 11. 三台访问 MinIO 测试

三台分别执行：

```bash
curl -I http://10.2.1.137:9000
```

HTTP 403 可能是匿名访问被拒绝，不一定代表网络不通。

还需要使用 SeaTunnel 专用账号测试 Bucket 读写。

---

## 12. Checkpoint 验收测试

### 12.1 启动长时间运行测试任务

选择支持 Checkpoint 的持续运行任务。

### 12.2 检查 Checkpoint 对象

```bash
mc ls --recursive \
  seatunnel-minio/seatunnel-checkpoint/
```

### 12.3 检查 SeaTunnel 日志

```bash
find /opt/seatunnel -type f -name '*.log'
```

查看：

```bash
grep -RiE 'checkpoint|s3a|hdfs|exception|error' \
  /opt/seatunnel/logs/ 2>/dev/null | tail -100
```

重点检查：

- Checkpoint 是否成功提交。
- S3A 是否成功连接。
- 是否出现 AccessDenied。
- 是否出现 NoClassDefFoundError。
- 是否出现 ClassNotFoundException。
- 是否出现 Checkpoint timeout。

---

## 13. MinIO 节点故障测试

在测试前先确认集群状态正常，并上传测试对象。

```bash
echo "before-failure" > /tmp/failure-test.txt

mc cp /tmp/failure-test.txt \
  seatunnel-minio/seatunnel-checkpoint/failure-test.txt
```

停止 139 MinIO：

```bash
systemctl stop minio
```

在 137 检查：

```bash
mc admin info minio
```

尝试读取：

```bash
mc cp \
  seatunnel-minio/seatunnel-checkpoint/failure-test.txt \
  /tmp/failure-test-download.txt
```

尝试写入：

```bash
echo "after-failure" > /tmp/failure-after.txt

mc cp /tmp/failure-after.txt \
  seatunnel-minio/seatunnel-checkpoint/failure-after.txt
```

记录实际结果。

恢复 139：

```bash
systemctl start minio
systemctl status minio --no-pager
```

在 137 再次检查：

```bash
mc admin info minio
```

确认节点恢复及对象读写情况。

再重复测试 138。

注意：如果节点故障后无法正常读写，说明当前拓扑不能满足对应故障场景，不得作为高可用共享存储使用。

---

## 14. SeaTunnel Worker 故障恢复测试

MinIO 测试通过后再进行。

1. 启动支持 Checkpoint 的持续运行任务。
2. 确认已经成功生成多次 Checkpoint。
3. 确认 MinIO 中能看到 Checkpoint 对象。
4. 停止 Worker02。
5. 观察 Master 是否检测到 Worker 离线。
6. 检查任务是否能够从 Checkpoint 恢复。
7. 检查 Source 是否重复读取。
8. 检查 Sink 是否重复写入。
9. 恢复 Worker02。
10. 再次检查任务运行状态。

如果使用 systemd 管理 Worker，先通过以下命令确认实际服务名称：

```bash
systemctl list-units --type=service | grep -i seatunnel
```

不要直接假设服务名称为 `seatunnel-worker`。

---

## 15. 日常运维命令

### MinIO 服务状态

```bash
systemctl status minio
```

### MinIO 实时日志

```bash
journalctl -u minio -f
```

### MinIO 集群状态

```bash
mc admin info minio
```

### Bucket 列表

```bash
mc ls minio/
```

### Checkpoint 对象列表

```bash
mc ls --recursive \
  seatunnel-minio/seatunnel-checkpoint/
```

### SeaTunnel 日志

```bash
grep -RiE 'checkpoint|s3a|exception|error' \
  /opt/seatunnel/logs/ 2>/dev/null | tail -100
```

---

## 16. 最终验收清单

### MinIO

- [ ] 三台 MinIO RPM 版本一致。
- [ ] 三台 MinIO 服务正常。
- [ ] 三台已经组成有效分布式集群。
- [ ] Bucket 创建成功。
- [ ] SeaTunnel 专用账号创建成功。
- [ ] Bucket 读写权限正常。
- [ ] 三台均可访问 Bucket。
- [ ] 节点故障测试完成。
- [ ] 节点恢复测试完成。

### SeaTunnel

- [ ] SeaTunnel 版本确认。
- [ ] S3A 依赖检查完成。
- [ ] 三台配置一致。
- [ ] Checkpoint 配置符合当前版本。
- [ ] Checkpoint 成功生成。
- [ ] MinIO 中能看到 Checkpoint 对象。
- [ ] Worker 故障恢复测试完成。
- [ ] 数据重复及丢失情况验证完成。

**最终目标：SeaTunnel 三节点能够访问同一个 MinIO Checkpoint 存储，并在经过验证的故障条件下恢复任务状态。**
