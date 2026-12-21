# 大众 ID.4 ESP32-S3-N16R8 临时 SSH 工具棒

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

用一块 **ESP32-S3-N16R8 双 Type-C 开发板** + 配套 Windows 脚本，免拆机、免 U 盘、免手敲长命令，按需在大众 ID.4 Linux 车机上启动**仅运行于内存 `/tmp` 的临时 SSH**，同时自带手机端网页虚拟键盘和 SSH 加密隧道装 APK 工具。

> **安全提示**
> - 本工具**仅限车辆挂 P 挡静止停放时使用**，操作完毕立即拔下板卡，**严禁插着板卡行车**。
> - 默认模式只向车机内存 `/tmp` 与运行时 `iptables` 写入临时配置，**不修改 `/lge` 或 `/data` 持久分区**。如未通过 SSH/ADB 自行改动车机文件，重启车机即可清空本次临时状态。
> - 开源协议见 [LICENSE](LICENSE)；使用本项目所产生的任何风险由使用者自行承担。
>
> **完整保姆级图文手册 & 8 大故障急救卡**：请查看 **[00-傻瓜式操作说明.md](00-傻瓜式操作说明.md)**（含车型版本核对表、原理解释及无限重启救砖卡）。

---

## 手机端网页界面预览

<table>
  <tr>
    <td align="center" width="33%"><img src="docs/images/ui-1-temp-ssh.jpg" width="240" alt="一键 SSH"><br><b>一键 SSH</b></td>
    <td align="center" width="33%"><img src="docs/images/ui-2-virtual-keyboard.png" width="240" alt="虚拟键盘"><br><b>虚拟键盘</b></td>
    <td align="center" width="33%"><img src="docs/images/ui-3-rescue-settings.jpg" width="240" alt="救砖与设置"><br><b>救砖与设置</b></td>
  </tr>
</table>

---

## 0. 你需要准备什么

| 物品 | 要求 | 避坑提醒 |
|---|---|---|
| 开发板 | **ESP32-S3-WROOM-1-N16R8**（16MB Flash + 8MB OPI PSRAM，双 Type-C 口） | 认准主控丝印 `ESP32-S3-N16R8`；普通 ESP32 / C3 / C6 无原生 USB HID，不适用 |
| 数据线 | 至少 1 根**支持数据传输**的 USB 线 | **纯充电线无法识别**；部分克隆板原生 OTG 口缺 5.1kΩ `Rd` 电阻，若双头 C-to-C 线无反应，请改用 **Type-C 转 USB-A 母口 + A-to-C 数据线** |
| 电脑 | Windows 10 / 11 笔记本（带 WiFi） | 自带 OpenSSH 即可（脚本也会自动探测 Git for Windows 里的 `ssh.exe`） |
| 手机 | 任意智能手机 | 用于连板卡热点 `ID4-S3-Tool` 点按钮控制 |

> **双 Type-C 口辨认与供电禁忌（必看）**
> - **CH340C 串口烧录口**：靠近 `RST` / `BOOT` 按键与 TX/RX 指示灯，**只用于连电脑烧录固件**。
> - **原生 USB-OTG 口**：直连芯片 `GPIO19 (USB_D-)` / `GPIO20 (USB_D+)`（板载 WS2812B 彩灯位于 `GPIO48`），**用于插车机或电脑模拟键盘**。
> - **严禁同时插两个 Type-C 口**（许多开发板双口 5V 共线，防止电脑与车机之间电源倒灌）。

---

## 步骤 1：给板卡刷入固件（二选一）

### 方式 A：免装 VS Code，网页 1 分钟直刷（推荐新手）

