# AgentTokenHUD

一款面向 macOS 的原生轻量级多 AI Coding Agent 监控工具，同时提供 **常驻菜单栏面板（Menu Bar Popover）** 与 **可拖拽跨全屏置顶悬浮窗（Floating HUD）**。

v2.0 升级为「**完全通用的核心引擎 + 动态模型目录 + 声明式 JSONL / 外部脚本插件 + 极薄特化适配器**」架构：
- **主力内置适配器**：**Google Antigravity**、**OpenAI Codex**、**Grok Build（原 Cursor）**
- **内置零配置声明式模板**（仅在检测到本机日志目录时自动展示，未安装不占界面）：**Claude Code**、**Gemini CLI**、**Grok TUI**
- **自由扩展**：在 `~/.config/agenttokenhud/providers/` 放入 JSON 规则或脚本插件即可免编译热加载接入任意 Coding Agent。

## 核心特性

- **双形态自由切换，零强制遮挡**
  - **常驻菜单栏**：点击展开完整仪表盘，右键菜单一键切换悬浮窗显示/隐藏；即使关闭桌面悬浮窗，菜单栏也能查看全部 Agent 数据。
  - **置顶悬浮窗（Floating HUD）**：基于原生 AppKit `NSPanel`（`.nonactivatingPanel` + `.floating` + `.canJoinAllSpaces` + `.fullScreenAuxiliary`），支持在全屏应用上方置顶且不抢占输入焦点。支持 **胶囊条（Pill）** 与 **迷你卡片（Card）** 两种形态切换，以及鼠标点击穿透锁定。
  - **现代 macOS 26/27 原生交互与系统集成**：支持 **App Intents / Spotlight / 快捷指令**（动态 `AgentAppEntity` 自动发现所有内置与插件 Agent，支持一键开关悬浮窗、切换形态、带交互按钮的额度卡片）；在 macOS 27+ 上支持直接拖拽排序 Agent 卡片；对话行支持左键展开、悬停快捷按钮与右键菜单（固定到悬浮窗 / 复制摘要）。
- **动态模型目录（告别硬编码单价与上下文上限）**
  - 字段级优先级链：**用户覆写 `model_overrides.json` → 平台专属特例规则（如 Antigravity Gemini 4 512K 上限）→ 客户端本地自动缓存（Codex `models_cache.json` / Grok `model-catalog.json`）→ LiteLLM 云端开源价格库（每日最多后台静默同步一次，支持离线缓存与自定义 URL）→ 轻量化家族兜底**。
- **会话级精确监控 & Schema 漂移提示**
  - 每条对话使用的**模型名称**、**Token 消耗拆分**（新增输入 / 缓存命中 / 缓存写入 / 输出 / 独立思考 Token）、**缓存命中率**、**API 折算费用**、**上下文窗口占比**与**实时/平均生成速率（tok/s）**。
  - 内置 **「最近活跃 / 今天 / 本周 / 本月 / 全部」** 时间过滤、动态 Agent 筛选以及「含/不含子 Agent」开关。
  - 声明式 Provider 若检测到近 7 天有活跃写入的非空日志但解析出 0 条 Turn，将在卡片中明确提示「上游格式可能已变更」，不再静默显示 0。
- **多周期额度与耗尽预测（Depletion Pacing）**
  - **5 小时滚动额度 / 周额度 / 月度账单周期**：支持展示剩余百分比与重置倒计时，并基于近 1 小时燃烧速率提前预警是否会在重置前耗尽。
  - **兼容原 Cursor 按月套餐**：Grok Build 支持切换「原 Cursor 按月套餐（可自定义每月 1–28 日账单重置日）」与「X 订阅周额度池」。
- **100% 本地只读 & 安全边界**
  - 原生 Swift 6 + SwiftUI + AppKit，零 Electron / Chromium 重型运行时，常驻内存极低。
  - 所有 SQLite 读取严格采用 `SQLITE_OPEN_READONLY` + `PRAGMA query_only = ON`，不锁 IDE、不读取浏览器 Cookie、不触发任何后台对话生成；外部脚本插件默认关闭，须在设置中显式开启。

## 各 Agent 数据源与能力说明

