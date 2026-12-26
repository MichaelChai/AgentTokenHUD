# 发布与发版备忘（Maintainer Guide）

本文档仅供仓库维护者参考，记录如何验证、打包并通过 GitHub Actions 自动发布新版本。

## 1. 发版前检查

1. 更新版本号（如 `1.0.0` → `1.1.0`）：
   - `scripts/bundle.sh` 中的默认 `VERSION`
   - `scripts/package-dmg.sh` 中的默认 `VERSION`
   - `README.md` 中的下载版本号说明
2. 本地跑通测试与打包：
   ```bash
   swift test
   ./scripts/package-dmg.sh
   ```
3. 提交并推送 `main` 分支：
   ```bash
   git add .
   git commit -m "chore: prepare release v1.0.0"
   git push origin main
   ```

## 2. 触发 GitHub Actions 自动发版

仓库已配置 [`.github/workflows/release.yml`](.github/workflows/release.yml)，支持两种触发方式：

### 方式 A：推送 Git Tag（推荐）
推送任意 `v*` 标签后，GitHub Actions 会自动在 Apple Silicon (`macos-15`) Runner 上运行 `swift test`、打包 `AgentTokenHUD-<version>-arm64.dmg` / `.zip` / `SHA256SUMS.txt`，并自动创建或更新对应的 GitHub Release：

```bash
git tag v1.0.0
git push origin v1.0.0
```

### 方式 B：网页端手动触发
在 GitHub 仓库页面进入 **Actions → Release macOS App → Run workflow**，输入版本号（不含 `v`，如 `1.0.0`）即可触发构建与发布。

## 3. 重新发布同一版本（可选）

如果同一 tag 需要修正后重新打包，可在推送新提交后移动 tag，工作流会自动覆盖该 Release 的附件（`--clobber`）：

```bash
git tag -f v1.0.0
git push -f origin v1.0.0
```
