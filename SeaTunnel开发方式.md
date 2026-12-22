实际上，企业使用 SeaTunnel 时，通常会把它当成一个数据集成执行引擎，再配合 Git、代码仓库、任务管理平台和 DolphinScheduler，形成一套开发、测试、发布、调度的管理体系。


一、SeaTunnel 的开发模式

<img width="629" height="430" alt="image" src="https://github.com/user-attachments/assets/15592224-f4c2-4a3f-a3ee-424c23b65e8f" />

他们在自己的开发环境里编写配置文件，经过 Git 版本管理、测试和审核后，再发布到服务器。

二、有没有 SeaTunnel 的前端页面？
这里需要区分三个东西，不能混为一谈。
工具	是否有 Web 页面	主要用途
SeaTunnel CLI	否	编写配置、命令行执行
SeaTunnel Engine Web UI	有	查看运行任务、DAG、日志、集群状态
SeaTunnel Web	有，独立部署	可视化任务管理等
特别注意：

SeaTunnel Engine 自带的 Web UI 不是 ETL 可视化开发器。 它主要用于查看运行状态、任务详情、DAG、日志和 Worker 状态，不能直接在页面上拖拽设计数据同步任务。
Apache SeaTunnel+1


另外，SeaTunnel Web 是独立的 Web 项目，不是你当前解压的 SeaTunnel 安装包里自然就带有的页面。它有独立部署要求，具体能力还要看对应版本。


三、企业实际应该怎么管理开发人员？
我更推荐你采用 Gitea + Jenkins + DolphinScheduler + SeaTunnel 的模式。

你目前已有 Gitea 和 Jenkins 环境，可以直接利用，不需要额外引入 FTP 服务器。

<img width="644" height="498" alt="image" src="https://github.com/user-attachments/assets/aa39fab1-cb7e-4286-a306-d5ec4bab170e" />

这样开发人员只需要有代码仓库权限，不需要拥有生产 Linux 的登录权限。

四、Gitea 仓库应该如何规划？
建议单独建立一个数据集成项目仓库，不要和 MES、OA 的业务代码混在一起。

例如：

```text

data-integration/
│
├── README.md
├── AGENTS.md
│
├── docs/
│   ├── 01-平台架构.md
│   ├── 02-开发规范.md
│   ├── 03-数据源管理规范.md
│   ├── 04-任务发布规范.md
│   └── 05-运维规范.md
│
├── seatunnel/
│   ├── mysql/
│   │   ├── mysql_to_doris/
│   │   │   ├── job.conf
│   │   │   └── README.md
│   │   └── mysql_to_doris_02/
│   │
│   ├── oracle/
│   │   └── oracle_to_doris/
│   │
│   └── api/
│       └── api_to_doris/
│
├── sql/
│   ├── ods/
│   ├── dwd/
│   └── dws/
│
├── scripts/
│   ├── run_seatunnel.sh
│   └── check_job.sh
│
└── dolphinscheduler/
    ├── workflows/
    └── README.md
```


这里的核心思想是：
- Gitea：管理所有数据开发资产。
- SeaTunnel：存放数据同步配置。
- SQL：存放数据仓库加工逻辑。
- Shell：存放执行脚本。
- DolphinScheduler：管理工作流。

<img width="654" height="430" alt="image" src="https://github.com/user-attachments/assets/36ea7b1a-73ab-4997-99d4-16c40a569358" />