| Agent | 类型 | 本地日志来源 | Token & 思考消耗 | 5h / 周 / 月额度 |
| :--- | :--- | :--- | :--- | :--- |
| **Antigravity** | 特化适配器 | `~/.gemini/antigravity/brain/*/.system_generated/logs/transcript.jsonl` | 精确计入 `PLANNER_RESPONSE` 与 `CHECKPOINT`（思考消耗已计入 `output_tokens`） | 检测到 `agy` CLI 时低频只读调用 `agy usage --json` 获取官方 5h/周额度；未安装时自动降级为本地滚动统计 |
| **Codex** | 特化适配器 | `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl` + `~/.codex/models_cache.json` | 精确解析 `token_usage_record` / `token_count`，**独立展示 `reasoning_output_tokens`** | 直接解析日志中的 `rate_limits.primary`（5h）与 `secondary`（周）百分比与重置时间，毫秒时间戳推算 `tok/s` |
| **Grok Build（原 Cursor）** | 特化适配器 | 只读 `state.vscdb`、`~/.grok/agent-host-daemon/sessions/*/session.sqlite`、`~/.grok/build-desktop/model-catalog.json` | 精确读取 `state.vscdb` Token 与耗时，兼容新版 daemon 会话元数据 | 支持原 Cursor 按月重置日统计与自定义软预算、网页一键直达；Teams 企业版可选配官方 Admin API Key |
| **Claude Code** | 内置声明式模板 | `~/.claude/projects/**/*.jsonl`、`~/.config/claude/projects/**/*.jsonl` | 独立解析 `input` / `cache_read` / `cache_creation` / `output` / `thinking_tokens` | 自动汇总本地 5h / 周 / 月统计（未安装目录时自动隐藏） |
| **Gemini CLI** | 内置声明式模板 | `~/.gemini/tmp/**/chats/*.json*` | 解析会话 JSON 数组中的 `input` / `cached` / `output` / `thoughts` | 自动汇总本地周 / 月统计（未安装目录时自动隐藏） |
| **Grok TUI** | 内置声明式模板 | `~/.grok/sessions/**/updates.jsonl` | 解析 `tokenUsage` 与 `durationMs` 精确速率 | 自动汇总本地周 / 月统计（未安装目录时自动隐藏） |

## v2.0 扩展与自定义指南

### 1. 自定义模型价格与上下文覆写（`model_overrides.json`）

在 `~/Library/Application Support/AgentTokenHUD/model_overrides.json`（或 `~/.config/agenttokenhud/model_overrides.json`）中写入规则，**优先级最高**，可覆写任意内置规则、客户端缓存或 LiteLLM 数据：

```json
{
  "schemaVersion": 1,
  "rules": [
    {
      "model": "claude-sonnet-4-5",
      "displayName": "Claude Sonnet 4.5 (Corp)",
      "contextWindow": 200000,
      "rates": {
        "uncachedInputPer1M": 2.4,
        "cacheReadPer1M": 0.24,
        "cacheWritePer1M": 3.0,
        "outputPer1M": 12.0
      }
    },
    {
      "matchPrefix": "gemini-4",
      "agentId": "antigravity",
      "contextWindow": 512000
    }
  ]
}
```

### 2. 零代码接入新 Agent（声明式 JSONL：`~/.config/agenttokenhud/providers/*.json`）

将 JSON 配置文件放入 `~/.config/agenttokenhud/providers/`，应用通过 `FSEvents` 自动热加载（同 `agent.id` 可覆盖内置模板）：

```json
{
  "schemaVersion": 1,
  "kind": "jsonl",
  "agent": {
    "id": "myAgent",
    "displayName": "My CLI Agent",
    "shortName": "MYA",
    "subtitle": "Custom Coding CLI",
    "symbolName": "bolt.horizontal.fill",
    "accentHex": "#8B5CF6",
    "dashboardURL": "https://example.com/usage",
    "supportsFiveHourWindow": false
  },
  "source": {
    "rootPaths": ["~/.my-agent/sessions"],
    "filePattern": "*.jsonl",
    "recursive": true
  },
  "mapping": {
    "eventFilterKeywords": ["\"usage\""],
    "timestampPaths": ["timestamp", "created_at"],
    "modelPaths": ["message.model", "model"],
    "titlePaths": ["summary", "message.content"],
    "sessionIdFrom": "filename",
    "usagePaths": {
      "input": ["usage.input_tokens"],
      "cacheRead": ["usage.cache_read_input_tokens"],
      "cacheWrite": ["usage.cache_creation_input_tokens"],
      "output": ["usage.output_tokens"],
      "reasoning": ["usage.reasoning_tokens"]
    },
    "inputIncludesCache": false
  }
}
```

### 3. 外部脚本插件（`~/.config/agenttokenhud/providers/*.plugin.json`）

