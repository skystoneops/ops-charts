# redis-outage-probe

测 Redis 在变更期间（升级版本、扩缩容、维护窗口、主备切换）中断了多久。在使用它的那个 K8s 集群里起一个探测 Pod，测的就是业务 Pod 到实例的真实链路。Memorystore、ElastiCache、自建 Redis 都适用。

## 两路探测

| 名称 | 做什么 | 发现什么 |
|---|---|---|
| `new` | 每次新建连接并执行 `PING` | 新连接连不上 |
| `keep` | 保持一条连接，在同一条连接上反复 `PING` | 已有连接被断开 |

## 安装

命名、namespace、建 Secret 的步骤和 [mysql-outage-probe](../mysql-outage-probe#安装) 相同。

```bash
helm repo add infra https://skystoneops.github.io/ops-charts
helm install <实例名>-outage-probe infra/redis-outage-probe --version 0.2.0 -n ops-probe \
  --set dsnSecret.name=<实例名>-outage-probe-dsn --set dsnSecret.key=dsn
```

连接串格式 `redis://[user]:pass@host:port/0`；`rediss://` 走 TLS（不校验证书）。

没开 AUTH 的实例不需要任何 Secret：

```bash
helm install <实例名>-outage-probe infra/redis-outage-probe --version 0.2.0 -n ops-probe \
  --set connection.host=<host>
```

有密码时再加 `--set connection.passwordSecret.name=<secret> --set connection.passwordSecret.key=<password-key>`；TLS 加 `--set connection.tls=true`。

验证：`kubectl -n ops-probe logs <release> --tail=20`，有 `probe start`，一分钟后出现 `SUMMARY ... fail=0 ... state=UP`。

## 看结果与卸载

和 [mysql-outage-probe](../mysql-outage-probe#看结果) 相同。

## 参数

本 chart 专有的：

| 键 | 默认 | 说明 |
|---|---|---|
| `dsnSecret.name` / `.key` | - | 方式一：连接串所在的 Secret 和键 |
| `connection.host` / `.port` | - / `6379` | 方式二：地址 |
| `connection.db` | `0` | 方式二：DB 编号 |
| `connection.user` | 空 | 方式二：ACL 用户名，不用 ACL 留空 |
| `connection.tls` | `false` | 方式二：走 TLS（不校验证书） |
| `connection.passwordSecret.name` / `.key` | 空 | 方式二：密码所在的 Secret 和键；没开 AUTH 留空 |
| `image` | `redis:7` | 需要带 redis-cli 和 bash |

其余参数与 [mysql-outage-probe](../mysql-outage-probe#参数) 相同。

## 注意

- 方式二的密码放在 `REDISCLI_AUTH` 环境变量里由 redis-cli 自己读，不进命令行。
- 托管 Redis（如 Memorystore）通常禁用 `CLIENT KILL`，无法人为断开连接来验证 `keep`；它会在实例真正断开连接时报出来。
- 改了 values 要先 `helm uninstall` 再 `helm install`。
