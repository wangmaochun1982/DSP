# SeaTunnel Checkpoint 接入 MinIO 共享存储部署手册

## 01. 项目部署规划

### 1.1 SeaTunnel 节点规划

| IP | SeaTunnel 角色 | 其他服务 |
|---|---|---|
| 10.2.1.137 | Master01 | Doris、MinIO |
| 10.2.1.138 | Master02、Worker01 | DolphinScheduler、MinIO |
| 10.2.1.139 | Worker02 | MinIO |

### 1.2 MinIO 节点规划

| IP | MinIO 角色 | 数据目录 | API 端口 | Console 端口 |
|---|---|---|---|---|
| 10.2.1.137 | MinIO 节点 1 | /data/minio | 9000 | 9001 |
| 10.2.1.138 | MinIO 节点 2 | /data/minio | 9000 | 9001 |
| 10.2.1.139 | MinIO 节点 3 | /data/minio | 9000 | 9001 |

每台服务器使用一块独立数据盘，不创建 disk1、disk2 等虚拟磁盘目录。

### 1.3 Checkpoint 存储规划

| 项目 | 配置 |
|---|---|
| 存储类型 | S3 兼容对象存储 |
| 存储服务 | MinIO |
| Bucket | seatunnel-checkpoint |
| Checkpoint 前缀 | /seatunnel/checkpoint/ |
| API 端口 | 9000 |
| 访问协议 | S3A |
| SeaTunnel 插件 | hdfs |
| Checkpoint 周期 | 10000 ms |
| Checkpoint 超时 | 60000 ms |
| 保留数量 | 3 |

---

## 02. 架构说明

SeaTunnel 运行过程中会定期生成 Checkpoint，用于保存任务运行状态和恢复所需的进度信息。

Checkpoint 不属于业务数据，也不是 SeaTunnel 的任务配置文件。

整体数据流：

```text
SeaTunnel Job
     |
     v
SeaTunnel Master / Worker
     |
     v
Checkpoint Storage
     |
     v
Hadoop S3A
     |
     v
MinIO S3 API
     |
     v
seatunnel-checkpoint Bucket
```

三个 SeaTunnel 节点必须能够访问同一个 MinIO Bucket。

注意：

1. 三台 MinIO 服务都已安装，不代表已经组成一个共享存储集群。
2. 三台 MinIO 必须使用同一个有效的分布式存储配置，不能把三个独立的单机服务当成共享存储。
3. 三节点单盘拓扑的纠删码集合、读写仲裁和单节点故障后的可用性必须实际验证。
4. MinIO 节点故障和 SeaTunnel Worker 故障是两种不同的故障场景。
5. Checkpoint 成功生成不等于业务数据 Exactly Once。

---

## 03. MinIO 服务检查

### 3.1 检查 MinIO 版本

三台分别执行：

```bash
/opt/minio/minio --version
```

三台必须使用相同版本。

### 3.2 检查 MinIO 服务

三台分别执行：

```bash
systemctl status minio --no-pager
```

### 3.3 检查 MinIO 端口

```bash
ss -lntp | grep -E ':9000|:9001'
```

### 3.4 检查 MinIO 数据目录

```bash
df -hT /data
ls -ld /data/minio
```

### 3.5 检查 MinIO 集群状态

安装 MinIO Client（mc）后，在 137 配置访问别名：

```bash
mc alias set minio \
  http://10.2.1.137:9000 \
  admin \
  '你的MinIO管理员密码'
```

查看集群信息：

```bash
mc admin info minio
```

需要确认：

- 能够识别实际配置的 MinIO 节点。
- 节点状态正常。
- 数据盘状态正常。
- 集群没有出现明显的离线或仲裁异常。

如果当前只是三个独立 MinIO 服务，必须先解决集群架构问题，不能继续按共享存储验收。

---

## 04. 创建 Checkpoint Bucket

### 4.1 检查 Bucket

```bash
mc ls minio/
```

### 4.2 创建 Bucket

```bash
mc mb minio/seatunnel-checkpoint
```

