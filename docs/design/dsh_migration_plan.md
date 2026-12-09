# Swai DeepSeek Harness (DSH) 已落地架构说明

> **状态**：已完成迁移并清理全部旧版 ArkTS 自研 Agent（原 `AgentSession` / `LlmClient` / `superagent/` / `harness/` / `memory/` / `skills/` / `goal/` 及旧 MicroPython 资产均已移除）。本文档记录 Swai 当前实际运行的单引擎 DSH 架构。

## 1. 架构概览

Swai 将 **DeepSeek Harness (`@deepseek-ai/dsh`)** 以进程内 `libnode.so` 运行时直接嵌入 HarmonyOS NEXT 应用进程，并通过本地回环桥接将鸿蒙特权能力（`uid=2000` HDC Shell、UI 自动化、CPython 3.13 / JSVM V8 离线沙箱、原生 SSH-2.0、系统日历与公共文件/图库）统一暴露给 DSH 智能体。

| 架构维度 | 已落地实现 | 对应核心代码 |
| :--- | :--- | :--- |
| **前端界面承载** | `Index.ets` 直接通过 ArkWeb 加载本地 DSH WebUI（静态资源走 `interceptDshStaticAsset` 本地拦截加速）；无独立 ArkTS 聊天循环 | `entry/src/main/ets/pages/Index.ets` |
| **后台状态展示** | 使用 **思考胶囊 + 画中画 / 实况窗** 同步工具执行与思考进度（早期 `FloatPanel.ets` 已移除） | `entry/src/main/ets/window/ThinkingCapsuleManager.ets` |
| **内嵌运行时宿主** | C++17 `DshHost` 在独立线程 `dlopen("libnode.so")` 启动 DSH，通过 `ready.json` 与 `POST /v1/host/ready` 汇报动态端口与 Token | `entry/src/main/cpp/dsh_host.{h,cpp}`、`dsh_state.h`、`DshAgentManager.ets` |
| **工具桥接通道** | Node 侧 `bridge-client.mjs` 通过本地回环 HTTP (`127.0.0.1:38081`，兼容 C ABI `dsh_host_piha_v1`) 派发请求；ArkTS `DshToolBridge` 通过 `dshHostClaimNative` / `dshHostFinishNative` 异步认领并路由执行 | `rawfile/dsh_bridge/bridge-client.mjs`、`DshToolBridge.ets`、`ToolRegistry.ets` |
| **DSH 插件与扩展** | `swai-host.patch.json` 注入 `swai-tools.mjs`（15 个工具）与 `swai-jev.mjs`（Jev System One 加速）；`AgentWorkspace.ets` 同步桥接脚本、`swai-fs-search.mjs`、`swai-sharp.mjs` 与 `swai_ui` Python SDK | `rawfile/dsh_bridge/*`、`rawfile/python_sdk/swai_ui/*`、`AgentWorkspace.ets` |
| **浏览器与公众号** | ArkTS `BrowserView` / `BrowserManager` 托管 ArkWeb 与 CDP 9222 调试口；网页自动化与公众号 Markdown 排版/发布在 DSH Node 端由 `cdp-driver.mjs`、`wechat-formatter.mjs`、`wechat-poster.mjs` 执行 | `ets/browser/*`、`rawfile/dsh_bridge/{cdp-driver,wechat-formatter,wechat-poster}.mjs` |
| **技能与记忆** | 全面使用 DSH 原生 `SKILL.md` 目录与会话/上下文治理；`ui_skill_save` 可将脱敏后的 UI 轨迹沉淀为标准 5 段式 `SKILL.md` | `swai-tools.mjs`（`ui_skill_save`） |

---

