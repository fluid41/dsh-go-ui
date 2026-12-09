# dsh-go-remote

给 [dsh-go](https://github.com/ccch1mneyyy/dsh-go) 加一种主机：**直连一个 DSH Web 端点**
（`https://host:port/`，可选带 launch token），和其它远程主机并列。除此之外不动上游任何行为。

本仓库**不存 dsh-go 源码**，只存补丁和构建脚本。GitHub Actions 每次拉上游的固定提交、
打上 `patch/` 里的补丁、再编译 APK。跟随上游只需要更新 `UPSTREAM_SHA`。

## 结构

```
patch/            上游之上的补丁(按 git apply -p1 应用)
signing/          固定的发布签名(构建之间必须一致,否则手机装不上更新)
.github/workflows 拉上游 → 打补丁 → flutter build apk
```

## 新增的东西

- `HostKind.url`：一种直连主机，地址 + 可选 token。
- `app/lib/remote/url/url_host_config.dart`：地址配置；token 走系统加密存储。
- `app/lib/state/remote_trust.dart`：首次连接手动信任证书（自签端点没有第三方可核对，
  第一次连到陌生证书时把签发者、有效期和 SHA-1 指纹摆出来让人确认）。
- `app/lib/ui/remote/url_host_page.dart`：填地址/令牌、确认证书的页面。

## 构建

push 到 `main` 或手动触发 `Build APK`。产物：`apk-arm64-<sha>`，装机包名
`io.github.fluid41.dshui`（与原版 DSH Go 不同，两者可共存）。

## 跟随上游

1. 改 `.github/workflows/build.yml` 里的 `UPSTREAM_SHA`。
2. 本地 `git clone` 该提交，`git apply` 现有补丁；冲突就按上游的新代码改一版补丁。
3. 推上去，构建通过即可。

## 许可证

dsh-go 是 AGPL-3.0 的衍生作品，本补丁仓库同样按 AGPL-3.0 提供；补丁本身不复制上游代码，
但应用补丁后的产物受上游许可证约束。见 [LICENSE](LICENSE)。
