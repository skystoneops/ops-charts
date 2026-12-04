# infra-charts

运维工具类的 Helm chart。每个 chart 只是工具模板，不含任何环境配置、凭据和内部地址，GKE / EKS 都能直接安装。

```bash
helm repo add infra https://skystoneops.github.io/infra-charts
helm repo update
helm search repo infra
```

| chart | 用途 |
|---|---|
| [mysql-outage-probe](charts/mysql-outage-probe) | 测 MySQL 在变更期间的中断时长 |
| [redis-outage-probe](charts/redis-outage-probe) | 测 Redis 在变更期间的中断时长 |
| [postgres-outage-probe](charts/postgres-outage-probe) | 测 PostgreSQL 在变更期间的中断时长 |
| [tcp-outage-probe](charts/tcp-outage-probe) | 测任意 TCP 端点在变更期间拒绝连接的时长 |

## 约定

- 一个工具一个 chart，放在 `charts/<名字>/`，带自己的 README。每个 chart 自包含，不依赖其他 chart。
- 不写任何环境配置、凭据、内部地址和域名；示例用占位符。
- 改动 chart 必须同时升 `Chart.yaml` 的 `version`，版本号不变不会重新发布。

`*-outage-probe` 四个 chart 的 `files/loop.sh`、`templates/configmap.yaml`、`NOTES.txt` 内容相同，`pod.yaml` 只差 engine 名（tcp 另有差异）。各自维护、各自发版；改了其中一个，按需决定另外几个要不要跟进。

## 本地调试

```bash
helm lint charts/<name>
helm install <release> charts/<name> -n <ns> --set ...
```

## 发布

改动合入 `main` 后，GitHub Actions（`.github/workflows/release.yaml`）用 chart-releaser 打包：为每个新版本建一个 GitHub Release，并更新 `gh-pages` 分支上的 `index.yaml`。

首次使用前要在仓库里建好空的 `gh-pages` 分支，并在 Settings -> Pages 里把来源设为 `gh-pages`。
