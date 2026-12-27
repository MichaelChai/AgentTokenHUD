# AgentTokenHUD v2.0 — 通用化与动态元数据架构改造计划

> **基线状态**：`main` 分支 commit `63df25b`（Swift 6.2 / macOS 26.0+ / Apple Silicon `arm64`，10 项 Swift Testing 全部通过，冷启动解析 ~0.45s CPU，常驻 RSS ~52 MB）。
> **目标**：消除硬编码的模型价格/上下文上限与封闭的 `AgentKind` 枚举，升级为「**完全通用的核心引擎 + 4 层动态模型目录 + 声明式 JSONL / 外部脚本插件 + 极薄特化适配器**」。

---

## 一、核心改造清单（4 大支柱）

### 1. 动态模型目录服务（`ModelCatalogService`）— 彻底告别硬编码单价与上下文上限

建立 4 层优先级查找链（命中即返回，逐层兜底）：

1. **Layer 1：客户端本地自动更新缓存（最高优先级）**
   - **Codex**：读取 `~/.codex/models_cache.json`
     - 字段已实测：`models[].slug`、`display_name`、`context_window`、`effective_context_window_percent`
     - 有效上下文计算：`Int(Double(context_window) * Double(effective_context_window_percent) / 100.0)`（如 `272000 * 95% = 258400`）
   - **Grok Build**：读取 `~/.grok/build-desktop/model-catalog.json`（兼容 `accounts` 嵌套结构，只读非凭据模型字段）
   - **日志内嵌字段**：如 Codex `token_count.info.model_context_window` 始终优先于目录默认值
2. **Layer 2：云端开源模型库静默热更新（带本地离线缓存）**
   - 每日最多后台拉取一次 LiteLLM 开源清单：`https://raw.githubusercontent.com/BerriAI/litellm/main/model_prices_and_context_window.json`（可在设置中关闭离线运行或自定义 URL）
   - 缓存至 `~/Library/Application Support/AgentTokenHUD/litellm_catalog_cache.json`（附带 `ETag` / `fetchedAt`）
   - 解析 `input_cost_per_token`、`cache_read_input_token_cost`、`cache_creation_input_token_cost`、`output_cost_per_token`、`max_input_tokens`
   - 断网/首次无缓存时自动降级使用本地打包快照或 Layer 4
3. **Layer 3：用户外置覆写文件（`overrides.json`）**
   - 路径：`~/Library/Application Support/AgentTokenHUD/model_overrides.json`（同时支持 `~/.config/agenttokenhud/model_overrides.json`）
   - 支持按精确模型名或前缀规则（`matchPrefix` + 可选 `agentId`）覆写 `displayName`、`contextWindow`、`rates`
   - 默认内置一条可被用户覆盖的规则文件：Antigravity 平台内 Gemini 4 系列上下文上限为 `512_000`（不再写死在 Swift `if/else` 里）
4. **Layer 4：轻量化家族兜底**
   - 仅当前 3 层均未命中新模型时，按家族关键词给出保守默认值

---

### 2. 动态 Agent 注册表（`AgentDescriptor` & `AgentRegistry`）— 干掉写死的 `enum AgentKind`

- 将 `public enum AgentKind` 替换为开放值类型：
  ```swift
  public struct AgentID: RawRepresentable, Codable, Hashable, Sendable, ExpressibleByStringLiteral {
      public let rawValue: String
      public static let antigravity: AgentID = "antigravity"
      public static let codex: AgentID = "codex"
      public static let grokBuild: AgentID = "grokBuild"
  }
  ```
- 新增 `AgentDescriptor: Codable, Sendable, Identifiable, Equatable`：
  - `id: AgentID`、`displayName: String`、`shortName: String`、`subtitle: String`
  - `symbolName: String`、`accentHex: String`（如 `"#478FFA"`，UI 自动解析为 `Color`）
  - `dashboardURL: URL?`、`legacyDashboardURL: URL?`
  - `supportsFiveHourWindow: Bool`、`defaultBillingCycle: BillingCycleKind`（`.calendarMonth` / `.customMonthlyDay` / `.weeklyRolling`）
- **向后兼容旧版 `UserDefaults`**：升级 `MonitorSettings` 迁移逻辑，老用户已保存的 `agentOrder`、预算和设置无缝继承，不丢配置。
- **App Intents 适配**：
  - 将静态 `AgentFilterAppEnum` 升级为动态 **`AgentAppEntity` + `AgentEntityQuery`**（`EntityQuery` 挂 `@Dependency var store: UsageStore`），让 Spotlight / 快捷指令自动识别用户通过 JSON/脚本新增的任意 Agent！

---

### 3. 通用可插拔 Provider 引擎（声明式 JSONL + 外部脚本插件）

所有用户自定义扩展统一放置在 `~/.config/agenttokenhud/providers/`（自动被 `FSEvents` 监听热加载）：

#### A. 声明式 JSONL Provider（`DeclarativeJSONLProvider.swift`）
只需一份 JSON 规则文件即可**零代码、免编译**接入绝大多数 CLI Coding Agent：

