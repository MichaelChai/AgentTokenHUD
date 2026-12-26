# AgentTokenHUD

一款面向 macOS 的原生轻量级多 AI Coding Agent 监控工具，同时提供 **常驻菜单栏面板（Menu Bar Popover）** 与 **可拖拽跨全屏置顶悬浮窗（Floating HUD）**。

首批支持：
- **Google Antigravity**
- **OpenAI Codex**
- **Grok Build（原 Cursor）**

## 核心特性

- **双形态自由切换，零强制遮挡**
  - **常驻菜单栏**：点击展开完整仪表盘，右键菜单一键切换悬浮窗显示/隐藏；即使关闭桌面悬浮窗，菜单栏也能查看全部 Agent 数据。
  - **置顶悬浮窗（Floating HUD）**：基于原生 AppKit `NSPanel`（`.nonactivatingPanel` + `.floating` + `.canJoinAllSpaces` + `.fullScreenAuxiliary`），支持在全屏应用上方置顶且不抢占输入焦点。支持 **胶囊条（Pill）** 与 **迷你卡片（Card）** 两种形态切换，以及鼠标点击穿透锁定。
- **会话级精确监控**
  - 每条对话使用的**模型名称**、**Token 消耗拆分**（新增输入 / 缓存命中 / 输出 / 独立思考 Token）、**缓存命中率**、**API 折算费用**、**上下文窗口占比**与**实时/平均生成速率（tok/s）**。
  - 内置 **「最近活跃 / 今天 / 本周 / 本月 / 全部」** 时间过滤、按 Agent 筛选以及「含/不含子 Agent」开关。
- **多周期额度与耗尽预测（Depletion Pacing）**
  - **5 小时滚动额度 / 周额度 / 月度账单周期**：支持展示剩余百分比与重置倒计时，并基于近 1 小时燃烧速率提前预警是否会在重置前耗尽。
  - **兼容原 Cursor 按月套餐**：Grok Build 支持切换「原 Cursor 按月套餐（可自定义每月 1–28 日账单重置日）」与「X 订阅周额度池」。
- **100% 本地只读 & 轻量低耗**
  - 原生 Swift 6 + SwiftUI + AppKit，零 Electron / Chromium 重型运行时，常驻内存极低。
  - 所有 SQLite 读取严格采用 `SQLITE_OPEN_READONLY` + `PRAGMA query_only = ON`，不锁 IDE、不读取浏览器 Cookie、不触发任何后台对话生成。

## 各 Agent 数据源与能力说明

| Agent | 本地日志来源 | Token & 思考消耗 | 5h / 周 / 月额度 |
| :--- | :--- | :--- | :--- |
| **Antigravity** | `~/.gemini/antigravity/brain/*/.system_generated/logs/transcript.jsonl` | 精确计入 `PLANNER_RESPONSE` 与 `CHECKPOINT`（思考消耗已计入 `output_tokens`） | 检测到 `agy` CLI 时低频只读调用 `agy usage --json` 获取官方 5h/周额度；未安装时自动降级为本地 5h/周/月滚动统计 |
| **Codex** | `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl` | 精确解析 `token_usage_record` / `token_count`，**独立展示 `reasoning_output_tokens`** | 直接解析日志中的 `rate_limits.primary`（5h）与 `secondary`（周）百分比与重置时间，毫秒时间戳推算 `tok/s` |
| **Grok Build（原 Cursor）** | `~/.grok/sessions/**/updates.jsonl`、只读 `state.vscdb`、`~/.grok/agent-host-daemon/sessions/*/session.sqlite` | 支持 TUI 与 `state.vscdb` 精确 Token 读取；兼容新版 daemon 会话元数据 | 支持原 Cursor 按月重置日统计与自定义软预算、网页一键直达；Teams 企业版可选配官方 Admin API Key |

## 下载安装（macOS Apple Silicon）

> 系统要求：macOS 14.0+，仅支持 Apple Silicon（M 系列芯片）。当前版本：`v1.0.0`。

1. 前往 [GitHub Releases](https://github.com/MichaelChai/AgentTokenHUD/releases) 下载最新的 `AgentTokenHUD-1.0.0-arm64.dmg`（或 `.zip`）。
2. 双击挂载 `.dmg`，将 `AgentTokenHUD.app` 拖入右侧 `Applications`（应用程序）文件夹。
3. **首次打开放行（开源免费自签名版本）**：由于本项目未购买付费 Apple 开发者公证证书，从网络下载后首次启动可能会触发 macOS 安全拦截，任选其一放行即可（仅首次需要）：
   - **图形界面**：打开 **系统设置 → 隐私与安全性**，滑到底部点击 **「仍要打开」**；
   - **终端命令**：
     ```bash
     xattr -cr /Applications/AgentTokenHUD.app
     ```

## 本地构建与导出安装包

环境要求：macOS 14.0+（Apple Silicon）、Swift 6.0+（已安装 Xcode 或 Command Line Tools）。

```bash
# 运行单元测试
swift test

# 命令行一键查看本机解析快照（调试/诊断用）
swift run AgentTokenHUD --snapshot

# 仅构建 .app 应用包（v1.0.0，arm64，自签名）
./scripts/bundle.sh

# 一键导出可分发的 DMG + ZIP 安装包及 SHA256SUMS.txt
./scripts/package-dmg.sh

# 启动应用
open dist/AgentTokenHUD.app
```

## GitHub Actions 自动发版

仓库已内置 [`.github/workflows/release.yml`](.github/workflows/release.yml)，当你推送任意 `v*` 标签（例如 `v1.0.0`）时，GitHub Actions 会自动在 Apple Silicon (`macos-15`) Runner 上运行测试、打包 `.dmg` / `.zip` / `SHA256SUMS.txt` 并发布到 GitHub Releases：

```bash
git tag v1.0.0
git push origin v1.0.0
```

也可以在 GitHub 仓库的 **Actions → Release macOS App → Run workflow** 中手动触发指定版本发版。

## 项目结构

```text
AgentTokenHUD/
├── Package.swift
├── scripts/bundle.sh                    # Release 构建、生成 Info.plist (LSUIElement=true) 并本地签名
├── Sources/
│   ├── AgentTokenCore/                  # 纯核心解析、FSEvents 监听、聚合与预测引擎（可独立单测）
│   │   ├── Models/UsageModels.swift
│   │   ├── Config/MonitorSettings.swift
│   │   ├── Pricing/PricingTable.swift
│   │   ├── Utilities/
│   │   ├── Watchers/DirectoryWatcher.swift
│   │   ├── Providers/                   # AntigravityProvider / CodexProvider / GrokBuildProvider
│   │   ├── Aggregation/MetricsAggregator.swift
│   │   └── Engine/MonitorEngine.swift
│   └── AgentTokenHUD/                   # macOS SwiftUI + AppKit 菜单栏与 NSPanel 悬浮窗
│       ├── Store/UsageStore.swift
│       ├── App/                         # AppDelegate / FloatingHUDPanel / Main
│       └── Views/                       # MenuBarPopoverView / FloatingHUDView / SettingsView
└── Tests/AgentTokenCoreTests/           # 单元测试套件
```

## License

MIT
