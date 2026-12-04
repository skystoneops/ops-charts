# mysql-outage-probe

测 MySQL 在变更期间（升级 edition、改机型、维护窗口、主备切换）中断了多久。在使用它的那个 K8s 集群里起一个探测 Pod，测的就是业务 Pod 到实例的真实链路。Cloud SQL、RDS、自建 MySQL 都适用。

## 两路探测

| 名称 | 做什么 | 发现什么 |
|---|---|---|
| `new` | 每次新建连接并执行 `SELECT 1` | 新连接连不上（实例重启、切换、网络中断） |
| `keep` | 保持一条连接，在同一条连接上反复执行 `SELECT 1` | 已有连接被断开（应用连接池里的连接会遇到的情况） |

## 安装

命名和 namespace 按仓库 README 的[约定](../../README.md#命名与-namespace)：release 叫 `<实例名>-outage-probe`，装在 `ops-probe`。

**1. 建 Secret**（Secret 要和 release 在同一个 namespace）

```bash
kubectl create namespace ops-probe
read -s DSN     # 粘贴连接串后回车，不回显、不进 shell 历史
kubectl -n ops-probe create secret generic <实例名>-outage-probe-dsn --from-literal=dsn="$DSN"
unset DSN
```

连接串支持 `user:pass@tcp(host:port)/db`（Go 驱动格式）和 `mysql://user:pass@host:port/db`。

验证：`kubectl -n ops-probe get secret <实例名>-outage-probe-dsn`，DATA 为 1。

**2. 安装**

```bash
helm repo add infra https://skystoneops.github.io/ops-charts
helm install <实例名>-outage-probe infra/mysql-outage-probe --version 0.2.0 -n ops-probe \
  --set dsnSecret.name=<实例名>-outage-probe-dsn --set dsnSecret.key=dsn
```

已有 host、user、password 分开存的 Secret 时，不用建连接串，地址和用户名明文写，密码引用那个 Secret：

```bash
helm install <实例名>-outage-probe infra/mysql-outage-probe --version 0.2.0 -n ops-probe \
  --set connection.host=<host> --set connection.user=<user> \
  --set connection.passwordSecret.name=<secret> --set connection.passwordSecret.key=<password-key>
```

验证：`kubectl -n ops-probe logs <实例名>-outage-probe --tail=20`，有 `probe start`，一分钟后出现 `SUMMARY ... fail=0 ... state=UP`。

## 看结果

```bash
kubectl -n ops-probe logs <release> | grep -E 'OUTAGE|SUMMARY'
```

```
2026-12-04T12:00:43.166Z keep OUTAGE_START ERROR 2013 (HY000) at line 311: Lost connection to MySQL server during query
2026-12-04T12:00:43.558Z keep OUTAGE_END duration=0.394s
2026-12-04T12:01:33.957Z new SUMMARY probes=404 fail=0 outages=0 max_latency=211ms state=UP
```

- `OUTAGE_START` 带第一条报错，`OUTAGE_END` 给出这段中断的时长（从第一次失败开始到第一次成功结束）。
- `SUMMARY` 每分钟一行，Pod 结束时再打一行。

## 卸载

到了 `maxDurationSeconds`（默认 6 小时）Pod 会自动结束，状态 `DeadlineExceeded`，日志保留到卸载。卸载会删掉 Pod 和日志，要留档先保存：

```bash
kubectl -n ops-probe logs <release> > <release>.log
helm uninstall <release> -n ops-probe
kubectl -n ops-probe delete secret <release>-dsn
```

## 参数

| 键 | 默认 | 说明 |
|---|---|---|
| `dsnSecret.name` / `.key` | - | 方式一：连接串所在的 Secret 和键 |
| `connection.host` / `.port` / `.user` | - / `3306` / - | 方式二：地址和用户名 |
| `connection.passwordSecret.name` / `.key` | - | 方式二：密码所在的 Secret 和键 |
| `interval` | `0.2` | 两次探测间隔（秒）。加上单次探测本身的耗时，实际约每 0.2 到 0.3 秒一次 |
| `keepalive` | `true` | 是否开 `keep` 探测 |
| `logEachProbe` | `false` | 每次探测都打一行；默认只打失败和汇总 |
| `timeout` | `3` | 单次探测超时（秒） |
| `maxDurationSeconds` | `21600` | 运行时长上限（秒），`0` 不限 |
| `image` / `imagePullPolicy` | `mysql:8.4` / `IfNotPresent` | 需要带 mysql 客户端和 bash |
| `imagePullSecrets` | `[]` | 私有仓库的拉取凭据 |
| `podLabels` / `podAnnotations` | `{}` | 加到 Pod 上，例如 `sidecar.istio.io/inject: "false"` |
| `podSecurityContext` / `securityContext` | 满足 restricted | 非 root（65534）、禁止提权、去掉所有 capability、根文件系统只读 |
| `resources` | 10m/32Mi，上限 200m/128Mi | |
| `nodeSelector` / `affinity` | `{}` | |
| `tolerations` | 容忍所有 | 任何节点池都能调度 |

`dsnSecret` 和 `connection` 必须二选一，都填或都不填会在安装时报错。

## 注意

- 探测 Pod 不会被任何 Service 选中，不接业务流量；不挂 ServiceAccount token。
- 密码写进 Pod 内 0600 的临时选项文件后从环境变量清掉，不进命令行、不进日志。
- `new` 探测每秒约 3 到 5 次新建连接，对数据库是很小但真实的负载；用完卸载。
- 集群启用了 NetworkPolicy 执行时，要给 `ops-probe` 放行到数据库端口的出站。
- 装了服务网格的集群要用 `podAnnotations` 关掉 sidecar 注入：否则测到的是经过 sidecar 的链路，Pod 也会因为 sidecar 不退出而不结束。
- 改了 values 要先 `helm uninstall` 再 `helm install`：探测 Pod 是裸 Pod，`helm upgrade` 不会让它重启。