如果提示 Bucket 已存在，不需要重复创建。

### 4.3 检查 Bucket

```bash
mc ls minio/
```

预期：

```text
seatunnel-checkpoint/
```

---

## 05. 创建 SeaTunnel 专用账号

不建议长期使用 MinIO 管理员账号作为 SeaTunnel 的存储账号。

### 5.1 创建账号

在 137 执行：

```bash
mc admin user add minio seatunnel '替换为强密码'
```

账号：

```text
Access Key: seatunnel
Secret Key: 自行设置的强密码
```

注意：Secret Key 必须妥善保存，不要提交到 Git。

### 5.2 创建 Bucket 读写策略

创建策略文件：

```bash
vi /opt/minio/seatunnel-policy.json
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

### 5.3 添加策略

```bash
mc admin policy create minio seatunnel-checkpoint-rw \
  /opt/minio/seatunnel-policy.json
```

### 5.4 将策略绑定给账号

```bash
mc admin policy attach minio seatunnel-checkpoint-rw \
  --user seatunnel
```

### 5.5 检查账号

```bash
mc admin user info minio seatunnel
```

---

## 06. 测试 MinIO 对象读写

在 137 配置 SeaTunnel 专用账号别名：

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

以上操作成功，说明当前账号具备基本的对象读写权限。

---

## 07. SeaTunnel S3A 依赖检查

SeaTunnel 通过 Hadoop S3A 访问 MinIO。

三台 SeaTunnel 节点分别检查：

```bash
ls -lh /opt/seatunnel/lib/ | grep -Ei 'hadoop|aws|s3'
```

重点确认 Hadoop S3A 相关依赖，例如：

```text
hadoop-common
hadoop-aws
aws-java-sdk-bundle
```

实际依赖名称和版本以当前 SeaTunnel 发行包为准。

注意：

1. 不要直接下载最新版 Hadoop JAR 混入现有 SeaTunnel。
2. `hadoop-common` 和 `hadoop-aws` 版本必须匹配。
3. AWS SDK 依赖也需要与 Hadoop S3A 版本兼容。
4. 如果依赖缺失，先确定 SeaTunnel 当前版本和官方兼容依赖，再安装。
5. 三台 Master/Worker 节点必须使用一致的依赖版本。

---

## 08. 配置 SeaTunnel Checkpoint

配置文件：

```bash
vi /opt/seatunnel/config/seatunnel.yaml
```

在现有 `seatunnel.engine` 配置下添加 Checkpoint 配置。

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

注意：

上述为 S3A 配置参考模板，正式使用前必须按照当前 SeaTunnel 版本的 `seatunnel.yaml` 示例核对字段结构及插件支持情况，不要覆盖原有 Hazelcast、Master、Worker 等配置。

### 8.1 参数说明

| 参数 | 说明 |
|---|---|
| interval | Checkpoint 生成间隔，毫秒 |
| timeout | Checkpoint 超时时间，毫秒 |
| type | Checkpoint Storage 插件类型 |
| max-retained | 保留 Checkpoint 数量 |
| namespace | Checkpoint 命名空间 |
| storage.type | 实际存储后端 |
| s3.bucket | S3 Bucket 地址 |
| fs.s3a.endpoint | MinIO API 地址 |
| fs.s3a.path.style.access | 使用 Path Style 访问 |
| fs.s3a.access.key | S3 Access Key |
| fs.s3a.secret.key | S3 Secret Key |
| fs.s3a.aws.credentials.provider | S3A 认证方式 |

### 8.2 关于 MinIO Endpoint

当前先使用：

```text
http://10.2.1.137:9000
```

这是测试入口，不具备节点故障自动切换能力。

后续应考虑使用统一访问入口：

```text
SeaTunnel
    |
    v
MinIO VIP / 负载均衡入口
    |
    v
