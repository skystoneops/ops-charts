# ops-charts

运维工具类的 Helm chart。每个 chart 只是工具模板，不含任何环境配置、凭据和内部地址，GKE、EKS 和自建集群都能直接安装。

```bash
helm repo add infra https://skystoneops.github.io/ops-charts
helm repo update infra
helm search repo infra/ --versions
```

## 工具清单

| chart | 用途 | 需要凭据 |
|---|---|---|
| [mysql-outage-probe](charts/mysql-outage-probe) | 测 MySQL 在变更期间的中断时长（新建连接 + 长连接） | 是 |
| [postgres-outage-probe](charts/postgres-outage-probe) | 测 PostgreSQL 在变更期间的中断时长（新建连接 + 长连接） | 是 |
| [redis-outage-probe](charts/redis-outage-probe) | 测 Redis 在变更期间的中断时长（新建连接 + 长连接） | 开了 AUTH 时要 |
| [tcp-outage-probe](charts/tcp-outage-probe) | 测任意 TCP 端点在变更期间连不上的时长 | 否 |

用法、参数、结果怎么读，见各 chart 的 README。

## outage-probe 怎么用

给数据库、缓存或任意端点做一次有中断风险的变更（升级、改机型、维护窗口、主备切换）时：

1. **变更前**在业务所在的集群装上对应的 probe，看一分钟的 `SUMMARY` 确认基线是 `fail=0`。
2. **做变更**，期间不用盯着。
3. **变更后**用 `kubectl logs <release> | grep -E 'OUTAGE|SUMMARY'` 读出每段中断的起止和时长。
4. **留档并卸载**：先把日志存到文件，再 `helm uninstall`。忘了卸载时，Pod 默认 6 小时后自动结束。

一次变更涉及几个实例就装几个 release，互不影响。

## 命名与 namespace

| 对象 | 规则 | 例 |
|---|---|---|
| release / Pod | `<被测对象名>-outage-probe` | `orders-db-outage-probe` |
| 连接串 Secret | `<release>-dsn`，键 `dsn` | `orders-db-outage-probe-dsn` |
| 密码 Secret（postgres、redis 的方式二） | `<release>-password`，键 `password` | `orders-db-outage-probe-password` |
| namespace | 统一 `ops-probe`，不放进业务 namespace | |

按被测对象命名，不按应用命名：`helm list -n ops-probe` 和日志里一眼能看出测的是哪个实例，用完整个 namespace 里的东西都可以清掉。探测 Pod 和业务 Pod 在同一个集群，到实例的网络链路相同；集群启用了 NetworkPolicy 执行时，要给 `ops-probe` 放行出站。

## 编写约定

- 一个工具一个 chart，放在 `charts/<名字>/`，带自己完整的 README，不依赖其他 chart。
- 不写任何环境配置、凭据、内部地址和域名；示例用占位符。
- 默认满足 Pod Security「restricted」（非 root、禁止提权、去掉所有 capability、seccomp RuntimeDefault、根文件系统只读、不挂 ServiceAccount token），开了 restricted 的 namespace 也能装。
- 每个 chart 在 `ci/*-values.yaml` 放 lint 用的 values，每种连接方式一份；`ci/` 由 `.helmignore` 排除，不进发布包。
- 改动 chart 必须同时升 `Chart.yaml` 的 `version`，版本号不变不会重新发布。README 里的安装命令写 `--version <版本>`，不写具体版本号。

`*-outage-probe` 四个 chart 的 `files/loop.sh`、`templates/_helpers.tpl`、`templates/pod.yaml`、`templates/configmap.yaml`、`templates/NOTES.txt` 内容相同。引擎相关的只有 `files/engine.sh`、`templates/_engine.tpl`（参数校验与环境变量）和 `values.yaml` 的连接部分。改了共用文件，四个一起改、一起升版本。

## 本地调试

```bash
helm lint --strict charts/<name> -f charts/<name>/ci/<x>-values.yaml
helm template t charts/<name> -f charts/<name>/ci/<x>-values.yaml
helm install <release> charts/<name> -n ops-probe --set ...
```

## CI 与发布

| 工作流 | 触发 | 做什么 |
|---|---|---|
| `.github/workflows/lint.yaml` | PR，以及推到 `main`；改了 `charts/**` | 对每个 chart 的每份 `ci/*-values.yaml` 跑 `helm lint --strict` 和 `helm template` |
| `.github/workflows/release.yaml` | 推到 `main`；改了 `charts/**` | chart-releaser 打包：每个新版本建一个 GitHub Release，并更新 `gh-pages` 分支上的 `index.yaml`；GitHub Pages 从 `gh-pages` 分支对外提供 |

两个工作流并行运行，发布不等 lint 结果。直接推 `main` 时，chart 即使渲染不了也会发布出去，lint 只能事后报红。没把握的改动先开 PR，等 lint 通过再合并。

发布后验证：

```bash
helm repo update infra
helm search repo infra/<name> --versions
```