适合接入企业私有网关、自建配额接口或其他非 JSONL 工具。**安全边界：默认关闭**，需在 **设置 → 模型与插件** 中手动开启「允许运行外部插件脚本」，单次执行超时上限 8 秒：

```json
{
  "schemaVersion": 1,
  "kind": "script",
  "agent": {
    "id": "corpGateway",
    "displayName": "Corp Gateway",
    "shortName": "CGW",
    "subtitle": "Internal LLM Proxy",
    "symbolName": "network",
    "accentHex": "#10B981"
  },
  "script": {
    "executablePath": "~/.config/agenttokenhud/providers/fetch_gateway.py",
    "arguments": ["--json"],
    "pollIntervalSeconds": 60,
    "timeoutSeconds": 8,
    "readOnlyDescription": "只读查询内网网关用量"
  }
}
```

脚本向 `stdout` 输出标准 `ProviderPluginOutput` JSON（`isDetected`、`planLabel`、`statusNote`、`sessions`、`turns`、`quotas`）即可直接显示在菜单栏、悬浮窗与 Spotlight 快捷指令中。

## 下载安装（macOS Apple Silicon）

> 系统要求：macOS 26.0+，仅支持 Apple Silicon（M 系列芯片）。当前版本：`v2.0.0`。

1. 前往 [GitHub Releases](https://github.com/MichaelChai/AgentTokenHUD/releases) 下载最新的 `AgentTokenHUD-2.0.0-arm64.dmg`（或 `.zip`）。
2. 双击挂载 `.dmg`，将 `AgentTokenHUD.app` 拖入右侧 `Applications`（应用程序）文件夹。
3. **首次打开放行（开源免费自签名版本）**：由于本项目未购买付费 Apple 开发者公证证书，从网络下载后首次启动可能会触发 macOS 安全拦截，任选其一放行即可（仅首次需要）：
   - **图形界面**：打开 **系统设置 → 隐私与安全性**，滑到底部点击 **「仍要打开」**；
   - **终端命令**：
     ```bash
     xattr -cr /Applications/AgentTokenHUD.app
     ```

## 本地构建与导出安装包

环境要求：macOS 26.0+（Apple Silicon）、Swift 6.2+（已安装 Xcode 或 Command Line Tools）。

```bash
# 运行 Swift Testing 单元测试
swift test

# 命令行一键查看本机解析快照（调试/诊断用）
swift run AgentTokenHUD --snapshot

# 仅构建 .app 应用包（v2.0.0，arm64，自签名）
./scripts/bundle.sh

# 一键导出可分发的 DMG + ZIP 安装包及 SHA256SUMS.txt
./scripts/package-dmg.sh

# 启动应用
open dist/AgentTokenHUD.app
```

## 项目结构

```text
AgentTokenHUD/
├── Package.swift
├── scripts/
│   ├── bundle.sh                         # Release 构建、生成 Info.plist (LSUIElement=true) 并本地签名
│   └── package-dmg.sh                    # 导出 DMG / ZIP 与 SHA256SUMS.txt
├── Sources/
│   ├── AgentTokenCore/                   # 纯核心解析、动态目录、FSEvents 监听、聚合与预测引擎
│   │   ├── Models/                       # UsageModels.swift / AgentRegistry.swift (AgentID & AgentDescriptor)
│   │   ├── Config/MonitorSettings.swift  # 设置持久化与 v1 -> v2 无缝迁移
│   │   ├── Pricing/                      # ModelCatalogService.swift / PricingTable.swift
│   │   ├── Utilities/
│   │   ├── Watchers/DirectoryWatcher.swift
│   │   ├── Providers/                    # Antigravity / Codex / GrokBuild / DeclarativeJSONL / ScriptPlugin / ProviderLoader
│   │   ├── Aggregation/MetricsAggregator.swift
│   │   └── Engine/MonitorEngine.swift
│   └── AgentTokenHUD/                    # macOS SwiftUI + AppKit 菜单栏、NSPanel 悬浮窗与 App Intents
│       ├── Store/UsageStore.swift
│       ├── Intents/AgentHUDIntents.swift # AgentAppEntity + AgentEntityQuery + SnippetIntent
│       ├── App/                          # AppDelegate / FloatingHUDPanel / Main
│       └── Views/                        # MenuBarPopoverView / FloatingHUDView / SettingsView
└── Tests/AgentTokenCoreTests/            # Swift Testing 单元测试套件
```

## License

MIT
