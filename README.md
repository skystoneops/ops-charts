# ops-charts

运维工具类的 Helm chart。每个 chart 只是工具模板，不含任何环境配置、凭据和内部地址，GKE / EKS 都能直接安装。

```bash
helm repo add infra https://skystoneops.github.io/ops-charts
helm repo update
helm search repo infra
```

| chart | 用途 |
|---|---|
| [mysql-outage-probe](charts/mysql-outage-probe) | 测 MySQL 在变更期间的中断时长 |
| [redis-outage-probe](charts/redis-outage-probe) | 测 Redis 在变更期间的中断时长 |
| [postgres-outage-probe](charts/postgres-outage-probe) | 测 PostgreSQL 在变更期间的中断时长 |
| [tcp-outage-probe](charts/tcp-outage-probe) | 测任意 TCP 端点在变更期间拒绝连接的时长 |

## 命名与 namespace

| 对象 | 规则 | 例 |
|---|---|---|
| release / Pod | `<被测实例名>-outage-probe` | `orders-db-outage-probe` |
| Secret | `<release>-dsn`，键 `dsn` | `orders-db-outage-probe-dsn` |
| namespace | 统一 `ops-probe`，不放进业务 namespace | |

按被测对象命名而不是按应用命名，`helm list` 和日志里一眼能看出测的是哪个实例。探测 Pod 在同一个集群里，到实例的网络链路和业务 Pod 相同；集群启用了 NetworkPolicy 执行时，要给 `ops-probe` 放行出站。

## 约定

- 一个工具一个 chart，放在 `charts/<名字>/`，带自己的 README。每个 chart 自包含，不依赖其他 chart。
- 不写任何环境配置、凭据、内部地址和域名；示例用占位符。
- 改动 chart 必须同时升 `Chart.yaml` 的 `version`，版本号不变不会重新发布。

- 默认满足 Pod Security「restricted」（非 root、禁止提权、去掉所有 capability、根文件系统只读、不挂 ServiceAccount token），开了 restricted 的 namespace 也能装。
- 每个 chart 在 `ci/*-values.yaml` 放 lint 用的 values，每种连接方式一份。

`*-outage-probe` 四个 chart 的 `files/loop.sh`、`templates/_helpers.tpl`、`pod.yaml`、`configmap.yaml`、`NOTES.txt` 内容相同；引擎相关的只有 `files/engine.sh`、`templates/_engine.tpl`（参数校验与环境变量）和 `values.yaml` 的连接部分。各自维护、各自发版；改了共用文件，四个一起改、一起升版本。

## 本地调试

```bash
helm lint --strict charts/<name> -f charts/<name>/ci/<x>-values.yaml
helm install <release> charts/<name> -n ops-probe --set ...
```

## CI 与发布

PR 和 `main` 上改了 `charts/**` 时，`.github/workflows/lint.yaml` 对每个 chart 的每份 `ci/*-values.yaml` 跑 `helm lint --strict` 和 `helm template`。

改动合入 `main` 后，GitHub Actions（`.github/workflows/release.yaml`）用 chart-releaser 打包：为每个新版本建一个 GitHub Release，并更新 `gh-pages` 分支上的 `index.yaml`。

首次使用前要在仓库里建好空的 `gh-pages` 分支，并在 Settings -> Pages 里把来源设为 `gh-pages`。
