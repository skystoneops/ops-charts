# redis-outage-probe

测 Redis 在一次变更里中断了多久。在使用这个实例的 K8s 集群里起一个探测 Pod，持续连实例、发 `PING`，把每段中断的起止时间和时长打进日志。测的是业务 Pod 到实例的真实链路。

适用于 Memorystore、ElastiCache、自建 Redis。每个 release 只测给定的那一个地址：主从实例填业务连的那个地址（通常是主节点或托管服务给的主端点）；Cluster 模式要测几个分片就装几个。典型场景：升级版本、扩缩容、维护窗口、主备切换。

## 两路探测

| 名称 | 做什么 | 报中断说明 |
|---|---|---|
| `new` | 每次新建连接并执行 `PING` | 新连接连不上：实例重启、切换、网络不通 |
| `keep` | 保持一条连接，在同一条连接上反复 `PING` | 已有连接被断开：应用连接池里的连接会遇到同样的情况 |

两路分开计时。常见的结果是 `keep` 断一下、`new` 很快恢复，说明实例在切换时踢掉了已有连接。

## 使用流程

下面的 `<实例名>` 用被测实例的名字（如 `session-redis`），release 叫 `<实例名>-outage-probe`，统一装在 `ops-probe` namespace。查可用版本：`helm search repo infra/redis-outage-probe --versions`。

### 1. 准备 namespace 和仓库

```bash
kubectl create namespace ops-probe
helm repo add infra https://skystoneops.github.io/ops-charts
helm repo update infra
```

验证：`helm search repo infra/redis-outage-probe` 能列出版本。

### 2. 准备凭据

实例没开 AUTH 时跳过这一步，直接用方式二安装。开了 AUTH 时二选一，Secret 必须在 `ops-probe` 里。

**方式一：Secret 里放完整连接串**

```bash
read -s DSN     # 粘贴连接串后回车，不回显、不进 shell 历史
kubectl -n ops-probe create secret generic <实例名>-outage-probe-dsn --from-literal=dsn="$DSN"
unset DSN
```

连接串格式 `redis://:pass@host:port/0`，用 ACL 用户时 `redis://user:pass@host:port/0`；`rediss://` 走 TLS（不校验证书）。

**方式二：只把密码放进 Secret**

```bash
read -s PW
kubectl -n ops-probe create secret generic <实例名>-outage-probe-password --from-literal=password="$PW"
unset PW
```

host、port、DB 编号在安装时明文写。

验证：`kubectl -n ops-probe get secret`，能看到刚建的 Secret，DATA 为 1。

### 3. 变更前安装

方式一：

```bash
helm install <实例名>-outage-probe infra/redis-outage-probe --version <版本> -n ops-probe \
  --set dsnSecret.name=<实例名>-outage-probe-dsn --set dsnSecret.key=dsn
```

方式二，没开 AUTH：

```bash
helm install <实例名>-outage-probe infra/redis-outage-probe --version <版本> -n ops-probe \
  --set connection.host=<host> --set connection.port=6379
```

方式二，开了 AUTH：

```bash
helm install <实例名>-outage-probe infra/redis-outage-probe --version <版本> -n ops-probe \
  --set connection.host=<host> --set connection.port=6379 \
  --set connection.passwordSecret.name=<实例名>-outage-probe-password \
  --set connection.passwordSecret.key=password
```

实例要求 TLS 时加 `--set connection.tls=true`；用 ACL 用户时加 `--set connection.user=<user>`。默认 6 小时后 Pod 自动结束，变更窗口更长时加 `--set maxDurationSeconds=<秒>`。

### 4. 确认基线

```bash
kubectl -n ops-probe get pod <实例名>-outage-probe
kubectl -n ops-probe logs <实例名>-outage-probe --tail=20
```

通过标准：Pod 为 `Running`，日志第一行是 `probe start engine=redis target=<host>:<port> ...`，一分钟后两路各出现一行 `SUMMARY ... fail=0 outages=0 ... state=UP`。基线就有 `FAIL` 时先查原因（地址、密码、TLS、出站放行），不要开始变更。

### 5. 做变更，看结果

变更期间不用盯着。变更结束、两路 `state=UP` 之后看：

```bash
kubectl -n ops-probe logs <实例名>-outage-probe | grep -E 'OUTAGE|SUMMARY'
```

