---
name: "shuwei-tv-mcp"
description: "通过局域网 Streamable HTTP MCP 协议连接并全自动控制 shuwei-ai/TV（Android TV / 手机影音播放器，默认端口 9978-9998）。支持唤醒切前台、点播搜片选集、直播切台、进度/倍速/字幕/弹幕调节、双层合成截屏与虚拟遥控。"
---

# Shuwei TV MCP 控制指南 (`https://github.com/shuwei-ai/TV`)

## 1. 接入方式

`shuwei-ai/TV`（MCP Edition）启动后自动拉起 `McpKeepAliveService` 与内置 Streamable HTTP MCP Server，默认端点：

- `http://<电视局域网IP>:9978/mcp`（端口被占用时自动顺延至 `9978-9998`）
- 兼容协议版本：`2026-07-28`、`2025-11-25`、`2025-06-18`、`2025-03-26`、`2024-11-05`
- 如已设置 `mcpToken`，请求头需携带 `Authorization: Bearer <token>` 或 `X-MCP-Token: <token>`

### 方式一：Swai 原生 MCP 插件直连（推荐）
在 Swai 设置 -> MCP / 插件中配置 Streamable HTTP 端点后，全部 63 个工具、7 个只读资源与 3 个提示词模板会直接注入对话上下文，优先直接调用已挂载的 MCP 工具：

```json
{
  "mcpServers": {
    "fongmi-tv": {
      "type": "streamable-http",
      "url": "http://<设备局域网IP>:9978/mcp"
    }
  }
}
```

### 方式二：通过 `offline_code`（Python）直连或局域网发现
当尚未在 MCP 设置页添加该设备，或需要先扫描/验证局域网电视地址时，使用 `offline_code`（Python）发起 Streamable HTTP JSON-RPC 握手与调用：

```python
import json, urllib.request

URL = "http://<电视IP>:9978/mcp"
TOKEN = ""  # 如设置了 mcpToken 则填写
sess = {"id": None}
req_id = [0]

def mcp_call(method, params=None, notify=False, timeout=30):
    body = {"jsonrpc": "2.0", "method": method}
    if params is not None:
        body["params"] = params
    if not notify:
        req_id[0] += 1
        body["id"] = req_id[0]
    headers = {
        "Content-Type": "application/json",
        "Accept": "application/json, text/event-stream",
    }
    if sess["id"]:
        headers["mcp-session-id"] = sess["id"]
    if TOKEN:
        headers["Authorization"] = f"Bearer {TOKEN}"
    req = urllib.request.Request(
        URL,
        data=json.dumps(body, ensure_ascii=False).encode("utf-8"),
        headers=headers,
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        sid = resp.headers.get("mcp-session-id")
        if sid:
            sess["id"] = sid
        raw = resp.read().decode("utf-8", "replace").strip()
        return json.loads(raw) if raw else None

def tv_tool(name, arguments=None, timeout=45):
    res = mcp_call("tools/call", {"name": name, "arguments": arguments or {}}, timeout=timeout)
    return (res or {}).get("result", res)

mcp_call("initialize", {
    "protocolVersion": "2025-11-25",
    "capabilities": {},
    "clientInfo": {"name": "swai", "version": "1.0.15"},
})
mcp_call("notifications/initialized", {}, notify=True)
print(tv_tool("device_get_info"))
```

## 2. 高频标准工作流

1. **远程唤醒与保活检查**：
   - `ui_bring_to_foreground`：`{"screen": "current", "wakeScreen": true}`（从后台或息屏直接拉回前台）
   - 首次配置后台常驻：`app_keep_alive_status` -> 按需调用 `app_keep_alive_setup`（`action`: `"request_battery_optimization"` / `"request_overlay_permission"`）
2. **点播搜片、选集与续播**：
   - `vod_list_sites` -> `vod_search`（或 `vod_home_content` / `vod_category_content`）-> `vod_detail`（传 `siteKey` + `vodId`）-> `vod_play_episode`
   - 起播后核验状态：`playback_get_state`；跳转进度：`playback_seek`（`positionMs`）；控制：`playback_control`、`playback_set_speed`
   - 若某站 `vod_detail` 返回 `flags` 或 `episodes` 为空，切换其他站点或返回错误信息，切勿假定已有播放源
3. **直播与 EPG 切台**：
   - `live_list_sources` -> `live_list_channels` -> `live_get_epg` -> `live_play_channel`
4. **字幕、弹幕、音轨与画质排障**：
   - 字幕：`subtitle_search` / `subtitle_apply`；弹幕：`danmaku_search` / `danmaku_apply` / `danmaku_send_live` / `danmaku_toggle`
   - 引擎与音轨：`player_list_tracks` / `player_select_track` / `player_set_engine` / `player_set_effects`
   - 画面验收与排障：`ui_screenshot`（支持播放页视频层与字幕/弹幕/UI 双层合成截屏）、`ui_send_key`、`ui_get_state`、`log_read`
5. **只读资源与内置模板**：
   - Resources：`tv://device/info`、`tv://playback/state`、`tv://vod/sites`、`tv://live/channels`、`tv://library/history`、`tv://library/keep`、`tv://settings/summary`
   - Prompts：`find_and_play`、`live_tv_guide`、`diagnose_playback`

## 3. 安全与排障约定

- 仅在可信局域网内访问 TV MCP 端点，禁止将端口暴露至公网。
- 涉及删除收藏/历史/配置/文件（`*_delete`、`history_clear`）前须确认用户意图，且服务端需已通过 `setting_set` 开启 `mcpAllowDestructive`。
- 端口 `9978` 不通时，可探测同一 IP 的 `9978-9998` 端口（`GET /mcp` 返回服务发现信息）确认实际监听端口。
