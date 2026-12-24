# Swai 语音输入：从电脑端获取 WorkBuddy Token 指南

Swai 内置的语音输入插件 **`dsh-voice-input-wb-asr`** 复用 WorkBuddy 云端流式语音识别接口（`wss://<domain>/clientcap/v2/asr/stream`，支持按住说话流式预览与松手整段重识别），无需在手机端下载数百 MB 的本地模型。

由于 HarmonyOS 手机端没有 WorkBuddy 桌面客户端，插件无法自动读取桌面端登录态，需要**先从电脑端已登录的 WorkBuddy 中提取 `access_token`**，再粘贴到 Swai 手机端的插件设置中。

---

## 一、前置条件

| 项目 | 说明 |
| :--- | :--- |
| **电脑端 WorkBuddy** | 已安装并登录 WorkBuddy 桌面客户端（国内版 `www.workbuddy.cn` 或国际版 `www.workbuddy.ai`） |
| **登录凭据文件存在** | 本地已生成 `~/.workbuddy/auth/workbuddy-desktop.info`（国际版通常在 `~/.workbuddy-ai/auth/workbuddy-desktop.info`） |
| **线路一致原则** | **Token 与线路严格绑定**：国内版账号提取的 Token 必须选择「国内版（`workbuddy.cn`）」，国际版账号必须选择「国际版（`workbuddy.ai`）」，混用会返回 `401/403` |

---

## 二、提取原理简述

1. WorkBuddy 桌面端将当前登录账号的凭据保存在 `~/.workbuddy/auth/workbuddy-desktop.info`（JSON 格式），其中 `auth.accessToken` 并非明文，而是加密信封结构：
   ```json
   {
     "auth": {
       "accessToken": {
         "$wbEncrypted": 1,
         "envelope": "<ciphertext>"
       },
       "domain": "www.workbuddy.cn",
       "expiresAt": 1800000000000
     }
   }
   ```
2. 解密该信封所需的对称密钥材料由 WorkBuddy 定制版 Electron 内置的原生模块 `process._linkedBinding("electron_browser_workbuddy_storage")` 提供，并通过 `app.asar/main/credential-protection.js` 中的字段编解码器（`codec.decodeString`）完成解密。
3. 因此，**不能直接用系统全局 `node` 解密**，必须使用 **WorkBuddy 自带的 Electron 可执行文件**并设置环境变量 `ELECTRON_RUN_AS_NODE=1` 来执行提取脚本。

---

## 三、方式一：从本机 WorkBuddy 桌面端解密提取（推荐）

> 以下脚本基于 **WorkBuddy `5.13.2`** 实测验证通过。整个过程完全在本地离线读取并解密，不会上传任何凭据。

### 1. macOS 一键提取

在终端执行以下命令，即可输出当前账号的 **线路域名、有效期、JWT Token**，并可顺便校验 ASR WebSocket 握手是否返回 `101 Switching Protocols`：

```bash
ELECTRON_RUN_AS_NODE=1 /Applications/WorkBuddy.app/Contents/MacOS/Electron -e '
const fs = require("fs");
const os = require("os");
const path = require("path");

const appAsar = "/Applications/WorkBuddy.app/Contents/Resources/app.asar";
const infoPath = path.join(os.homedir(), ".workbuddy", "auth", "workbuddy-desktop.info");

const b = process._linkedBinding("electron_browser_workbuddy_storage");
const cp = require(path.join(appAsar, "main/credential-protection.js"));
cp.t();
const caps = cp.B(b.loggerGet());
cp._({ policy: "fields", symmetricKey: caps.symmetric.value });

const info = JSON.parse(fs.readFileSync(infoPath, "utf8"));
const c = cp.v({ scope: "workbuddy-desktop.info" }).codec;
const res = c.decodeString(info.auth.accessToken, "auth.accessToken");
const token = typeof res === "string" ? res : (res?.value || res?.plaintext || "");
if (!token) {
  console.error("解密失败：未获取到 accessToken");
  process.exit(1);
}

const domain = info.auth.domain || "www.workbuddy.cn";
const expiresAt = info.auth.expiresAt ? new Date(info.auth.expiresAt).toISOString() : "unknown";
console.log("DOMAIN    :", domain);
console.log("EXPIRES_AT:", expiresAt);
console.log("TOKEN_LEN :", token.length);
console.log("\n--- COPY TOKEN BELOW ---");
console.log(token);
console.log("--- END TOKEN ---");
'
```

