---
name: "hmos-ui-automation"
description: "基于统一原生 ui 工具（dumpLayout @ref/id/pagePath、直读 CoreVision OCR、run_sequence 批量执行、wait_for_ui 本地等待）与 capture_screen 的 HarmonyOS NEXT 跨应用自动化操作技能；支持通过 ui_skill_save 沉淀新 UI 技能。"
---

# HarmonyOS NEXT UI 自动化操作规范

## 入口与快慢分流
- 优先调用 `ui(action="list_apps", contains_text="...")` 确认目标应用的真实鸿蒙包名（`bundleName`），禁止凭经验猜测 Android 包名。
- **Jev 已激活时的默认首选（最快路径）**：只要系统提示中标明 `[Jev System One: ACTIVE]` 且任务涉及 **≥2 步原生 App 操作**（打开应用、菜单导航、搜索、填表输入、开关设置等），**优先直接调用 `ui_fast_act(goal, bundle_name="...", launch_first=true, inputs={...})`**，由 System One 零主模型往返一口气跑完；仅当其返回 `LOW_CONFIDENCE`、`NEED_INPUT`、`STUCK`、`BLOCKED` 或 `CONFIRM_REQUIRED` 时，再切回下方的 `ui` / `capture_screen` 精操。
- **单步直操或 Jev 未启用**：调用 `ui(action="launch_app", bundle_name="...")` 启动目标应用（自动解析 `mainAbility`，返回首屏交互树与 `@ref`，无需再多调一次 `dump_tree`）。

## 步骤
1. **Tree-First 精准操作（复用状态，零重复 dump）**：
   - `launch_app` 与每次操作都会返回最新的 `App` / `Page` / `TreeQuality` 与 `@ref` 列表。
   - 优先使用 `@ref`（如 `find_and_click(ref="@4")`）或稳定组件 `id` 点击：宿主会自动复用缓存树坐标，免去二次 `dumpLayout` 且不会索引漂移。
2. **动态脚本提速（`swai_ui` 微内核）与快速语义判断（`ui.decide` / `ui.check`）**：
   - 当任何 App（包括从未见过的新 App）涉及 **≥2 步连贯操作、循环翻页采集或动态等待**时，优先用 `offline_code` 动态编写简短 Python 脚本（`import swai_ui as ui`，用 `ui.wait_click` / `ui.type_text` / `ui.wait_until` / `ui.dismiss_if_present` / `ui.assert_state` + `ui.run_skill`）：零中间 LLM 轮次，且遇到歧义/超时立即 Fail-Fast 并返回现场截图与控件树供接管。
   - 在脚本分支中需要快速语义判断（2–5 选项状态分类或“是否达成”二分类，~0.6s）时，可直接调用 `ui.decide(prompt, choices)` 或 `ui.check(question)`（底层走 System One 快速判断，不用于 30 选 1 坐标猜框）。
   - 若仅做简单单步线性等待或 2 步固定点击，也可用 `ui(action="wait_for_ui")` 或 `ui(action="run_sequence")`。
3. **按需视觉降级（绝不盲猜坐标）**：
   - 仅当 `TreeQuality` 为 `sparse` / `empty`，或需要定位无文本图标（如放大镜、关闭 `✕`、相机图标）时，调用 `ui(action="ocr")` 或 `capture_screen` 观察清晰原图后用 `ui(action="click_point", x=..., y=...)` 精准点击。
4. **中文文本输入**：
   - 一律用 `ui(action="input_text", ...)`（支持中文与鸿蒙 `RichEditor`，默认 `clear_first=true`）；禁止用 `uinput -K -t` 输入中文，禁止用 `read` 读取截图文件。
5. **沉淀可复用 UI 技能**：
   - 完成一次多步跨应用流程后，调用 `ui_skill_save(mode="inspect_trace")` 读取脱敏轨迹，再用 `ui_skill_save(mode="save", ...)` 保存五段式技能到 `.dsh/skills/`。

## 容易出错的地方
- **NO_EFFECT 不得连点**：工具返回 `[ACTION EFFECT]: NO_EFFECT` 时，严禁重复点击完全相同的坐标；应调用 `capture_screen` 或 `dump_tree` 核实当前画面后再决定下一步。
- **风控节奏 Apps**：对微信、小红书、支付宝、美团、淘宝等应用，宿主已自动节流；避免高速连刷。

## 怎样算办成（核实证据）
- 核对返回的 `App:`、`Page:` 与 `[Post-Action Screen State]` 中的真实控件或文本变化（必要时用 `capture_screen` 确认），禁止仅凭点击成功宣布完成。

## 什么时候停下交给用户
- 涉及付款、转账、红包、下单结算、删除重要数据、更改账号密码或实名信息；
- 出现登录扫码、短信/图形验证码、安全键盘或防截屏黑屏保护页；
- 用户未明确授权对外发送消息/公开发布内容前的最终确认。