```json
{
  "schemaVersion": 1,
  "kind": "jsonl",
  "agent": {
    "id": "claudeCode",
    "displayName": "Claude Code",
    "shortName": "CLC",
    "subtitle": "Anthropic Claude Code",
    "symbolName": "bolt.horizontal.fill",
    "accentHex": "#D97757",
    "dashboardURL": "https://console.anthropic.com/settings/usage",
    "supportsFiveHourWindow": true
  },
  "source": {
    "rootPaths": ["~/.claude/projects", "~/.config/claude/projects"],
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
      "input": ["message.usage.input_tokens", "usage.input_tokens"],
      "cacheRead": ["message.usage.cache_read_input_tokens", "usage.cache_read_input_tokens"],
      "cacheWrite": ["message.usage.cache_creation_input_tokens", "usage.cache_creation_input_tokens"],
      "output": ["message.usage.output_tokens", "usage.output_tokens"],
      "reasoning": ["message.usage.thinking_tokens", "usage.reasoning_tokens"]
    },
    "inputIncludesCache": false
  }
}
```

- **首批内置声明式范例**（仅在检测到本机对应目录存在时自动展示，未安装则不占界面）：
  1. `claude-code.json`（Claude Code：`~/.claude/projects/**/*.jsonl`）
  2. `gemini-cli.json`（Gemini CLI：`~/.gemini/tmp/**/chats/*.json*`）
  3. `grok-tui.json`（Grok Build TUI：`~/.grok/sessions/**/updates.jsonl`）
- **性能要求**：复用现有的 320B UTF-8 前缀快速预过滤 + `DateParsing.parseISO8601` 零分配解析 + `autoreleasepool`，保证大日志不回退。
- **Schema 漂移检测**：若某目录近 7 天有活跃写入的非空日志文件但解析出 `0` 条有效 Turn，在 `statusNote` 给出明确提示（"检测到日志更新但未能解析出 Token，上游格式可能已变更"），不再静默显示 0。

#### B. 外部脚本插件 Provider（`ScriptPluginProvider.swift`）
- 扫描 `~/.config/agenttokenhud/providers/*.plugin.json`（声明可执行脚本路径、轮询间隔、超时 8s、只读说明）
- 脚本向 `stdout` 输出标准 `ProviderPluginOutput` JSON（`sessions`、`turns`、`quotas`、`planLabel`），即可接入任意私有网关、企业内网额度接口或新工具。
- 安全边界：默认需要用户在设置里开启「允许运行外部插件脚本」，绝不静默执行未知脚本。

---

### 4. 瘦身三大主力特化适配器

保留 `AntigravityProvider`、`CodexProvider`、`GrokBuildProvider` 仅处理无法用通用 JSONL 表达的专有语义，所有模型显示名、上下文窗口与单价全部委托给 `ModelCatalogService`：
- **Antigravity**：保留子 Agent 识别（`invoke_subagent`）、`CHECKPOINT` 与上下文区分、可选只读 `agy usage --json`。
- **Codex**：保留 `token_usage_record` + `token_count` 增量去重、`rate_limits` 过期归零与 `auth.json` 快照检测；模型窗口/名称直接优先读 `~/.codex/models_cache.json`。
- **Grok Build**：保留严格只读 SQLite（`state.vscdb` + `session.sqlite`）与原 Cursor 按月重置日配置。

---

## 二、不可回退的既有体验契约（Guardrails）

v2.0 重构期间必须严格保留已验证修复的全部体验细节：
1. **菜单栏 Popover**：固定 `NSPopover.contentSize` + `hostingController.sizingOptions = []` + 全局外部点击监听 + `didResignActive` + `Esc` 键关闭（兼容 Bartender / Ice 折叠菜单栏）。
2. **Floating HUD**：直接 `setFrameOrigin` 拖动（`isMovableByWindowBackground = false`）+ `isUserDragging` 锁 + 胶囊条固定按钮占位防闪烁 + `.floating + 1` 层级。
3. **对话行交互**：左键单击展开 + 悬停 📌/📋 按钮 + 右键菜单（不恢复失效的 `swipeActions`）。
4. **macOS 27 拖拽排序**：`.reorderable()` + `.reorderContainer(for: AgentSnapshot.self)` 适配动态 `AgentID`。
5. **打包脚本**：`scripts/bundle.sh` 保留 `xattr -cr` 防 Finder 扩展属性导致 `codesign` 报错；版本升级为 `2.0.0`（或由用户确认版本号）。

---

## 三、分步执行与验证顺序

1. **Step 1**：实现 `ModelCatalogService`（读 Codex/Grok 本地缓存 + LiteLLM 同步缓存 + `model_overrides.json`），替换 `PricingTable` 中的硬编码查询。
2. **Step 2**：引入 `AgentID` + `AgentDescriptor` + `AgentRegistry`（含旧设置兼容迁移），重构 `UsageModels` / `MetricsAggregator` / `UsageStore` / UI / `AgentAppEntity`。
3. **Step 3**：实现 `DeclarativeJSONLProvider`（附 Claude Code / Gemini CLI 内置模板 + Schema 漂移提示）与 `ScriptPluginProvider`（带设置开关与文档）。
4. **Step 4**：补充完整 Swift Testing 测试套件（覆盖 4 层模型目录优先级、JSONL 声明式解析、Schema 漂移检测、旧设置向后兼容），跑通 `swift test`、`./scripts/package-dmg.sh`，并对比冷启动耗时与 RSS 内存不回退。
