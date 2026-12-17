# 额度盒子 QuotaDeck — GitHub Actions 构建说明

这是一个 iOS 16+ 的 TrollStore 自定义额度小组件 App：
- 主 App：6 张可编辑卡片（标题、单位 GB/MB/元、剩余/总额、强调色、背景色、进度条）
- 数据来源：手动填写 / 订阅链接（V2Hub、V2Board、SSPanel、Xboard 的 `subscription-userinfo` 头，以及订阅体/base64 里的 `STATUS=` 行）/ JSON API（自填字段路径）
- 小组件：6 个独立卡片组件（小/中/大）+ 1 个额度总览（中/大）

## 构建步骤（手机也能操作）

1. 在 GitHub 新建一个空仓库（例如 `QuotaDeck`），不要勾选 README。
2. 把本目录里的所有文件上传到仓库根目录（保持 `App/`、`Shared/`、`Widget/`、`.github/`、`project.yml` 结构）。
   - 网页上传：进入仓库 → Add file → Upload files → 把文件夹拖进去（手机网页不稳时建议用 GitHub App 或电脑）。
3. 仓库页面 → Actions → 左侧 `Build QuotaDeck IPA` → Run workflow。
4. 等待约 5–10 分钟，进入该次运行 → 底部 Artifacts → 下载 `QuotaDeck-unsigned-ipa`。
5. 解压得到 `QuotaDeck-unsigned.ipa`，用 TrollStore 打开安装。

## 注意

- 工作流使用 `macos-15` 的 Xcode 构建，输出已 ad-hoc 签名并带 App Group entitlements 的 IPA；TrollStore 可直接安装。
- App Group 为 `group.com.ahao.quotadeck`。如果 TrollStore 环境不授予 App Group，主 App 会提示"共享 App Group 不可用"。这是数据共享的硬限制：iOS 小组件与主 App 只能通过 App Group 共享文件。
- 如果构建成功但安装后小组件读不到数据，请把 App 首次启动时的提示发我，我再做无 App Group 的兜底版本。

## 本地构建（有 Mac 时）

```bash
brew install xcodegen
xcodegen generate
xcodebuild -project QuotaDeck.xcodeproj -scheme QuotaDeck -configuration Release -sdk iphoneos CODE_SIGNING_ALLOWED=NO build
```
然后按 `.github/workflows/build.yml` 里的 `Ad-hoc sign with entitlements` 和 `Package TrollStore IPA` 两步打包。
