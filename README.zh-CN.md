<p align="center">
  <a href="README.md">English</a> &nbsp;·&nbsp;
  <b>简体中文</b>
</p>

<h1 align="center">☕ KeepWorking</h1>

<p align="center">
  <b>面向 MacBook Air M5 等 Apple Silicon 设备的合盖长期运行 AI 工具助手 —— 具备温控、电量、电源模式与退出安全保护。</b><br>
  <sub>菜单栏咖啡杯 · 简体中文 / English 实时切换 · 基于 <a href="https://github.com/Aboudjem/Sleepless">Sleepless</a>（MIT 协议）</sub>
</p>

<p align="center">
  <a href="https://github.com/Draper002/KeepWorking/actions/workflows/ci.yml"><img alt="CI" src="https://img.shields.io/github/actions/workflow/status/Draper002/KeepWorking/ci.yml?branch=main&label=CI&logo=githubactions&logoColor=white&style=flat-square&color=8B5CF6"></a>
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-D946EF?style=flat-square"></a>
  <img alt="Platform: macOS 13+, Apple Silicon" src="https://img.shields.io/badge/macOS%2013%2B-Apple%20Silicon-8B5CF6?style=flat-square&logo=apple&logoColor=white">
  <img alt="Telemetry: none" src="https://img.shields.io/badge/telemetry-none-D946EF?style=flat-square">
</p>

> [!NOTE]
> 合盖会触发 macOS 硬件级休眠，常规 `caffeinate` 应用无法覆盖。KeepWorking 通过严格限定两条命令的 `pmset disablesleep` 保持合盖运行，**不要求屏幕常亮**。实际表现取决于具体 Apple Silicon 硬件与 macOS 版本，**不声称适配所有硬件**，也**绝不绕过** macOS 登录、温控、电池或系统安全保护。

> [!WARNING]
> **温度与物理散热提示：** 温度保护基于 Apple 公开 API `ProcessInfo.thermalState`，在持续 `serious`（去抖 30 秒）或立即检测到 `critical` 时安全退出防休眠且不会自动重启。该机制**不能保证避免所有过热情况** —— **切勿将合盖的 MacBook 放入包内、内胆包或密闭空间中长时间高负载运行。**

## 核心特性

| | 功能 | 说明 |
|---|---|---|
| ☕ | **咖啡杯菜单栏与中英文界面** | 保留原生单色 SF Symbols 咖啡杯：空杯 = 关闭 · 热杯 = 保持唤醒 · 热杯+圆点 = 电池供电受保护 · 咖啡杯+警示标 = 状态异常/未知。支持简体中文 / English / 跟随系统实时切换并持久记住。 |
| 🔁 | **可选的登录自动恢复** | **默认关闭。** 记住上次明确启用意图与 UTC 定时截止时间；重启/登录后仅当该开关明确开启、定时未过期、温度与电源均安全且授权正常时才恢复。发生故障、低电量、温控退出、定时到期、用户退出或手动关闭后绝不反复自动开启；不绕过登录或 FileVault 安全机制。 |
| 🩺 | **稳定性自检与严格解析** | 真实读取 `pmset -g` 与 `pmset -g batt`；读取失败或解析异常时明确显示「状态未知」，绝不假报开启或关闭，也绝不把未知电量误报为 100%。正确识别无电池桌面供电状态；每次写入后二次回读校验，失败时受控退避重试并自动终止，不陷入死循环。 |
| 🛡️ | **退出安全与异常遗留恢复** | 正常退出或关闭时停掉全部定时与监控，按原真实状态安全恢复（不擅自覆盖第三方既有 `SleepDisabled` 设置）并验证执行结果，失败绝不假装成功。崩溃或被 `kill -9` 后，下次同次启动自动识别并恢复遗留状态。 |
| 🌡️ | **温度保护** | 监听 Apple 公开 `ProcessInfo.thermalState`：持续 `serious` 去抖后安全退出，`critical` 立即退出并阻止开启，发出明确告警且绝不自动重启。 |
| ⚡ | **电源模式与 20% 低电量底线** | 适合 AC 外接长期运行；拔电时可选 **恢复休眠 / 电池定时 / 继续运行**。默认低电量硬底线为 **20%**（可调 5–50%，低于 15% 显示安全提示），硬电量底线始终优先于用户强制开启与低耗电模式。 |
| 📡 | **选配只读本机网络与 AI 应用状态** | **默认关闭。** 网络路径监听使用本机 `NWPathMonitor`（不发送外部网络请求）；应用状态仅只读检查本机运行列表（`NSWorkspace` + `ps -axo comm=` 仅取进程基名，**绝不读取或记录命令行参数、凭证、Token 或会话内容**）。异常通知去重并节流，不自动重启 AI 程序，不依赖远程服务，不宣称可读取任务进度或额度。 |
| ⏱️ | **灵活自动关闭定时** | 支持 `关闭 / 30m / 1h / 2h / 4h / 8h` 及自定义合法区间（`1–1440` 分钟，如 `45m`、`1.5h`、`2h30m`）。实时倒计时、基于 UTC 时间戳抗时区与重启变化、到期保证恢复休眠、恢复失败明确告警。 |

## 构建与安装（macOS）