## 2. 总体系统架构图

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                          HarmonyOS NEXT 进程空间 (Swai)                     │
│                                                                             │
│  ┌───────────────────────────────────────────────────────────────────────┐  │
│  │               ArkUI 原生外壳 (Index / SideDrawer / RemoteSshPage)      │  │
│  │   - 主视图：ArkWeb 承载 DSH WebUI + 本地静态资源拦截 + 配置文件直编     │  │
│  │   - 辅助视图：全屏 Shell 终端、多机 SSH 管理、右侧浏览器/PiP、思考胶囊  │  │
│  └───────────────────▲───────────────────────────────────▲───────────────┘  │
│                      │ Local HTTP / SSE                  │ N-API (libswshell.so)
│                      ▼                                   ▼                  │
│  ┌───────────────────────────────────────┐  ┌────────────────────────────┐  │
│  │      libnode.so 独立运行线程           │  │   C++17 原生宿主与沙箱      │  │
│  │                                       │  │   (entry/src/main/cpp)     │  │
│  │  ┌─────────────────────────────────┐  │  ├────────────────────────────┤  │
│  │  │ DeepSeek Harness 官方引擎        │  │  │ DshHost + DshState         │  │
│  │  │ (@deepseek-ai/dsh)              │  │  │ - Loopback Bridge :38081   │  │
│  │  │  - Agent Loop / Subagents       │  │  │ - C ABI: dsh_host_piha_v1  │  │
│  │  │  - Node fs + swai-fs-search     │  │  │ - Claim / Finish / Cancel  │  │
│  │  │  - swai-sharp / SKILL.md        │  │  ├────────────────────────────┤  │
│  │  └─────────────────▲───────────────┘  │  │ 原生能力库                  │  │
│  │                    │                  │  │ - HDC (device_session)     │  │
│  │  ┌─────────────────┴───────────────┐  │  │ - CPython 3.13 (py_sandbox)│  │
│  │  │ Cordis 插件 (rawfile/dsh_bridge) │──┼──┤ - JSVM V8 (js_sandbox)     │  │
│  │  │ - swai-tools.mjs (15 tools)     │  │  │ - Native SSH-2.0 (ssh_*)   │  │
│  │  │ - swai-jev.mjs (jev_decide)     │  │  └─────────────┬──────────────┘  │
│  │  │ - cdp-driver / wechat-poster    │  │                │                 │
│  │  └─────────────────────────────────┘  │                │ dshHostClaim    │
│  └───────────────────────────────────────┘                ▼                 │
│                                            ┌─────────────────────────────┐  │
│                                            │ DshToolBridge + ToolRegistry│  │
│                                            │ (executeRaw 无冗余包装)      │  │
│                                            ├─────────────────────────────┤  │
│                                            │ 6 个 ArkTS 特权工具：        │  │
│                                            │ - ui (UiTool + PhoneOcr)    │  │
│                                            │ - bash (BashTool, uid=2000) │  │
│                                            │ - offline_code (RunCodeTool)│  │
│                                            │ - remote_bash (Multi-SSH)   │  │
│                                            │ - calendar (Calendar Kit)   │  │
│                                            │ - files (PublicFileTool)    │  │
│                                            │ 内部静默通道：               │  │
│                                            │ - dsh_image_op              │  │
│                                            │ - swai_capsule_event        │  │
│                                            │ - swai_open_file            │  │
│                                            └─────────────────────────────┘  │
└─────────────────────────────────────────────────────────────────────────────┘
```

---

## 3. 核心模块职责

### 3.1 Native 宿主与沙箱（`entry/src/main/cpp/`）
- **`dsh_host.{h,cpp}` & `dsh_state.h`**：负责 `libnode.so` 加载与生命周期管理，开启 `127.0.0.1:38081` 本地工具桥接服务（`/v1/host/ready`、`/v1/tool/execute`、`/v1/tool/cancel`），并维护线程安全的 `DshState` 任务队列与 `dsh_host_piha_v1` C ABI。
- **`py_sandbox.{h,cpp}` & `js_sandbox.{h,cpp}`**：分别封装静态链接的 **CPython 3.13**（内置 `_hdc` 桥接模块与 `swai_ui` SDK）和 HarmonyOS **JSVM (V8)**，供 `RunCodeTool` 离线执行脚本。
- **`device_session.{h,cpp}` & `ssh_client.{h,cpp}`**：分别提供本机 `hdcd` 回环特权 Shell（`uid=2000`）和无共享状态的原生 SSH-2.0 远程命令执行能力（支持通过 `napi_create_async_work` 多主机并发执行）。

### 3.2 DSH 插件层（`entry/src/main/resources/rawfile/dsh_bridge/`）
- **`swai-tools.mjs`**：注册 15 个统一工具：
  - 系统与设备：`ui`、`offline_code`、`remote_bash`（支持 `action: "list"|"test"|"exec"` 与 `server` 多主机路由）、`capture_screen`、`hmos_service`（聚合 `calendar` 与 `files`）、`ui_skill_save`
  - 浏览器与内容发布：`browser_navigate`、`browser_snapshot`、`browser_click`、`browser_type`、`browser_evaluate`、`browser_extract_text`、`browser_act`、`wechat_render_article`、`wechat_post_draft`
  - 生命周期钩子：监听 DSH Agent 事件并向宿主推送 `swai_capsule_event`，驱动思考胶囊与实况窗状态更新。
- **`swai-jev.mjs` & `swai-jev-client.js`**：注册 `jev_decide` 及本地 Jev 代理服务，配合 `swai_ui` Python SDK 实现快慢思考协同与视觉定位。
- **`swai-fs-search.mjs` & `swai-sharp.mjs`**：替代桌面端外部二进制依赖，在鸿蒙进程内提供 `glob`/`grep` 文件检索与基于 `@ohos.multimedia.image` 的图片处理能力。

### 3.3 ArkTS 宿主与特权工具层（`entry/src/main/ets/agent/`）
- **`DshAgentManager.ets`**：封装原生 DSH 引擎启停、`getSnapshot()`、`getAuthenticatedUrl()`，并监听 `DshToolBridge` 状态同步至 `AppStorage`。
- **`DshToolBridge.ets`**：持续轮询 `dshHostClaimNative()`；对 `ui` 操作串行排队防屏幕竞态，其余工具并发执行；同时处理 `dsh_image_op`（`DshImageProcessor.ets`）、`swai_capsule_event` 和 `swai_open_file` 三类内部静默通道。
- **`ToolRegistry.ets`**：通过 `executeRaw()` 直接分发 6 个特权工具（`BashTool`、`UiTool`、`RunCodeTool`、`RemoteBashTool`、`CalendarTool`、`PublicFileTool`），由 DSH 统一管理输出截断与上下文压缩。
- **`AgentConfigStore.ets`**：持久化多主机 SSH 配置（沙箱私有 `.remote_ssh_servers_v2.json` + Preferences 回退，自动无损迁移旧版单机 `remote_ssh_*` 键值），维护默认主机顺延、`resolveRemoteServer()` 五级寻址与歧义检测，并通过 `AppStorage` 同步多机状态摘要，供 `SideDrawer.ets`、`RemoteSshPage.ets` 与 `RemoteBashTool.ets` 共同使用。

---

## 4. 迁移与清理里程碑记录

| 阶段 | 状态 | 关键结果 |
| :--- | :--- | :--- |
| **M1: 引擎启动与宿主桥接** | 已完成 | `libnode.so` 进程内运行，`dsh_host.cpp` + `Index.ets` WebView 稳定加载并支持前台自动恢复 |
| **M2: 全套特权工具与鸿蒙 Kit 接入** | 已完成 | 打通 `ui` / `bash` / `offline_code` (CPython 3.13 + JSVM) / `remote_bash` / `hmos_service` (`calendar` + `files`) / CDP 浏览器 / Jev 协同 |
| **M3: 思考胶囊与画中画集成** | 已完成 | 移除依赖特权权限的 `FloatPanel.ets`，统一为 `ThinkingCapsuleManager.ets` + `BrowserFloatingPip.ets` |
| **M4: 旧版 ArkTS Agent 与历史资产全面清理** | 已完成 | 移除旧 `AgentSession` / `LlmClient` / `superagent/` / `harness/` / `memory/` / `skills/` / `goal/`、`Index.ets` 旧 `buildAgentTab()`、MicroPython 遗留资产及旧 ArkTS 浏览器自动化代码 |