**快捷复制到 macOS 剪贴板（不在终端明文刷屏）**：

```bash
ELECTRON_RUN_AS_NODE=1 /Applications/WorkBuddy.app/Contents/MacOS/Electron -e '
const fs = require("fs"), os = require("os"), path = require("path");
const b = process._linkedBinding("electron_browser_workbuddy_storage");
const cp = require("/Applications/WorkBuddy.app/Contents/Resources/app.asar/main/credential-protection.js");
cp.t();
cp._({ policy: "fields", symmetricKey: cp.B(b.loggerGet()).symmetric.value });
const info = JSON.parse(fs.readFileSync(path.join(os.homedir(), ".workbuddy", "auth", "workbuddy-desktop.info"), "utf8"));
const r = cp.v({ scope: "workbuddy-desktop.info" }).codec.decodeString(info.auth.accessToken, "auth.accessToken");
process.stdout.write(typeof r === "string" ? r : (r?.value || r?.plaintext || ""));
' | pbcopy && echo "Token 已复制到剪贴板"
```

> **国际版路径说明**：如果使用的是国际版客户端，请按实际安装名调整 `appAsar`（例如 `/Applications/WorkBuddy AI.app/...`）以及凭据目录 `~/.workbuddy-ai/auth/workbuddy-desktop.info`。

### 2. Windows（PowerShell）提取

在 PowerShell 中执行（如果 WorkBuddy 安装在自定义目录，请相应替换 `$exe` 与 `$asar` 路径）：

```powershell
$env:ELECTRON_RUN_AS_NODE = "1"
$exe  = "$env:LOCALAPPDATA\Programs\WorkBuddy\WorkBuddy.exe"
$asar = "$env:LOCALAPPDATA\Programs\WorkBuddy\resources\app.asar"

& $exe -e '
const fs = require("fs"), os = require("os"), path = require("path");
const asar = process.env.WB_ASAR;
const infoPath = path.join(os.homedir(), ".workbuddy", "auth", "workbuddy-desktop.info");
const b = process._linkedBinding("electron_browser_workbuddy_storage");
const cp = require(path.join(asar, "main/credential-protection.js"));
cp.t();
cp._({ policy: "fields", symmetricKey: cp.B(b.loggerGet()).symmetric.value });
const info = JSON.parse(fs.readFileSync(infoPath, "utf8"));
const r = cp.v({ scope: "workbuddy-desktop.info" }).codec.decodeString(info.auth.accessToken, "auth.accessToken");
const token = typeof r === "string" ? r : (r?.value || r?.plaintext || "");
console.log("DOMAIN:", info.auth.domain || "www.workbuddy.cn");
console.log("EXPIRES_AT:", info.auth.expiresAt ? new Date(info.auth.expiresAt).toISOString() : "unknown");
console.log(token);
'
```

*(运行前先设置 `$env:WB_ASAR = $asar`；也可在末尾加 `| Set-Clipboard` 直接复制到剪贴板。)*

### 3. 可选：验证 Token 是否可直接连通 ASR 接口

在电脑端验证提取出的 Token 能否通过 WorkBuddy ASR WebSocket 鉴权（将 `<YOUR_TOKEN>` 与 `<DOMAIN>` 替换为实际值）：