无需 Xcode 工程，仅需 Apple Command Line Tools（`xcode-select --install`）：

```sh
git clone https://github.com/Draper002/KeepWorking.git
cd KeepWorking

# 仅构建 ./build/KeepWorking.app（绝不触碰 sudo、系统休眠或菜单栏）
./build.sh

# 或构建并安装到 /Applications + 安装最小权限 sudoers 授权 + 用户登录项
./install.sh
```

运行无特权纯 Swift 状态机单元测试（严禁调用真实 `pmset` 或 `sudo`）：

```sh
# 仅需 Command Line Tools（无需完整 Xcode / XCTest）
bash ./test-clt.sh

# 或在具备完整 Xcode / XCTest 的环境中通过 SwiftPM 运行
swift test
```

## 与原版 Sleepless / 其他工具共用 `disablesleep` 的协调与迁移

KeepWorking 与原版 [Sleepless](https://github.com/Aboudjem/Sleepless) 及其他防休眠工具（如 **AiShortVideo**）共存时的安全边界：

- **独立标识：** `KeepWorking.app`、Bundle ID `com.draper002.KeepWorking`、登录项 `com.draper002.KeepWorking.plist`、以及独立 sudoers 规则 `/etc/sudoers.d/keepworking-disablesleep`。
- **不破坏原版：** `./install.sh`、`./grant.sh` 和 `./uninstall.sh` **绝不会**静默替换、修改、扩大或删除 `/Applications/Sleepless.app`、`com.aboudjem.Sleepless` 或 `/etc/sudoers.d/sleepless-disablesleep`。
- **机级 `SleepDisabled` 所有权协调：** `pmset disablesleep` 是整台 Mac 共用的单一内核标志。当 KeepWorking 未主动管理而检测到其他程序（如 Sleepless、AiShortVideo 或手动 `pmset`）已将 `SleepDisabled` 设为 `1` 时，KeepWorking **绝不会**误将他人的 ON 当成自己的启用成功，也**绝不会**擅自更改他人开关，而是明确显示冲突提示，待其他工具关闭并恢复 OFF 基线后再由 KeepWorking 接管。
- **手动可选迁移：** KeepWorking 绝不擅自读取其他软件数据。如需导入原版 Sleepless 的电量底线（例如原有手动 5% 设置，导入时会附带低电量安全提示），可在弹窗底部点击 **迁移 Sleepless 设置…** 并确认。

## 真实 Mac 合盖安全验收建议

在真实 Apple Silicon Mac（如 MacBook Air M5）上进行合盖验收前，请遵循以下无害步骤：

1. **确认无运行中的关键任务会受影响**，避免在重要下载、渲染或 AI 任务中途做切换测试。
2. **先隔离其他防休眠工具：** 暂时关闭 Sleepless、AiShortVideo 或其他可能改动 `pmset disablesleep` 的工具，确保整机仅由单一控制方管理。
3. **观察 OFF 基线：** 在终端执行 `pmset -g | grep -i SleepDisabled`，确认当前为 `0`（或无该行）。
4. **开放通风桌面 + 无害时间戳心跳（10–15 分钟）：** 将 Mac 置于开放通风的桌面上（**严禁**放包内，也**不要**做真实高热压测试），开启 KeepWorking 并合盖，运行 10–15 分钟无害时间戳心跳（例如每 60 秒记录一次 `date` 到临时日志）。
5. **退出后回读基线：** 开盖并正常退出 KeepWorking，再次执行 `pmset -g | grep -i SleepDisabled`，确认已可靠回到 OFF 基线（`0` 或无该行）。

## 崩溃或强杀（`kill -9`）后的安全恢复方式

由于 `pmset disablesleep` 属于运行时内核标记，若程序异常退出，您可通过以下任意一种方式安全恢复正常休眠：

1. **重新打开 KeepWorking** —— 程序会自动识别同次开机下遗留的由 KeepWorking 开启的防休眠状态，自动执行 `disablesleep 0` 并回读验证。
2. **在终端手动执行一条命令：**
   ```sh
   sudo /usr/bin/pmset -a disablesleep 0
   ```
3. **重启 Mac** —— macOS 重启时会自动将运行时 `SleepDisabled` 归零。

## 最小权限与卸载

KeepWorking 保持原版最小权限原则，`/etc/sudoers.d/keepworking-disablesleep`（`root:wheel`，`0440`）仅允许两条字面精确命令，没有任何通配符：

```
<you> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
```

完全移除 KeepWorking、登录项及其 sudoers 授权（不会影响已有的 Sleepless）：

```sh
./uninstall.sh
```

完整威胁模型与审计指南请参阅 [SECURITY.md](SECURITY.md) 与 [docs/AUDIT.md](docs/AUDIT.md)。

## 开源致谢与许可证

KeepWorking 衍生自 **Adam Boudjemaa** 的开源项目 **[Sleepless](https://github.com/Aboudjem/Sleepless)**（基线提交 `2a690e50724ffc17440ef58e5e0c9f69c82452fa`）。

遵循 [MIT 许可证](LICENSE) © 2026 Adam Boudjemaa；KeepWorking 修改部分 © 2026 Draper（`Draper002/KeepWorking`）。
