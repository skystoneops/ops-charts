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

目标连不上时的输出：

```
2026-12-04T15:40:39.780Z probe start engine=tcp target=10.0.0.35:9 interval=2s keepalive=false
2026-12-04T15:40:40.856Z new OUTAGE_START no response (timeout)
2026-12-04T15:40:40.857Z new FAIL 1003ms no response (timeout)
2026-12-04T15:41:40.971Z new SUMMARY probes=21 fail=21 outages=1 max_latency=1003ms state=DOWN
```

| 行 | 含义 |
|---|---|
| `OUTAGE_START <报错>` | 一段中断开始，带第一次失败的报错 |
| `OUTAGE_END duration=<秒>` | 这段中断结束，时长从第一次失败算到第一次成功 |
| `FAIL <耗时> <报错>` | 中断期间每次失败各一行 |
| `SUMMARY` | 每分钟一行，Pod 结束时再打一行。`probes` 总次数、`fail` 失败次数、`outages` 中断段数、`max_latency` 单次最长耗时、`state` 当前状态 |

报错的区别：`Connection refused` 是对端在、端口没监听，通常是进程重启中；`no response (timeout)` 是包被丢了或对端不在，通常是网络或防火墙。时间都是 UTC。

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
