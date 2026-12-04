# postgres-outage-probe

测 PostgreSQL 在变更期间（升级、改机型、维护窗口、主备切换）中断了多久。在使用它的那个 K8s 集群里起一个探测 Pod，测的就是业务 Pod 到实例的真实链路。Cloud SQL、RDS、自建 PostgreSQL 都适用。

## 两路探测

| 名称 | 做什么 | 发现什么 |
|---|---|---|
| `new` | 每次新建连接并执行 `SELECT 1` | 新连接连不上 |
| `keep` | 保持一条连接，在同一条连接上反复执行 `SELECT 1` | 已有连接被断开 |

## 安装

命名、namespace、建 Secret 的步骤和 [mysql-outage-probe](../mysql-outage-probe#安装) 相同。

```bash
helm repo add infra https://skystoneops.github.io/ops-charts
helm install <实例名>-outage-probe infra/postgres-outage-probe --version 0.2.0 -n ops-probe \
  --set dsnSecret.name=<实例名>-outage-probe-dsn --set dsnSecret.key=dsn
```

连接串格式 `postgres://user:pass@host:port/db?sslmode=...`，原样交给 `psql` 解析。

密码单独存在 Secret 里时：

```bash
helm install <实例名>-outage-probe infra/postgres-outage-probe --version 0.2.0 -n ops-probe \
  --set connection.host=<host> --set connection.user=<user> --set connection.database=<db> \
  --set connection.sslmode=require \
  --set connection.passwordSecret.name=<secret> --set connection.passwordSecret.key=<password-key>
```

验证：`kubectl -n ops-probe logs <release> --tail=20`，有 `probe start`，一分钟后出现 `SUMMARY ... fail=0 ... state=UP`。

## 看结果与卸载

和 [mysql-outage-probe](../mysql-outage-probe#看结果) 相同。

## 参数

本 chart 专有的：

| 键 | 默认 | 说明 |
|---|---|---|
| `dsnSecret.name` / `.key` | - | 方式一：连接串所在的 Secret 和键 |
| `connection.host` / `.port` / `.user` | - / `5432` / - | 方式二：地址和用户名 |
| `connection.database` | `postgres` | 方式二：库名 |
| `connection.sslmode` | `prefer` | 方式二：`disable` / `allow` / `prefer` / `require` / `verify-ca` / `verify-full` |
| `connection.passwordSecret.name` / `.key` | - | 方式二：密码所在的 Secret 和键 |
| `image` | `postgres:16` | 需要带 psql 和 bash |

其余参数（`interval`、`keepalive`、`timeout`、`maxDurationSeconds`、`imagePullSecrets`、`podLabels`、`podAnnotations`、安全上下文、调度相关）与 [mysql-outage-probe](../mysql-outage-probe#参数) 相同。

## 注意

- 方式二直接用 psql 认的 `PGHOST` / `PGUSER` / `PGPASSWORD` 等环境变量。
- 改了 values 要先 `helm uninstall` 再 `helm install`。
