# mysql-outage-probe

测 MySQL 在变更期间（升级 edition、改机型、维护窗口、主备切换）中断了多久。在使用它的那个 K8s 集群里起一个探测 Pod，测的就是业务 Pod 到实例的真实链路。Cloud SQL、RDS、自建 MySQL 都适用。

## 两路探测

| 名称 | 做什么 | 发现什么 |
|---|---|---|
| `new` | 每次新建连接并执行 `SELECT 1` | 新连接连不上（实例重启、切换、网络中断） |
| `keep` | 保持一条连接，在同一条连接上反复执行 `SELECT 1` | 已有连接被断开（应用连接池里的连接会遇到的情况） |

## 安装

```bash
helm repo add infra https://skystoneops.github.io/infra-charts
helm install mydb-probe infra/mysql-outage-probe -n <namespace> --kube-context <context> \
  --set dsnSecret.name=<app-secret> --set dsnSecret.key=<dsn-key>
```

Secret 要和 release 在同一个 namespace，一般直接用业务自己的 Secret，和应用同库同账号。连接串支持 `user:pass@tcp(host:port)/db`（Go 驱动格式）和 `mysql://user:pass@host:port/db`。

## 看结果

```bash
kubectl -n <ns> logs <release> | grep -E 'OUTAGE|SUMMARY'
```

```
2026-12-04T12:00:43.166Z keep OUTAGE_START ERROR 2013 (HY000) at line 311: Lost connection to MySQL server during query
2026-12-04T12:00:43.558Z keep OUTAGE_END duration=0.394s
2026-12-04T12:01:33.957Z new SUMMARY probes=404 fail=0 outages=0 max_latency=211ms state=UP
```

- `OUTAGE_START` 带第一条报错，`OUTAGE_END` 给出这段中断的时长（从第一次失败开始到第一次成功结束）。
- `SUMMARY` 每分钟一行，Pod 被删除时再打一行。

卸载会删掉 Pod 和它的日志，要留档先保存：

```bash
kubectl -n <ns> logs <release> > <release>.log
helm uninstall <release> -n <ns>
```

## 参数

| 键 | 默认 | 说明 |
|---|---|---|
| `dsnSecret.name` / `.key` | - | 必填，连接串所在的 Secret 和键 |
| `interval` | `0.2` | 两次探测间隔（秒）。加上单次探测本身的耗时，实际约每 0.2 到 0.3 秒一次 |
| `keepalive` | `true` | 是否开 `keep` 探测 |
| `logEachProbe` | `false` | 每次探测都打一行；默认只打失败和汇总 |
| `timeout` | `3` | 单次探测超时（秒） |
| `image` | `mysql:8.4` | 需要带 mysql 客户端和 bash；拉不到 Docker Hub 的集群换成内网仓库地址 |
| `tolerations` | 容忍所有 | 任何节点池都能调度 |

## 注意

- 探测 Pod 不会被任何 Service 选中，不接业务流量。
- 密码写进 Pod 内 0600 的临时选项文件后从环境变量清掉，不进命令行、不进日志。
- `new` 探测每秒约 3 到 5 次新建连接，对数据库是很小但真实的负载；用完卸载。
- 改了 values 要先 `helm uninstall` 再 `helm install`：探测 Pod 是裸 Pod，`helm upgrade` 不会让它重启。
