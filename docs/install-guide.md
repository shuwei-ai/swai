# Swai 安装指南（HarmonyOS NEXT）

由于 HarmonyOS NEXT 真机出于安全机制，**不支持直接点击安装未签名的 `.hap` 安装包**，而 Swai 在 [GitHub Releases](https://github.com/shuwei-ai/swai/releases) 中发布的是通用未签名包（`Swai-x.x.x-unsigned.hap`），因此在安装到手机前需要先完成签名。

本文提供两种安装方式：
- **方式一（推荐，普通用户）**：使用开源工具 [**小白调试助手**](https://github.com/likuai2010/auto-installer)（Auto-Installer）图形化一键自动签名并安装，**无需安装 DevEco Studio**。
- **方式二（开发者）**：使用 DevEco Studio 从源码编译并自动签名安装。

---

## 一、安装前准备

在开始安装前，请先确认满足以下条件：

| 项目 | 要求说明 |
| :--- | :--- |
| **手机系统** | **HarmonyOS 6.0.2+（API 22+）**，`arm64-v8a` 真机（可在「设置 → 关于本机」查看；HarmonyOS 4.x 等安卓兼容版不支持 `.hap`） |
| **电脑设备** | Windows 10/11 或 macOS（Apple Silicon / Intel 均可） |
| **数据线** | 支持**数据传输**的 USB 线（部分仅充电线无法识别调试设备） |
| **华为账号** | 一个已完成实名认证的**华为账号**（用于向华为云申请绑定当前手机的个人调试证书与 Profile） |
| **Swai 安装包** | 前往 [Swai Releases](https://github.com/shuwei-ai/swai/releases/latest) 下载最新的 `Swai-x.x.x-unsigned.hap` |

---

## 二、方式一：使用「小白调试助手」一键签名安装（推荐）

[**小白调试助手**](https://github.com/likuai2010/auto-installer)（原名 Auto-Installer）是一款基于 OpenHarmony `hdc` 的免费开源跨平台工具，支持 Windows、macOS、Linux 与 HarmonyOS NEXT。它可以自动登录华为账号申请调试证书、绑定设备 Profile，并将未签名 `.hap` 一键签名安装到真机。

### 第 1 步：手机开启开发者模式与 USB 调试

1. 打开手机 **设置 → 关于本机**（或「设置 → 系统 → 关于手机」），连续快速点击 **版本号** 7 次，按提示输入锁屏密码，直到提示「您正处于开发者模式」。
2. 返回 **设置 → 系统和更新（或系统） → 开发者选项**。
3. 使用数据线将手机连接到电脑，手机弹出「USB 连接方式」时选择 **传输文件**。
4. 在「开发者选项」中打开 **USB 调试**（建议同时开启「仅充电模式下允许 ADB/USB 调试」）。
5. 手机屏幕弹出「允许 USB 调试」授权框时，勾选 **始终允许** 并点击 **允许**。

### 第 2 步：下载并运行小白调试助手

前往 [likuai2010/auto-installer Releases](https://github.com/likuai2010/auto-installer/releases) 下载对应系统的最新版本（推荐 `3.1.0` 及以上）：

- **Windows**：下载 `hap_installer-Windows-x.x.x.zip`，解压到**纯英文路径**（避免中文路径引发异常），双击运行解压目录中的 `hap_installer.exe`。
- **macOS**：下载 `hap_installer-Mac-x.x.x.zip` 并解压，首次运行前需在终端执行以下命令解除系统隔离属性，再打开应用：
  ```bash
  xattr -d com.apple.quarantine /你的解压路径/hap_installer.app
  ```

> **提示**：小白调试助手 2.5.0 及以上版本已采用新签名算法并脱离 Java 依赖；3.1.0 版本还支持保留登录状态、自动配置无线调试端口、已安装应用一键续期与到期日历提醒。

### 第 3 步：登录华为账号并确认设备已连接

1. 打开小白调试助手后，先确认界面中的 **设备** 一栏已识别到你的鸿蒙手机（保持手机处于解锁状态）。
2. 点击 **华为账号** 入口登录你的华为账号。

> **网络提示**：登录华为账号及自动申请证书/Profile 需要直连华为云服务。如遇登录卡住或证书申请失败，请**暂时关闭电脑上的代理软件与系统代理**，确保使用中国大陆直连网络。

### 第 4 步：选择 Swai 安装包并自动签名安装

1. 在「软件安装包」一行，点击右侧的 **选择** 按钮（或直接拖入），选中已下载的 `Swai-x.x.x-unsigned.hap`。
2. 点击 **开始调试（自动签名）**。
   - ⚠️ 请**不要**点击「直接安装（需要已签名的文件）」，因为 Release 提供的是未签名包。
3. 等待约 1～3 分钟（Swai 安装包约 200 MB，签名与推送需要一定时间，期间请勿关闭窗口或拔掉数据线）。
4. 手机端如弹出安装确认提示，点击 **允许** 即可完成安装。

### 第 5 步：关于调试签名续期

通过个人华为账号签发的调试证书/Profile 存在有效期（到期后打开应用可能闪退或提示无法运行）。
- 使用 **小白调试助手 3.1.0+** 时，可直接点击工具内的 **一键续期**，并可添加系统日历提醒，无需卸载重装，应用内数据不会丢失。
- 请勿随意删除电脑「下载 → 小白调试助手」目录下的账号与备份文件，以便后续快速续期。

---

## 三、安装后必做：开启跨应用自动化（无线调试）

Swai 安装完成后，如果希望使用跨应用操控（如自动搜歌、UI 树解析、模拟点击、本地 Shell 终端等），请按以下步骤在手机上完成一次性授权：

1. 进入手机 **设置 → 系统 → 开发者选项**，开启 **无线调试**。
2. 打开 Swai，从左侧拉出导航抽屉，点击 **开发者调试** 卡片（或进入 **Shell 终端**）。
3. 点击连接（应用会自动扫描本机无线调试端口，也可手动填写端口）。
4. 系统弹出「允许无线调试」时，勾选 **始终允许** 并确认。
5. 使用日历、公共文件或后台保活等功能时，按系统弹窗授予对应权限即可。

---

## 四、方式二：开发者从源码编译安装

如果你本地已配置 HarmonyOS 开发环境，也可以直接通过 DevEco Studio 编译安装：

1. 环境要求：DevEco Studio（支持 HarmonyOS **6.0.2+ / API 22+**）+ Node.js 18+。
2. 克隆代码并拉取运行时依赖：
   ```bash
   git clone https://github.com/shuwei-ai/swai.git
   cd swai
   node tools/fetch_deps.mjs
   ```
3. 用 DevEco Studio 打开项目，进入 `File -> Project Structure -> Signing Configs`，勾选 `Automatically generate signature` 生成本地调试签名。
4. 运行一键编译安装脚本（或直接点击 DevEco Studio 的 Run 按钮）：
   ```bash
   ./tools/install.sh
   ```

---

## 五、常见问题排查（FAQ）

| 问题现象 | 可能原因与解决方法 |
| :--- | :--- |
| **登录华为账号卡住 / 申请 Profile 失败** | 1. 关闭电脑上的代理软件与系统代理，使用大陆直连网络；<br>2. 确认华为账号已完成开发者实名认证。 |
| **小白调试助手识别不到手机** | 1. 更换支持数据传输的 USB 线并插在电脑主板接口；<br>2. 保持手机亮屏解锁，重新插拔并确认点击了「允许 USB 调试」；<br>3. 确认手机 USB 模式不是仅充电（选「传输文件」）。 |
| **macOS 打开提示“应用已损坏”或无法验证** | 在终端执行 `xattr -d com.apple.quarantine /路径/hap_installer.app` 解除系统隔离。 |
| **安装报错 `min api version` / 版本不兼容** | Swai 要求 **HarmonyOS 6.0.2+（API 22+）**，请先将手机系统升级至最新正式版/公测版。 |
| **报错 `no signature file` / 签名校验失败** | 误点了「直接安装」，请改用 **开始调试（自动签名）** 重新安装 `Swai-x.x.x-unsigned.hap`。 |
| **工具路径或文件名报错** | 将小白调试助手与 `.hap` 文件放到**不含中文和空格**的目录下重试。 |

如仍遇到安装问题，欢迎在 [GitHub Issues](https://github.com/shuwei-ai/swai/issues) 提交报错截图，或微信扫码加入 [Swai 交流群](../README.md#-交流社群-community) 获取帮助。