MinIO 集群
```

但负载均衡只能解决访问入口问题，不能代替 MinIO 自身的数据冗余和仲裁能力。

---

## 09. 三台 SeaTunnel 配置同步

需要确保三台配置一致：

| IP | 角色 | 配置 |
|---|---|---|
| 10.2.1.137 | Master01 | seatunnel.yaml |
| 10.2.1.138 | Master02 + Worker01 | seatunnel.yaml |
| 10.2.1.139 | Worker02 | seatunnel.yaml |

如果在 137 修改配置，可以使用：

```bash
scp /opt/seatunnel/config/seatunnel.yaml \
  root@10.2.1.138:/opt/seatunnel/config/

scp /opt/seatunnel/config/seatunnel.yaml \
  root@10.2.1.139:/opt/seatunnel/config/
```

注意：

1. 先备份原配置。
2. 不要覆盖三台节点其他不同的配置文件。
3. 确认配置中没有 YAML 缩进错误。
4. Secret Key 应通过安全配置方式管理，不要长期明文保存在普通文档中。

---

## 10. 检查三个节点访问 MinIO

三台 SeaTunnel 服务器分别执行：

```bash
curl -I http://10.2.1.137:9000
```

如果返回 HTTP 状态码，说明网络层可以到达 MinIO API。

注意：HTTP 403 不代表服务不可用，可能只是匿名访问被拒绝。

还需要分别使用 SeaTunnel 专用账号验证 Bucket 的读写权限。

---

## 11. Checkpoint 验收测试

### 11.1 测试前检查

确认：

- [ ] MinIO 集群状态正常。
- [ ] Bucket 已创建。
- [ ] SeaTunnel 专用账号已创建。
- [ ] Bucket 读写权限已配置。
- [ ] 三台 S3A 依赖一致。
- [ ] 三台 SeaTunnel 配置一致。
- [ ] 三台都能访问 MinIO API。
- [ ] SeaTunnel 原有任务能够正常运行。

### 11.2 启动测试任务

选择一个支持 Checkpoint 的长时间运行测试任务。

不要直接使用瞬时完成的任务，因为任务执行太快可能来不及生成 Checkpoint。

### 11.3 查看 Checkpoint 对象

执行：

```bash
mc ls --recursive \
  seatunnel-minio/seatunnel-checkpoint/
```

观察是否产生 Checkpoint 相关对象。

注意：实际对象目录结构由 SeaTunnel 版本及任务 ID 决定，不要预设固定文件名。

### 11.4 检查 SeaTunnel 日志

根据当前启动方式检查日志：

```bash
find /opt/seatunnel -type f -name '*.log'
```

查看相关日志：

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

## 12. MinIO 节点故障测试

测试目的：验证单个 MinIO 节点停止后，实际对象存储是否仍然能够读写。

### 12.1 故障前

先上传测试文件：

```bash
echo "before-failure" > /tmp/failure-test.txt

mc cp /tmp/failure-test.txt \
  seatunnel-minio/seatunnel-checkpoint/failure-test.txt
```

### 12.2 停止 139 MinIO

在 139 执行：

```bash
systemctl stop minio
```

### 12.3 检查集群

在 137 执行：

```bash
mc admin info minio
```

### 12.4 测试读取

```bash
mc cp \
  seatunnel-minio/seatunnel-checkpoint/failure-test.txt \
  /tmp/failure-test-download.txt
```

### 12.5 测试写入

```bash
echo "after-failure" > /tmp/failure-after.txt

mc cp /tmp/failure-after.txt \
  seatunnel-minio/seatunnel-checkpoint/failure-after.txt
