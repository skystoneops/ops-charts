# tcp-outage-probe

测任意 TCP 端点在变更期间拒绝连接了多久，不需要凭据。适合没有现成客户端、或者只关心端口是否可达的场景（如 Kafka、MongoDB、内部服务）。只建立 TCP 连接，不验证协议层是否可用，也没有长连接探测。

## 安装

命名和 namespace 按仓库 README 的[约定](../../README.md#命名与-namespace)。

```bash
helm repo add infra https://skystoneops.github.io/ops-charts
helm install <目标名>-outage-probe infra/tcp-outage-probe --version 0.2.0 -n ops-probe \
  --set target=<host>:<port>
```

验证：`kubectl -n ops-probe logs <release> --tail=20`，有 `probe start`，一分钟后出现 `SUMMARY ... fail=0 ... state=UP`。

## 看结果与卸载

和 [mysql-outage-probe](../mysql-outage-probe#看结果) 相同，卸载时没有 Secret 要删。

## 参数

| 键 | 默认 | 说明 |
|---|---|---|
| `target` | - | 必填，`host:port` |
| `image` | `debian:bookworm-slim` | 需要 bash 和 GNU coreutils |

其余参数（`interval`、`timeout`、`maxDurationSeconds`、`imagePullSecrets`、`podLabels`、`podAnnotations`、安全上下文、调度相关）与 [mysql-outage-probe](../mysql-outage-probe#参数) 相同；没有 `keepalive`。

## 注意

- 端口能连上不代表服务可用：例如数据库正在启动时也可能已经接受 TCP 连接。需要协议层结论时用对应的 `*-outage-probe`。
- 改了 values 要先 `helm uninstall` 再 `helm install`。
