# tcp-outage-probe

测任意 TCP 端点在变更期间拒绝连接了多久，不需要凭据。适合没有现成客户端、或者只关心端口是否可达的场景（如 Kafka、MongoDB、内部服务）。只建立 TCP 连接，不验证协议层是否可用，也没有长连接探测。

## 安装

```bash
helm repo add infra https://skystoneops.github.io/infra-charts
helm install myport-probe infra/tcp-outage-probe -n <namespace> --kube-context <context> \
  --set target=<host>:<port>
```

## 看结果与卸载

```bash
kubectl -n <ns> logs <release> | grep -E 'OUTAGE|SUMMARY'
kubectl -n <ns> logs <release> > <release>.log
helm uninstall <release> -n <ns>
```

输出格式和 `interval`、`logEachProbe`、`timeout`、`tolerations` 参数与 [mysql-outage-probe](../mysql-outage-probe) 相同；镜像默认 `debian:bookworm-slim`（需要 bash 和 GNU coreutils）。

## 注意

- 端口能连上不代表服务可用：例如数据库正在启动时也可能已经接受 TCP 连接。需要协议层结论时用对应的 `*-outage-probe`。
- 改了 values 要先 `helm uninstall` 再 `helm install`。