### 6. 留档并卸载

```bash
kubectl -n ops-probe logs <实例名>-outage-probe > <实例名>-outage-probe.log
helm uninstall <实例名>-outage-probe -n ops-probe
```

卸载会删掉 Pod 和日志，所以先存日志。用了 Secret 的再删 Secret：

```bash
kubectl -n ops-probe delete secret <实例名>-outage-probe-dsn
```

## 读结果

```
2026-12-04T15:37:51.235Z probe start engine=redis target=10.0.0.172:6379 interval=0.2s keepalive=true
2026-12-04T15:38:51.245Z new SUMMARY probes=286 fail=0 outages=0 max_latency=64ms state=UP
2026-12-04T15:38:51.441Z keep SUMMARY probes=295 fail=0 outages=0 max_latency=18ms state=UP
```

| 行 | 含义 |
|---|---|
| `OUTAGE_START <报错>` | 一段中断开始，带第一次失败时 `redis-cli` 的报错 |
| `OUTAGE_END duration=<秒>` | 这段中断结束，时长从第一次失败算到第一次成功 |
| `FAIL <耗时> <报错>` | 中断期间每次失败各一行 |
| `SUMMARY` | 每分钟一行，Pod 结束时再打一行。`probes` 总次数、`fail` 失败次数、`outages` 中断段数、`max_latency` 单次最长耗时、`state` 当前状态 |

时间都是 UTC。默认约每 0.2 秒一次，短于这个间隔的中断可能测不到。连上了但返回的不是 `PONG`（例如 `LOADING`，实例重启后加载数据期间）也算失败，报错里带原文。

## 参数

| 键 | 默认 | 说明 |
|---|---|---|
| `dsnSecret.name` / `.key` | 空 | 方式一：连接串所在的 Secret 和键 |
| `connection.host` | 空 | 方式二：实例地址 |
| `connection.port` | `6379` | 方式二：端口 |
| `connection.db` | `0` | 方式二：DB 编号 |
| `connection.user` | 空 | 方式二：ACL 用户名，不用 ACL 留空 |
| `connection.tls` | `false` | 方式二：走 TLS（不校验证书） |
| `connection.passwordSecret.name` / `.key` | 空 | 方式二：密码所在的 Secret 和键；没开 AUTH 留空，要填就两个都填 |
| `interval` | `0.2` | 两次探测间隔（秒，可为小数） |
| `timeout` | `3` | 单次探测超时（秒），超过算失败 |
| `keepalive` | `true` | 是否开 `keep` 探测 |
| `logEachProbe` | `false` | 每次探测都打一行，排查时用；默认只打失败和汇总 |
| `maxDurationSeconds` | `21600` | 运行时长上限（秒），到时 Pod 结束（`DeadlineExceeded`），日志保留到卸载；`0` 不限 |
| `image` | `redis:7` | 需要带 `redis-cli` 和 `bash` |
| `imagePullPolicy` | `IfNotPresent` | |
| `imagePullSecrets` | `[]` | 私有仓库的拉取凭据 |
| `podLabels` / `podAnnotations` | `{}` | 加到探测 Pod 上 |
| `podSecurityContext` / `securityContext` | 满足 restricted | 非 root（65534）、禁止提权、去掉所有 capability、seccomp RuntimeDefault、根文件系统只读 |
| `resources` | 请求 10m/32Mi，上限 200m/128Mi | |
| `nodeSelector` / `affinity` | `{}` | |
| `tolerations` | 容忍所有 taint | 任何节点池都能调度 |

`dsnSecret` 和 `connection` 必须二选一，都填或都不填在安装时报错。

## 按集群调整

**镜像拉不到 Docker Hub**：把 `redis:7` 同步到内网仓库。

```bash
--set image=<registry>/redis:7 --set 'imagePullSecrets[0].name=<pull-secret>'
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
- 方式二的密码放在 `REDISCLI_AUTH` 环境变量里，由 `redis-cli` 自己读，不进命令行、不进日志。
- 托管 Redis（如 Memorystore）通常禁用 `CLIENT KILL`，没法人为断开连接来演练 `keep`；实例真正断开连接时它会报出来。
- 改了参数要先 `helm uninstall` 再 `helm install`：探测 Pod 是单独的 Pod，`helm upgrade` 不会让它重启。
