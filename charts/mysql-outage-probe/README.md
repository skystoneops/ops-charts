# mysql-outage-probe

测 MySQL 在一次变更里中断了多久。在使用这个库的 K8s 集群里起一个探测 Pod，持续连库、执行 `SELECT 1`，把每段中断的起止时间和时长打进日志。测的是业务 Pod 到实例的真实链路。

适用于 Cloud SQL、RDS、Aurora MySQL、自建 MySQL。典型场景：升级版本或 edition、改机型、维护窗口、主备切换、改网络配置。

## 两路探测

| 名称 | 做什么 | 报中断说明 |
|---|---|---|
| `new` | 每次新建连接并执行 `SELECT 1` | 新连接连不上：实例重启、切换、网络不通 |
| `keep` | 保持一条连接，在同一条连接上反复执行 `SELECT 1` | 已有连接被断开：应用连接池里的连接会遇到同样的情况 |

两路分开计时。常见的结果是 `keep` 断一下、`new` 很快恢复，说明实例在切换时踢掉了已有连接。

## 使用流程

下面的 `<实例名>` 用被测实例的名字（如 `orders-db`），release 叫 `<实例名>-outage-probe`，统一装在 `ops-probe` namespace。查可用版本：`helm search repo infra/mysql-outage-probe --versions`。

### 1. 准备 namespace 和仓库

```bash
kubectl create namespace ops-probe
helm repo add infra https://skystoneops.github.io/ops-charts
helm repo update infra
```

验证：`helm search repo infra/mysql-outage-probe` 能列出版本。

### 2. 准备凭据

连接串放进 `ops-probe` 里的 Secret。账号用业务同一个账号最能反映真实情况，只需要能连上并执行 `SELECT 1`。

```bash
read -s DSN     # 粘贴连接串后回车，不回显、不进 shell 历史
kubectl -n ops-probe create secret generic <实例名>-outage-probe-dsn --from-literal=dsn="$DSN"
unset DSN
```

连接串格式：

```
mysql://user:pass@host[:port][/db]
```

| 部分 | 必填 | 说明 |
|---|---|---|
| `user`、`pass` | 是 | 密码原样写，不需要 URL 编码，可以含 `@`、`:`、`/` |
| `host` | 是 | IP 或域名 |
| `port` | 否 | 默认 `3306` |
| `db` | 否 | 省略时只连实例；写了就连到这个库，账号对这个库没权限会直接报失败 |

`?` 后的参数会被忽略。其他格式（如 Go 驱动的 `user:pass@tcp(host:port)/db`）不接受，Pod 启动后打一行 `probe error` 并退出。

验证：`kubectl -n ops-probe get secret <实例名>-outage-probe-dsn`，DATA 为 1。

### 3. 变更前安装

```bash
helm install <实例名>-outage-probe infra/mysql-outage-probe --version <版本> -n ops-probe \
  --set dsnSecret.name=<实例名>-outage-probe-dsn --set dsnSecret.key=dsn
```

默认 6 小时后 Pod 自动结束。变更窗口更长时加 `--set maxDurationSeconds=<秒>`。

### 4. 确认基线

```bash
kubectl -n ops-probe get pod <实例名>-outage-probe
kubectl -n ops-probe logs <实例名>-outage-probe --tail=20
```

通过标准：Pod 为 `Running`，日志第一行是 `probe start engine=mysql target=<host>:<port>[/<db>] ...`，一分钟后两路各出现一行 `SUMMARY ... fail=0 outages=0 ... state=UP`。基线就有 `FAIL` 时先查原因（地址、密码、库权限、出站放行），不要开始变更。Pod 状态是 `Error` 且日志只有一行 `probe error` 时，是连接串格式不对。

### 5. 做变更，看结果

变更期间不用盯着。变更结束、两路 `state=UP` 之后看：

```bash
kubectl -n ops-probe logs <实例名>-outage-probe | grep -E 'OUTAGE|SUMMARY'
```

### 6. 留档并卸载

```bash
kubectl -n ops-probe logs <实例名>-outage-probe > <实例名>-outage-probe.log
helm uninstall <实例名>-outage-probe -n ops-probe
kubectl -n ops-probe delete secret <实例名>-outage-probe-dsn
```

卸载会删掉 Pod 和日志，所以先存日志。

## 读结果

基线（sandbox 实测）：

```
2026-12-04T16:36:57.552Z probe start version=0.4.0 engine=mysql target=10.0.0.35:3306/appdb interval=0.2s timeout=3s keepalive=true
2026-12-04T16:37:57.631Z SUMMARY state=UP uptime=60s | last 60s: new probes=239 fail=0 avg=40ms max=221ms keep probes=286 fail=0 avg=4ms max=219ms | total: new probes=239 fail=0 outages=0 down=0.000s keep probes=286 fail=0 outages=0 down=0.000s
```

一次维护切换（示意，报错原文取自 Cloud SQL Enterprise Plus 的一次真实维护）：

