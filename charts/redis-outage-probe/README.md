# redis-outage-probe

测 Redis 在变更期间（升级版本、扩缩容、维护窗口、主备切换）中断了多久。在使用它的那个 K8s 集群里起一个探测 Pod，测的就是业务 Pod 到实例的真实链路。Memorystore、ElastiCache、自建 Redis 都适用。

## 两路探测

| 名称 | 做什么 | 发现什么 |
|---|---|---|
| `new` | 每次新建连接并执行 `PING` | 新连接连不上 |
| `keep` | 保持一条连接，在同一条连接上反复 `PING` | 已有连接被断开 |

## 安装

```bash
helm repo add infra https://skystoneops.github.io/infra-charts
helm install myredis-probe infra/redis-outage-probe -n <namespace> --kube-context <context> \
  --set dsnSecret.name=<app-secret> --set dsnSecret.key=<redis-url-key>
```

连接串格式 `redis://:pass@host:port/0`；`rediss://` 走 TLS（不校验证书）。Secret 要和 release 在同一个 namespace。

## 看结果与卸载

```bash
kubectl -n <ns> logs <release> | grep -E 'OUTAGE|SUMMARY'
kubectl -n <ns> logs <release> > <release>.log
helm uninstall <release> -n <ns>
```

输出格式和各参数（`interval`、`keepalive`、`logEachProbe`、`timeout`、`tolerations`）与 [mysql-outage-probe](../mysql-outage-probe) 相同；镜像默认 `redis:7`。

## 注意

- 托管 Redis（如 Memorystore）通常禁用 `CLIENT KILL`，无法人为断开连接来验证 `keep`；它会在实例真正断开连接时报出来。
- 改了 values 要先 `helm uninstall` 再 `helm install`。
