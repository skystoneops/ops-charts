# postgres-outage-probe

测 PostgreSQL 在变更期间（升级、改机型、维护窗口、主备切换）中断了多久。在使用它的那个 K8s 集群里起一个探测 Pod，测的就是业务 Pod 到实例的真实链路。Cloud SQL、RDS、自建 PostgreSQL 都适用。

## 两路探测

| 名称 | 做什么 | 发现什么 |
|---|---|---|
| `new` | 每次新建连接并执行 `SELECT 1` | 新连接连不上 |
| `keep` | 保持一条连接，在同一条连接上反复执行 `SELECT 1` | 已有连接被断开 |

## 安装

```bash
helm repo add infra https://skystoneops.github.io/infra-charts
helm install mypg-probe infra/postgres-outage-probe -n <namespace> --kube-context <context> \
  --set dsnSecret.name=<app-secret> --set dsnSecret.key=<dsn-key>
```

连接串格式 `postgres://user:pass@host:port/db?sslmode=...`，原样交给 `psql` 解析。Secret 要和 release 在同一个 namespace。

## 看结果与卸载

```bash
kubectl -n <ns> logs <release> | grep -E 'OUTAGE|SUMMARY'
kubectl -n <ns> logs <release> > <release>.log
helm uninstall <release> -n <ns>
```

输出格式和各参数与 [mysql-outage-probe](../mysql-outage-probe) 相同；镜像默认 `postgres:16`。

## 注意

- 这个 chart 还没有在真实实例上验证过，第一次使用时先确认 `probe start` 之后一分钟的 `SUMMARY` 里 `fail=0`。
- 改了 values 要先 `helm uninstall` 再 `helm install`。