```
2026-12-04T16:20:19.984Z new OUTAGE_START last_ok=2026-12-04T16:20:19.700Z ERROR 2003 (HY000): Can't connect to MySQL server on '10.0.0.2:3306' (111)
2026-12-04T16:20:20.016Z keep OUTAGE_START last_ok=2026-12-04T16:20:19.820Z ERROR 2013 (HY000) at line 1314: Lost connection to MySQL server during query
2026-12-04T16:20:20.413Z keep OUTAGE_END fails=1 duration=0.397s max=0.660s
2026-12-04T16:20:20.413Z new OUTAGE_END fails=1 duration=0.429s max=0.760s
```

`ERROR 2003 ... (111)` 是端口拒绝连接（实例进程在切换或重启）；`ERROR 2013 Lost connection` 是已有连接被服务端断开。

**中断**：每段中断按探测分别打，两路的时长本来就会不同。

| 行 | 字段 |
|---|---|
| `<探测> OUTAGE_START` | `last_ok`：中断前最后一次探测成功的时间；后面是第一次失败的报错 |
| `<探测> FAIL` | 中断期间每次失败一行：这次探测的耗时和报错 |
| `<探测> OUTAGE_END` | `fails`：这段一共失败几次。`duration`：从第一次观察到失败到第一次观察到恢复，作为中断时长的估计。`max`：从中断前最后一次成功的探测开始算到恢复，真实中断不会比它长 |

`fails=1` 时说明中断比一个探测周期（约 0.2 到 0.3 秒）还短，`duration` 只能说明量级。

**SUMMARY**：每分钟一行，两路合在一行，Pod 结束时再打一行。

| 字段 | 含义 |
|---|---|
| `state` | `UP`，或 `DOWN(...)` 列出当前还在中断的探测 |
| `uptime` | 探测已运行的秒数 |
| `last <N>s:` | 这一分钟内每一路的 `probes` 次数、`fail` 失败次数、`avg` / `max` 单次耗时 |
| `total:` | 从启动起累计：`probes`、`fail`、`outages` 中断段数、`down` 累计中断时长（含正在进行的那段） |

时间是 UTC，取自测量那一刻。看最新一行 `last` 就知道现在是否正常，看 `total` 就知道整个变更一共断了几次、多久。

## 参数

| 键 | 默认 | 说明 |
|---|---|---|
| `dsnSecret.name` / `.key` | 空 | 必填，连接串所在的 Secret 和键 |
| `interval` | `0.2` | 两次探测间隔（秒，可为小数） |
| `timeout` | `3` | 单次探测超时（秒），超过算失败 |
| `keepalive` | `true` | 是否开 `keep` 探测 |
| `logEachProbe` | `false` | 每次探测都打一行，排查时用；默认只打失败和汇总 |
| `maxDurationSeconds` | `21600` | 运行时长上限（秒），到时 Pod 结束（`DeadlineExceeded`），日志保留到卸载；`0` 不限 |
| `image` | `mysql:8.4` | 需要带 `mysql` 客户端和 `bash` |
| `imagePullPolicy` | `IfNotPresent` | |
| `imagePullSecrets` | `[]` | 私有仓库的拉取凭据 |
| `podLabels` / `podAnnotations` | `{}` | 加到探测 Pod 上 |
| `podSecurityContext` / `securityContext` | 满足 restricted | 非 root（65534）、禁止提权、去掉所有 capability、seccomp RuntimeDefault、根文件系统只读 |
| `resources` | 请求 10m/32Mi，上限 200m/128Mi | |
| `nodeSelector` / `affinity` | `{}` | |
| `tolerations` | 容忍所有 taint | 任何节点池都能调度 |

## 按集群调整

**镜像拉不到 Docker Hub**：把 `mysql:8.4` 同步到内网仓库。

```bash
--set image=<registry>/mysql:8.4 --set 'imagePullSecrets[0].name=<pull-secret>'
```

**装了服务网格**：关掉 sidecar 注入。否则测到的是经过 sidecar 的链路，Pod 也会因为 sidecar 不退出而不结束。

```bash
--set-string 'podAnnotations.sidecar\.istio\.io/inject=false'
```

**要和业务 Pod 在同一个节点池**：

```bash
--set 'nodeSelector.cloud\.google\.com/gke-nodepool=<pool>'
```

**集群启用了 NetworkPolicy 执行**：给 `ops-probe` 放行到实例端口的出站。

## 注意

- 探测 Pod 不被任何 Service 选中，不接业务流量，不挂 ServiceAccount token。
- 密码写进 Pod 内 0600 的临时选项文件后从环境变量清掉，不进命令行、不进日志。
- `new` 探测每秒约 3 到 5 次新建连接，对数据库是很小但真实的负载，用完卸载。
- 改了参数要先 `helm uninstall` 再 `helm install`：探测 Pod 是单独的 Pod，`helm upgrade` 不会让它重启。