```bash
node -e '
const tls = require("tls"), crypto = require("crypto");
const domain = process.env.WB_DOMAIN || "www.workbuddy.cn";
const token = process.env.WB_TOKEN;
const key = crypto.randomBytes(16).toString("base64");
const sid = crypto.randomUUID().replace(/-/g, "");
const sock = tls.connect({ host: domain, port: 443, servername: domain }, () => {
  sock.write([
    `GET /clientcap/v2/asr/stream?session_id=${sid}&source=dsh-voice-input-wb-asr&interim_results=1 HTTP/1.1`,
    `Host: ${domain}`,
    "Upgrade: websocket",
    "Connection: Upgrade",
    `Sec-WebSocket-Key: ${key}`,
    "Sec-WebSocket-Version: 13",
    `Origin: https://${domain}`,
    `Authorization: Bearer ${token}`,
    "", ""
  ].join("\r\n"));
});
sock.once("data", (buf) => {
  console.log("WS_HANDSHAKE:", buf.toString("latin1").split("\r\n")[0]);
  sock.destroy();
});
'
```

看到以下输出即表示 Token 有效且线路匹配：

```text
WS_HANDSHAKE: HTTP/1.1 101 Switching Protocols
```

---

## 四、方式二：从本机已有账号池文件直接读取（若已使用相关工具）

如果电脑上之前配置过 `xdpool`、`wb-switch` 或 `wb-asr` 技能，本机可能已经存在明文 Token 池文件。`dsh-voice-input-wb-asr` 插件本身会按以下路径自动扫描：

- `~/.dsh/.xdpool/accounts.json`
- `~/.wb-switch/accounts.json`
- `~/.dsh/skills/wb-asr/tokens.json`
- `~/.workbuddy/skills/wb-asr/tokens.json`
- `~/.dsh/skills/wb-asr/token.txt`
- `~/.workbuddy-asr/wb-asr-token.txt`

可以直接用 `node` 查看其中未过期的 `accessToken` / `access_token` 字段并复制到手机端。

---

## 五、在 Swai 手机端启用并配置语音输入

> **注意**：当前版本中 `dsh-voice-input-wb-asr` 默认处于**关闭状态（opt-in）**，需先手动启用插件后，输入框才会显示麦克风按钮。

1. **启用插件**：打开 Swai，进入插件管理页面，找到 **`dsh-voice-input-wb-asr`**（语音输入），将其切换为启用状态（如有提示则刷新/重启界面）。
2. **选择识别线路**：进入该插件的设置项，在 **识别线路** 中选择与刚才 `DOMAIN` 一致的选项：
   - `www.workbuddy.cn` → 选择 **国内版（`workbuddy.cn`）**
   - `www.workbuddy.ai` → 选择 **国际版（`workbuddy.ai`）**
3. **粘贴保存 Token**：在 **WorkBuddy Token** 输入框粘贴提取出的完整 JWT 字符串（通常以 `eyJ` 开头，长度在 1500 字符左右），点击 **保存 Token**。
   - 保存后状态徽标会变为 **已配置**，输入框不会回显明文。
4. **授予麦克风权限**：回到对话界面，点击或长按输入框旁的麦克风按钮，首次使用时在系统弹窗中点击 **允许** 授予麦克风权限即可开始语音输入。

---

## 六、有效期、安全提示与常见问题（FAQ）

### 有效期与安全
- **有效期**：WorkBuddy `access_token` 有效期通常为 **28 天**（`expiresIn: 2419200` 秒）。到期后语音识别会报 `401` 或 `invalid or expired JWT`，只需在电脑端重新打开 WorkBuddy 刷新登录态，并再次执行上方提取命令覆盖粘贴即可。
- **隐私安全**：Token 仅保存在手机端 Swai 本地配置中，不会上传到第三方服务。**请勿将真实 Token 截图、公开分享或提交到任何 Git 仓库。**

### 常见问题排查

| 问题现象 | 原因与解决方法 |
| :--- | :--- |
| **报错 `No such linked binding: electron_browser_workbuddy_storage`** | 误用了系统全局 `node` 执行脚本。必须使用 WorkBuddy 自带的 `Electron` / `WorkBuddy.exe` 并带上 `ELECTRON_RUN_AS_NODE=1`。 |
| **报错 `ENOENT: no such file or directory, open '...workbuddy-desktop.info'`** | 电脑端尚未登录 WorkBuddy，或使用的是国际版（请改查 `~/.workbuddy-ai/auth/workbuddy-desktop.info`）。 |
| **升级 WorkBuddy 后报错 `cp.t is not a function` 等** | 新版本重新混淆了 `app.asar/main/credential-protection.js` 的短导出名。可在 `ELECTRON_RUN_AS_NODE=1` 下打印 `Object.keys(cp)` 或检索 `credential-protection.js` 中包含 `loggerGet` / `symmetric` / `fields` / `decodeString` 的对应导出名并替换 `t / B / _ / v`。 |
| **WS 握手或语音识别返回 `401` / `403`** | 1. 检查手机端所选「识别线路」是否与 `DOMAIN` 一致；<br>2. 检查粘贴的 Token 是否被截断或包含多余换行；<br>3. 检查 `EXPIRES_AT` 是否已过期。 |
| **配置完 Token 后输入框没有麦克风按钮** | 确认已在插件管理中**启用** `dsh-voice-input-wb-asr` 插件，启用后重启或刷新 Swai 界面。 |
| **点击麦克风按钮无反应或提示无权限** | 检查系统「设置 → 应用与元服务 → Swai → 权限」中是否已开启 **麦克风** 权限。 |