```

记录结果：

| 测试项目 | 结果 |
|---|---|
| 节点 139 停止 | 待测试 |
| MinIO 集群状态 | 待测试 |
| 原对象读取 | 待测试 |
| 新对象写入 | 待测试 |

如果读写失败，说明当前拓扑无法满足该故障场景，不能作为可用的 HA 共享存储。

### 12.6 恢复 139

在 139 执行：

```bash
systemctl start minio
```

检查：

```bash
systemctl status minio --no-pager
```

在 137 检查：

```bash
mc admin info minio
```

重新验证对象读取。

注意：不要在节点恢复过程中删除 MinIO 数据目录，也不要通过重新初始化数据目录来处理节点故障。

### 12.7 测试 138

重复上述流程，测试 138 节点故障及恢复。

---

## 13. SeaTunnel Worker 故障恢复测试

在 MinIO 对象读写测试通过后，进行 SeaTunnel 任务恢复测试。

### 13.1 测试前

1. 启动一个支持 Checkpoint 的持续运行任务。
2. 确认任务已成功生成多次 Checkpoint。
3. 确认 Checkpoint 对象实际写入 MinIO。
4. 记录任务运行进度。

### 13.2 停止 Worker02

在 139 执行对应 Worker 停止命令。

如果 Worker 由 systemd 管理：

```bash
systemctl stop seatunnel-worker
```

如果是脚本直接启动，则使用实际启动方式停止对应进程，不要直接杀死其他 SeaTunnel 服务。

### 13.3 观察任务

检查：

- Master 是否检测到 Worker 离线。
- 任务是否进入失败或恢复状态。
- 是否从 Checkpoint 恢复。
- Source 是否出现重复读取。
- Sink 是否出现重复写入。
- Checkpoint 是否继续生成。

### 13.4 恢复 Worker02

```bash
systemctl start seatunnel-worker
```

检查：

```bash
systemctl status seatunnel-worker --no-pager
```

注意：具体服务名称应以实际安装的 SeaTunnel systemd 配置为准。

### 13.5 验收标准

| 测试项目 | 预期结果 |
|---|---|
| Checkpoint 生成 | 成功 |
| MinIO 对象写入 | 成功 |
| Worker 故障检测 | 成功 |
| Worker 恢复 | 成功 |
| Checkpoint 加载 | 成功 |
| 任务恢复 | 根据引擎及 Source/Sink 恢复能力验证 |
| 数据重复情况 | 需要单独核对 |
| 数据丢失情况 | 需要单独核对 |

注意：Worker 故障后能重新运行，不代表自动实现 Exactly Once。业务数据一致性需要结合 Source Offset、Sink 事务、幂等键及提交机制验证。

---

## 14. 日常运维命令

### MinIO 状态

```bash
systemctl status minio
```

### MinIO 日志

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

## 15. 部署注意事项

1. MinIO 三节点必须是真正的共享分布式存储集群，不能是三台独立单机服务。
2. 三节点单盘的故障容错能力必须通过实际测试确认。
3. Endpoint 不应长期固定为单个可能故障的 MinIO 节点。
4. SeaTunnel 三台节点的 S3A 依赖必须一致。
5. Checkpoint 配置必须符合当前 SeaTunnel 版本的官方参数结构。
6. MinIO 账号采用最小权限原则。
7. 不要随意删除 Checkpoint 对象。
8. Checkpoint 保留策略应结合任务恢复周期和存储容量规划。
9. 不要将 Checkpoint 当作业务数据备份。
10. 不要将 Checkpoint 成功等同于 Exactly Once。

---

## 16. 最终验收清单

### MinIO

- [ ] 三台 MinIO 版本一致。
- [ ] 三台 MinIO 服务正常。
- [ ] 三台确实组成有效分布式集群。
- [ ] Bucket 创建成功。
- [ ] 专用账号创建成功。
- [ ] Bucket 读写权限正常。
- [ ] 三台节点均可访问 Bucket。
- [ ] 节点故障测试完成。
- [ ] 节点恢复测试完成。

### SeaTunnel

- [ ] SeaTunnel 版本确认。
- [ ] S3A 依赖检查完成。
- [ ] 三台配置一致。
- [ ] Checkpoint 插件配置正确。
- [ ] Checkpoint 成功生成。
- [ ] MinIO 中能看到 Checkpoint 对象。
- [ ] Worker 故障恢复测试完成。
- [ ] 任务恢复后的数据一致性验证完成。

**最终目标：SeaTunnel 三节点能够共同访问 MinIO Checkpoint 存储，并在经过验证的故障条件下完成任务状态恢复。**
