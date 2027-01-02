---
name: "hmos-location"
description: "HarmonyOS NEXT 原生定位与地理编码技能（基于 @kit.LocationKit）。通过统一网关 hmos_service(service=\"location\") 获取当前位置、中文地址逆地理编码和地名转经纬度。触发词：\"我在哪\"、\"当前位置\"、\"定位\"、\"查经纬度\"、\"坐标转地址\"。"
---

# HarmonyOS NEXT 定位与地理编码指南（`location`）

```json
{
  "service": "location",
  "action": "<action>",
  "params": { ... }
}
```

## 支持的 Action 与参数
1. **`status`**：检查系统定位开关、地理编码服务可用性与权限状态。`params: {}`
2. **`current`**：单次定位，默认自动附带中文逆地理编码地址。
   - `params`: `{ "priority": "fast", "timeout_ms": 10000, "include_address": true, "locale": "zh_CN" }`（`priority` 可选 `"fast"` | `"accuracy"`；室内超时 `3301200` 时可改用 `last`）
3. **`last`**：秒级读取系统最近缓存位置与可选地址。
   - `params`: `{ "include_address": true, "locale": "zh_CN" }`
4. **`reverse_geocode`**：经纬度转详细地址。
   - `params`: `{ "latitude": 39.9087, "longitude": 116.3975, "max_items": 3, "locale": "zh_CN" }`
5. **`geocode`**：地名/地址转经纬度。
   - `params`: `{ "address": "北京天安门", "max_items": 3, "country": "CN", "locale": "zh_CN" }`
