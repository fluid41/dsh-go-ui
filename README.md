# dsh-go-ui

DeepSeek Harness 的原生手机界面，接到**已有的远程 DSH Web 端点**上。

Derived from [`ccch1mneyyy/dsh-go`](https://github.com/ccch1mneyyy/dsh-go) (AGPL-3.0).

## 这个仓库是什么

只保留 dsh-go 的原生 UI 层，砍掉与"手机本机运行"和 dsh-go 自有远程传输有关的一切：

- 不打包 PRoot Linux 环境，不在手机上跑 `dsh web`
- 不含手机操控（无障碍控制、截屏、自动化）
- 不含引擎补丁与补丁固定表（`runtime/`、`pins.json`）
- 不含 dsh-go 的 WebRTC / LAN / TURN / SSH / 中继传输（`packages/dsh_remote`）

连接目标是我们自己的远程端点：一个 HTTPS 反向代理，转发到桌面端本机 DSH Web。

## 结构

```
app/                     Flutter 应用（界面、状态、l10n）
packages/dsh_client/     纯 Dart 的 DSH 客户端（HTTP / SSE / RPC）
```

## 构建

本地不需要装 Flutter，构建全部走 GitHub Actions：

- push 或手动触发 `Build APK` workflow
- 产物：`dsh-go-ui-arm64-<sha>.apk`

## 许可证

AGPL-3.0，见 [LICENSE](LICENSE)。本仓库是 dsh-go 的衍生作品，保留相同的许可证。