1. 从本仓库 **Releases** 页面或直接下载 **[firmware/id4-s3-tool-merged-0x0.bin](firmware/id4-s3-tool-merged-0x0.bin)**（单文件合并固件，烧录偏移 `0x0`）。
2. 用数据线将开发板的 **CH340C 串口口** 插到电脑（若电脑未识别 `COM` 口，先安装 WCH 官方 `CH341SER` 驱动）。
3. 用 Chrome 或 Edge 浏览器打开乐鑫官方网页烧录工具：[ESP Tool JS](https://espressif.github.io/esptool-js/)。
4. 点击 **Connect**，选中开发板对应的 `COM` 口（如出现连接失败，按住板卡 `BOOT` 键 → 点按一下 `RST` 键 → 松开 `BOOT` 键后再点 Connect）。
5. **Flash Address** 填写 **`0x0`**，选择刚下载的 `id4-s3-tool-merged-0x0.bin`，点击 **Program** 等待进度条到 100%。
6. **烧录完成后点按一下板卡上的 `RST` 键**退出下载模式，板载彩灯亮起**蓝色慢速呼吸灯**即刷写成功。

### 方式 B：用 VS Code + PlatformIO 从源码编译烧录（适合开发者）

1. 将本仓库下载/克隆到**纯英文且不含空格**的路径（例如 `C:\dev\id4-s3-tool`）。
2. 打开 VS Code，安装 **`PlatformIO IDE`** 扩展，打开本项目目录。
3. 把开发板的 **CH340C 串口口** 插到电脑，在 VS Code 底部状态栏选择对应 `COM` 口。
4. 依次点击 **Build**（首次会联网下载 `espressif32@6.9.0` 工具链）→ **Upload** 烧录。若之前手动进过下载模式，刷完后点按一次 `RST` 键启动。

---

## 步骤 2：在家里先做电脑自测（强烈建议，省得上车白跑）

1. 拔掉烧录线，改用**带数据传输的线缆**将开发板的 **原生 USB-OTG 口** 插到电脑。
2. 观察板载彩灯变为**常亮淡绿灯**（表示电脑已识别为 HID 键盘）。
   - *GPIO48 彩灯状态速查*：蓝色慢呼吸 = 等 USB 枚举｜常亮淡绿 = 已连就绪｜青色快闪 = 正在输入｜红色快闪 = 抢窗救砖模式已武装。
3. 手机连接板卡发出的 WiFi：
   - 名称：**`ID4-S3-Tool`**
   - 默认密码：**`id4s3tool888`**
   - 如手机弹出“无互联网连接”，请点击 **“保持连接 / 使用此网络”**（或暂时关闭移动数据），再打开浏览器访问 **`http://192.168.4.1`**。
4. 确认网页右上角显示绿色 `已连接车机 USB`。电脑打开空白记事本并将输入法切至**纯英文（EN）**，手机切到【虚拟键盘】标签页输入 `hello id4` 点击【发送并回车】——记事本里打出字即硬件与网页自测通过。
5. 双击运行 **[pc-tools/0-check-pc-env.bat](pc-tools/0-check-pc-env.bat)**，自动体检本机 `ssh`、`ssh-keygen`、`adb` 与板卡 USB 状态。

---

## 步骤 3：上车 4 步开启临时 SSH

1. **挂 P 挡开机，先开车机热点**：车机通电进主界面，**先在车机屏幕打开 WiFi 热点**（名称形如 `My VW xxxx`，务必设好热点密码），避免后续开热点刷新防火墙规则。
2. **插板卡 OTG 口**：将开发板的 **原生 USB-OTG 口** 插入车机中控台**带数据传输**的 Type-C 口（若 3 秒后仍为蓝灯，换一个接口或改用 C-to-A 转接头 + A-to-C 数据线）。确认灯变**常亮淡绿**。
3. **手机一键开启**：手机连 `ID4-S3-Tool` 打开 `http://192.168.4.1`，点击 **【一键开通临时 SSH（免固化·免公钥）】**。
   - 等待约 **25~45 秒**（以网页进度条到 **100%** 为准；`v1.1` 会自动检测 `22` 端口是否被 `3001` 等原厂 `sshd.socket` 占用，被占用则自动改用 **`2222`** 端口并放行防火墙，**不动任何原厂服务**。首次排错可先取消勾选“完成后自动切回桌面”，以便查看 `===ID4_SSH_READY:端口===`；`3001` 实测也可能保持原厂界面不黑屏静默执行，均属正常）。
   - *也可不连手机*：确认绿灯后按住板载 `BOOT` 键 **2~5 秒后松开**，即可触发同等流程。
4. **电脑登录 SSH**：
   - 先**关闭电脑上的代理/VPN（尤其是 TUN 模式）**，防止劫持 `10.173.x.x` 流量。
   - 笔记本连接车机热点 `My VW xxxx`。
   - 双击 **[pc-tools/1-connect-ssh.bat](pc-tools/1-connect-ssh.bat)**，脚本会自动探测 **`2222 / 22`** 的真实 SSH Banner 并直连。若提示输入密码直接按回车；若直接跳出 `#` 说明已自动免密进入车机 `root` 终端。

---

## 步骤 4：电脑一键备份与安装 APK

- **首次连上必跑 — 只读备份与侦察**：双击 **[pc-tools/2-backup-inspect.bat](pc-tools/2-backup-inspect.bat)**（自动探测 `2222 / 22`），会把车机原厂 `wlan_startup.sh`、`wlanmgr.service` 和 `env-report.txt`（含 `netstat`/`systemctl`/`br0` 邻居信息）保存到 `pc-tools\backups\<时间戳>\`（已被 `.gitignore` 排除，不会误传到 GitHub）。请查看报告里的 `binaries`（确认原厂自带 `sshd` 与 `base64`/`openssl`）和 `android 192.168.0.99`（注：原厂 `3001` 默认关闭 `5555`，显示 `TIMEOUT`/`CLOSED` 属正常，需先在车机安卓侧开启 ADB 调试）。
- **通过 SSH 加密隧道装 APK（不暴露 5555 端口）**：
  1. 双击 **[pc-tools/3-adb-tunnel.bat](pc-tools/3-adb-tunnel.bat)**（自动探测 `2222 / 22`）。若本机未装 `adb.exe`，**在有外网时输入 `Y` 即可一键从 Google 官方下载解压到 `pc-tools\platform-tools\`**（无需手动配系统 `PATH`，也已被 `.gitignore` 排除）。
  2. 连上车机热点（关掉代理 TUN）后输入车机内部安卓 IP（直接回车默认 `192.168.0.99`），隧道建立后**保持该窗口不要关闭**。
  3. 另开一个 PowerShell 窗口，按提示执行 `adb connect 127.0.0.1:5555`、`adb devices`、`adb install -r "安装包路径.apk"`。

---

## 常见问题速查表

| 现象 | 常见原因 | 处理办法 |
|---|---|---|
| 双击 `.bat` 提示找不到 `ssh` | Windows `PATH` 缺少 `System32\OpenSSH` 或未装 OpenSSH 客户端 | 脚本已内置自动探测 `System32\OpenSSH` 与 Git for Windows；若仍报缺失，请在 Windows 设置 → 可选功能安装 **OpenSSH 客户端**，再跑 `0-check-pc-env.bat` |
| 未连车机热点却显示 `10.173.189.1` 已通 | 电脑代理/VPN 的 **TUN 模式**接管了 TCP 握手 | 连车机热点操作前先关闭代理/VPN（尤其是 TUN 模式）；`1`/`2`/`3` 号脚本均会先校验 `10.173.x.x` 网段与真实 SSH Banner |
| `0-check-pc-env.bat` 提示板卡仍在 ROM 下载模式 | 烧录后尚未重启退出下载模式 | 点按一下板卡 **`RST` 键**（或重新插拔 OTG 线）即可启动固件 |
| 插车机后一直是蓝灯，不变淡绿 | 插了纯充电口 / 纯充电线 / 缺 C-to-C `Rd` 电阻 | 更换数据线或改用 C-to-A 转接头 + A-to-C 线，换另一个车机接口重试 |
| 手机连 `ID4-S3-Tool` 打不开 `192.168.4.1` | 手机因无外网自动切回了移动流量 | 点击 WiFi 弹窗“保持连接”，或暂时关闭手机移动数据 |
| 点击一键开通后车机屏幕变黑（或没变黑） | 切终端 `Ctrl+Alt+F1` 黑屏属正常；`3001` 固件实测可能保持原厂界面**静默执行** | 等待进度条走到 100%，直接运行 `1-connect-ssh.bat` 验证；如黑屏需切回可点网页【切回原厂桌面 (F7)】/ 备选 `Ctrl+Alt+F2`、`Alt+F2` |
| 进度条走完但连不上 `2222 / 22` 端口 | (1) `3001` 原厂 `sshd.socket` 占用 `22` 且板卡仍是旧版 `v1.0` 固件；(2) 打字漏字符校验中止；(3) 先注脚本后开热点冲掉了 `iptables`；(4) 原厂无 `sshd` | 升级刷入 **`v1.1` 固件**（自动改用 `2222`，不动原厂服务）；把打字速度调至 `25ms` 重跑；确认已先开热点 |
| 出现异常想恢复原厂 | 未做持久化时全部状态均在内存 `/tmp` | 点击网页【重启车机】，或**长按车机屏幕左侧电源键 10 秒强制重启** |
| 忘记改过的 `ID4-S3-Tool` WiFi 密码 | 自定义密码保存在板卡 NVS 中 | 给板卡通电后**长按 `BOOT` 键 10 秒**，彩灯闪黄灯 3 次后恢复出厂（密码 `id4s3tool888`，清空公钥、重置热键与速度） |

---

## 仓库目录结构

```text
id4-s3-tool/
├── platformio.ini                 # PlatformIO 编译配置（锁定 espressif32@6.9.0 / dio_opi）
├── LICENSE                        # MIT 开源许可证
├── .gitignore                     # 已排除 .pio/、release/、pc-tools/backups/、pc-tools/platform-tools/
├── README.md                      # 本文档（快速上手）
├── 00-傻瓜式操作说明.md            # 完整保姆级操作说明 + 车型核对 + 8 大故障急救卡
├── docs/
│   └── images/                    # 板卡手机网页 3 个标签页实拍截图
├── firmware/
│   └── id4-s3-tool-merged-0x0.bin # 合并好的单文件免编译固件（烧录地址 0x0）
├── src/
│   ├── config.h                   # WiFi 默认值、引脚（GPIO19/20/48/0）与时序常量
│   ├── car_scripts.h              # 车机端临时 SSH 启动脚本与还原指令生成器
│   ├── web_ui.h                   # 离线手机网页控制台（一键 SSH / 虚拟键盘 / 救砖与设置）
│   └── main.cpp                   # ESP32-S3 主固件（双核隔离、SHA-256 校验、HID 队列）
└── pc-tools/
    ├── 0-check-pc-env.bat         # 上车前电脑环境一键自检
    ├── 1-connect-ssh.bat          # 一键连接车机临时 SSH
    ├── 2-backup-inspect.bat       # 只读备份原厂文件与环境报告
    ├── 3-adb-tunnel.bat           # SSH 加密隧道 -> ADB（支持一键下载官方 Platform-Tools）
    ├── 4-gen-ssh-key.bat          # 可选生成 Ed25519 SSH 公钥并复制到剪贴板
    └── scripts/
        ├── common.ps1             # 跨电脑通用工具模块（无本机硬编码路径）
        ├── check-pc-env.ps1
        ├── connect-ssh.ps1
        ├── backup-inspect.ps1
        ├── adb-tunnel.ps1
        └── gen-key.ps1
```

---

## 进阶说明：工作边界与后续固化演进

1. **工作原理边界**：阶段一仅向车机 `/tmp/p.b64`、`/tmp/id4_ssh.sh`、`/tmp/id4_ssh/` 写入文件（若缺失会执行 `mkdir -p /var/empty /run/sshd` 并添加运行时 `iptables` 规则）。SHA-256（降级 MD5）校验仅作用于解码后的 `/tmp/id4_ssh.sh`，若车机无校验工具会直接中止（fail-closed）；外部输入包装命令本身仍通过单向 USB HID 发送。
2. **默认免公钥前提**：阶段一默认空密码登录仅用于临时调试，请确保车机热点已设密码且仅连接操作电脑。
3. **可选启用公钥认证**：双击 **[pc-tools/4-gen-ssh-key.bat](pc-tools/4-gen-ssh-key.bat)** 生成 `id4_ed25519.pub`（自动复制），电脑连 `ID4-S3-Tool` 打开 `http://192.168.4.1` → 【救砖与设置】粘贴保存。**注意：此公钥仅作用于本工具棒拉起的临时 `/tmp/id4_ssh`**；若以后安装了第三方持久化 `sshd`，需单独配置持久化 `authorized_keys`。
4. **救砖功能前提**：【救砖与设置】里的还原按钮仅读取车机本地 `/data/lge/wlan_startup.sh.orig`（或 `.bak` / `wlan.installbak`），不会读取电脑 `pc-tools\backups\`。做任何持久化改动前，务必先在车机本地留存只读 `.orig` 备份。

---

## 赞赏与支持

本项目所有固件、源码与教程均**完全免费开源**，仅供大众 ID.4 车友学习与交流，**不附带任何付费门槛或额外功能限制**。

如果这个小工具帮你省去了折腾和手敲命令的麻烦，愿意请作者喝杯咖啡，可通过下方微信赞赏码自愿支持。**赞赏完全自愿，量力而行**；点个免费的 **Star ⭐** 或分享给有需要的车友，同样是对本项目最大的鼓励！

<p align="center">
  <img src="docs/images/donate.jpg" width="240" alt="微信赞赏码"><br>
  <sub>微信扫一扫 · 完全自愿，感谢支持</sub>
</p>
