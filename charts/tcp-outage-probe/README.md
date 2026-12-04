# tcp-outage-probe

测任意 TCP 端点在一次变更里连不上多久，不需要凭据。在使用这个端点的 K8s 集群里起一个探测 Pod，持续建立 TCP 连接，把每段中断的起止时间和时长打进日志。

适合没有专用探测 chart 的服务，或者只关心端口能否连上的场景：Kafka、MongoDB、Elasticsearch、内部服务、负载均衡器后端等。只测 TCP 握手，不验证协议层是否可用，也没有长连接探测。数据库请优先用对应的 `*-outage-probe`。

## 使用流程

下面的 `<目标名>` 用被测对象的名字（如 `orders-kafka`），release 叫 `<目标名>-outage-probe`，统一装在 `ops-probe` namespace。查可用版本：`helm search repo infra/tcp-outage-probe --versions`。

### 1. 准备 namespace 和仓库

```bash
kubectl create namespace ops-probe
helm repo add infra https://skystoneops.github.io/ops-charts
helm repo update infra
```

验证：`helm search repo infra/tcp-outage-probe` 能列出版本。

### 2. 变更前安装

```bash
helm install <目标名>-outage-probe infra/tcp-outage-probe --version <版本> -n ops-probe \
  --set target=<host>:<port>
```

`host` 可以是 IP 或域名，域名每次探测都重新解析。默认 6 小时后 Pod 自动结束，变更窗口更长时加 `--set maxDurationSeconds=<秒>`。

### 3. 确认基线

```bash
kubectl -n ops-probe get pod <目标名>-outage-probe
kubectl -n ops-probe logs <目标名>-outage-probe --tail=20
```

通过标准：Pod 为 `Running`，日志第一行是 `probe start engine=tcp target=<host>:<port> ...`，一分钟后出现 `SUMMARY ... fail=0 outages=0 ... state=UP`。基线就有 `FAIL` 时先查原因（地址、端口、出站放行），不要开始变更。

### 4. 做变更，看结果

变更结束、`state=UP` 之后看：

```bash
kubectl -n ops-probe logs <目标名>-outage-probe | grep -E 'OUTAGE|SUMMARY'
```

### 5. 留档并卸载

```bash
kubectl -n ops-probe logs <目标名>-outage-probe > <目标名>-outage-probe.log
helm uninstall <目标名>-outage-probe -n ops-probe
```

卸载会删掉 Pod 和日志，所以先存日志。没有 Secret 要删。

## 读结果

目标进程重启一次（sandbox 实测）：

```
2026-12-04T16:36:52.534Z probe start version=0.3.0 engine=tcp target=10.0.0.29:6379 interval=0.2s timeout=3s keepalive=false
2026-12-04T16:37:44.523Z new OUTAGE_START last_ok=2026-12-04T16:37:44.318Z connect: Connection refused
2026-12-04T16:37:52.536Z SUMMARY state=DOWN(new) uptime=60s | last 60s: new probes=294 fail=40 avg=3ms max=7ms | total: new probes=294 fail=40 outages=1 down=8.013s
2026-12-04T16:37:57.020Z new OUTAGE_END fails=61 duration=12.497s max=12.705s
2026-12-04T16:38:52.538Z SUMMARY state=UP uptime=120s | last 60s: new probes=293 fail=21 avg=3ms max=13ms | total: new probes=587 fail=61 outages=1 down=12.497s
```

（中断期间每次失败的 `FAIL` 行已省略。）

报错的区别：`Connection refused` 是对端在、端口没监听，通常是进程重启中；`no response (timeout)` 是包被丢了或对端不在，通常是网络或防火墙。

**中断**：每段中断一组。

| 行 | 字段 |
|---|---|
| `<探测> OUTAGE_START` | `last_ok`：中断前最后一次探测成功的时间；后面是第一次失败的报错 |
| `<探测> FAIL` | 中断期间每次失败一行：这次探测的耗时和报错 |
| `<探测> OUTAGE_END` | `fails`：这段一共失败几次。`duration`：从第一次观察到失败到第一次观察到恢复，作为中断时长的估计。`max`：从中断前最后一次成功的探测开始算到恢复，真实中断不会比它长 |

`fails=1` 时说明中断比一个探测周期（约 0.2 到 0.3 秒）还短，`duration` 只能说明量级。

**SUMMARY**：每分钟一行，Pod 结束时再打一行。

| 字段 | 含义 |
|---|---|
| `state` | `UP`，或 `DOWN(...)` 列出当前还在中断的探测 |
| `uptime` | 探测已运行的秒数 |
| `last <N>s:` | 这一分钟内的 `probes` 次数、`fail` 失败次数、`avg` / `max` 单次耗时 |
| `total:` | 从启动起累计：`probes`、`fail`、`outages` 中断段数、`down` 累计中断时长（含正在进行的那段） |

时间是 UTC，取自测量那一刻。看最新一行 `last` 就知道现在是否正常，看 `total` 就知道整个变更一共断了几次、多久。

## 参数

| 键 | 默认 | 说明 |
|---|---|---|
| `target` | 空 | 必填，`host:port` |
| `interval` | `0.2` | 两次探测间隔（秒，可为小数） |
| `timeout` | `3` | 单次探测超时（秒），超过算失败 |
| `logEachProbe` | `false` | 每次探测都打一行，排查时用；默认只打失败和汇总 |
| `maxDurationSeconds` | `21600` | 运行时长上限（秒），到时 Pod 结束（`DeadlineExceeded`），日志保留到卸载；`0` 不限 |
| `image` | `debian:bookworm-slim` | 需要 `bash` 和 GNU coreutils（`date` 要支持毫秒） |
| `imagePullPolicy` | `IfNotPresent` | |
| `imagePullSecrets` | `[]` | 私有仓库的拉取凭据 |
| `podLabels` / `podAnnotations` | `{}` | 加到探测 Pod 上 |
| `podSecurityContext` / `securityContext` | 满足 restricted | 非 root（65534）、禁止提权、去掉所有 capability、seccomp RuntimeDefault、根文件系统只读 |
| `resources` | 请求 10m/32Mi，上限 200m/128Mi | |
| `nodeSelector` / `affinity` | `{}` | |
| `tolerations` | 容忍所有 taint | 任何节点池都能调度 |

## 按集群调整

**镜像拉不到 Docker Hub**：把 `debian:bookworm-slim` 同步到内网仓库。

```bash
--set image=<registry>/debian:bookworm-slim --set 'imagePullSecrets[0].name=<pull-secret>'
```

**装了服务网格**：关掉 sidecar 注入。否则连接先到 sidecar，sidecar 总能接受连接，测出来永远是通的；Pod 也会因为 sidecar 不退出而不结束。

```bash
--set-string 'podAnnotations.sidecar\.istio\.io/inject=false'
```

**要和业务 Pod 在同一个节点池**：

```bash
--set 'nodeSelector.cloud\.google\.com/gke-nodepool=<pool>'
```

**集群启用了 NetworkPolicy 执行**：给 `ops-probe` 放行到目标端口的出站。

## 注意

- 端口能连上不代表服务可用：例如数据库正在启动时也可能已经接受 TCP 连接。
- 每次探测建立连接后立即关闭，不发送任何数据。
- 改了参数要先 `helm uninstall` 再 `helm install`：探测 Pod 是单独的 Pod，`helm upgrade` 不会让它重启。
