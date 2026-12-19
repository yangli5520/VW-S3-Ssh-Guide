# 大众 ID.4（MEB Gen1 / ICAS3）S3 工具棒 SSH 傻瓜式操作教程与安全加固脚本

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/Platform-MEB%20Gen1%20%2F%20ICAS3%20(2xxx%2F3xxx)-green.svg)](#先确认你的车能不能用)

> **核心原则**：安全第一。**挂 P 挡操作、先开热点、先用「临时 SSH」体检备份；没把握之前绝不修改原厂启动脚本。**  
> 本仓库只包含教程文档、Windows 批处理助手和车机端 Shell 脚本，**不包含**任何车机固件镜像、厂商二进制、私钥、车辆数据或个人隐私信息。

- 📖 **图文网页版（可开启 GitHub Pages 在线阅读）**：[`docs/index.html`](docs/index.html)
- 🔍 **原版教程 BUG 审计报告**：[`docs/icas3-audit.md`](docs/icas3-audit.md)

---

## 目录结构

```text
id4-s3-ssh-guide/
├── README.md                        ← 本傻瓜式教程（GitHub 首页）
├── LICENSE                          ← MIT 协议（仅覆盖自编文档与脚本）
├── .gitignore                       ← 自动忽略备份与密钥文件，防止误传
├── docs/
│   ├── index.html                   ← 离线/在线图文网页版（GitHub Pages 入口）
│   └── icas3-audit.md               ← 原版教程风险审计报告（为什么不能照抄老教程）
├── pc-tools/                        ← 【Windows 电脑端双击即可使用】
│   ├── 1-connect-ssh.bat            ← 一键 SSH 连接（支持空密码/密钥、22或2222端口）
│   ├── 2-backup-inspect.bat         ← 只读体检 + 备份原厂关键文件到电脑（零风险）
│   ├── 3-deploy-safe-ssh.bat        ← 进阶：部署带「3次失败自动熔断」的安全持久化 SSH
│   └── 4-rollback-ssh.bat           ← 一键卸载持久化 SSH 并恢复原厂
└── scripts/                         ← 【车机端 Shell 脚本，全部严格 Unix LF】
    ├── id4_ssh_fixed_port22.sh      ← 临时 SSH 改进版（22 端口被占用自动回退 2222）
    ├── hook.sh                      ← 加固版开机钩子（含死手开关自动熔断）
    ├── serve.sh                     ← 加固版 SSH 服务（2222 预检通过后才碰 22）
    ├── deploy.sh                    ← 双份备份 + awk 原子替换 + sh -n 校验
    ├── rollback.sh                  ← 三重路径安全回滚
    └── adb-setup.sh                 ← Android ADB 通道恢复脚本
```

---

## 先确认你的车能不能用

| 车型 / 平台 | 软件版本（车机「系统信息 → 软件版本」） | 能否操作 |
| :--- | :--- | :---: |
| ID.3 / ID.4 X / ID.4 CROZZ（2021–2023，MEB Gen1 / ICAS3） | **2xxx / 3xxx**（如 2978、2995、3001） | ✅ 适用 |
| ID.3 / ID.4 Gen2（2024 起，MEB Gen2） | **ID.S 5.0 系列** | ❌ **禁止操作** |

> 经真实 ID.4 **3001 固件**验证：原厂系统默认存在 `root` 空密码、`PermitRootLogin yes`、`PermitEmptyPasswords yes`，且默认启用了 `sshd.socket` 监听 `22` 端口；`wlanmgr.service` 确有 **`FailureAction=reboot-immediate`**。

---

## ⚠️ 5 条保命红线

1. **必须挂 P 挡、车辆静止、电量充足**（严禁行驶中或 OTA 升级期间操作）。
2. **先开「临时 SSH」做体检与备份，绝不一上来就改开机脚本。**
   - **临时 SSH**：只写内存 `/tmp`，重启即清空，**零变砖、零无限重启风险**。
   - **持久化 SSH**：需要修改 `/lge/app_rw/wlan/wlan_startup.sh`；因 `wlanmgr.service` 带 `FailureAction=reboot-immediate`，写错会无限重启，**只能使用本仓库加固版脚本**。
3. **不要照抄网传老教程直接执行 `sed -i '2i ...'`**，也**不要**相信旧文档里 `cp /data/lge/wlan/hook.sh.bak` 这种错误回滚命令（详见 [`docs/icas3-audit.md`](docs/icas3-audit.md)）。
4. **随时备好能进控制台的键盘**：ESP32-S3 工具棒或一把有线 USB-A 键盘 + Type-C 转接头，是断网后的唯一救命通道。
5. **注意大小写与输入法**：测试时关闭 Caps Lock；虚拟键盘只输英文/数字/符号，不要输中文。

---

## 阶段一：零基础「一键开通临时 SSH」（最推荐，零变砖风险）

### 第 1 步：准备东西
- 已刷好工具棒固件的 **ESP32-S3 开发板**（例：热点 `ID4-S3-Tool`，默认密码 `id4s3tool888`）
- **手机**（连板卡热点当遥控器）
- **Windows 笔记本**（连车机热点当终端）
- 一根**支持数据传输的 USB 线**（不要用纯充电线！）

### 第 2 步：车机通电开机，【先开 Wi-Fi 热点】
1. 挂 **P 挡**，通电开机，等车机进入主界面。
2. 在车机设置中 **打开 Wi-Fi 热点**（名称形如 `My VW xxxx`）。

> **为什么必须先开热点**：车机开关热点会刷新 `iptables` 防火墙规则。后开热点可能把临时 SSH 放行的 22 端口冲掉，导致笔记本连不上。

### 第 3 步：插板卡原生 USB-OTG 口 → 手机打开管理页
1. 数据线接板卡的 **原生 USB-OTG 口**（不是 CH340 串口！）到车机 Type-C 数据口。
2. 手机连热点 **`ID4-S3-Tool`**（提示「无互联网」时选择**保持连接**）。
3. 浏览器访问 **`http://192.168.4.1/`**（注意是 `http` 不是 `https`）。
4. 确认右上角显示**绿色「已连接车机 USB」**。

### 第 4 步：首次设置并一键启动
1. **切终端热键**：默认 **`Ctrl+Alt+F1`**（部分固件需切 **`Alt+F3`**）。
2. **打字速度**：首次建议选 **「稳妥 25ms」**（实测在 3001 环境零丢键，约 60–90 秒）。
3. **取消勾选**「完成后自动发 `Ctrl+Alt+F7` 切回桌面」——这样能亲眼看到屏幕上的 `===ID4_SSH_READY===` 或失败原因。
4. 点击蓝色大按钮 **「一键开通临时 SSH」**，等待进度条走到 **100%**。
5. **屏幕变黑是正常的！** 那是切进了 Linux 文本控制台，**不是死机，别慌、别拔线！**

> 工具棒内部先将 Base64 脚本写入内存 `/tmp/p.b64`，经 **SHA256 与 MD5 双重校验通过** 后才执行（丢 1 个字符也会自动中止），全程不触碰 `/lge` 和 `/data`。

### 第 5 步：看车机黑屏最后一行字
- ✅ **`===ID4_SSH_READY===`**：成功！点手机网页绿色 **「切回原厂桌面 (F7)」**。
- ❌ **`===ID4_SSH_FAILED===`**：最常见原因——**原厂 `sshd.socket` 已占用 22 端口**。看下方「[问题 2](#问题-2显示-id4_ssh_failed最常见22-端口被占用)」，3 行命令安全切到 `2222` 端口。
- ❌ **`===HASH_MISMATCH_ABORTED===`**：传输掉字，哈希校验已自动拦截，改 `25ms` 重试即可。

### 第 6 步：笔记本连车机热点，一键登录 & 只读备份
1. 笔记本连接车机热点 **`My VW xxxx`**（不要连手机热点或家里 Wi-Fi）。
2. 双击 **`pc-tools\1-connect-ssh.bat`**（端口回车默认 `22`，方式选 `[1]` 空密码；若提示 `password:` 直接按回车）。
3. 看到 `uid=0(root)` 后，双击 **`pc-tools\2-backup-inspect.bat`**——**绝不修改车机任何文件**，把原厂 `wlan_startup.sh` 和 `iptables.rules` 备份到电脑 `pc-tools\backups\`。

---

## 常见问题：到底「要不要等车机重启」？

把这件事拆成两种情况说清楚：

1. **开工前（正常开机进主界面时）：不需要先重启！**  
   实车验证流程与工具棒（自带 `Ctrl+U`/`Ctrl+C` 清行与旧 PID 清理）均支持开机进主界面后直接操作。网传表格第 1 步先 `reboot` 只是经验性的“清场”。
2. **一旦执行了重启（主动重启或长按电源硬重启）：【必须】等完全重启完再操作！**  
   因为重启期间 USB 会断连重枚举、`getty` 未就绪、`firewall-manager` 最长 60 秒才完成初始化（提前加的规则会被冲掉），且 `10.173.189.1` 热点 IP 尚未建立。
3. **判断“等够了”的 3 个硬标准（同时满足）**：
   - 车机屏幕**完全回到原厂主界面**（约 40–90 秒）；
   - 车机 **Wi-Fi 热点已处于开启状态**；
   - 板卡网页右上角重新变为**绿色「已连接车机 USB」**。
4. **注意**：`ID4-S3-Tool` 板卡本身**没有**「先重启 → 自动等待 → 再执行第二步」的联动流程；如要严格走表格 4445 端口步骤，需人工等满上面 3 个条件后，通过「虚拟键盘」粘贴整行命令（末尾必须带 `&`）：

```sh
( /usr/sbin/iptables -C INPUT -s 10.173.189.0/24 -p tcp --dport 4445 -j ACCEPT 2>/dev/null || /usr/sbin/iptables -I INPUT 1 -s 10.173.189.0/24 -p tcp --dport 4445 -j ACCEPT; /usr/bin/socat TCP-LISTEN:4445,bind=10.173.189.1,reuseaddr,fork EXEC:'/bin/sh -i',pty,stderr,setsid,sigint,sane ) >/dev/null 2>&1 &
```

---

## 阶段二（可选进阶）：安全部署持久化 SSH（带自动熔断）

> 只有当你明确需要「**车机重启后免插 S3 板卡也能连 SSH**」时才需要本步骤；平时只做排查/备份用阶段一就够了。

双击 **`pc-tools\3-deploy-safe-ssh.bat`**，脚本会按 4 道安全门（Gate）逐步执行：
1. **Gate 1**：仅上传 `scripts/*.sh` 到 `/data/lge/wlan/` 并用 `sh -n` 校验语法，不动原厂启动脚本。
2. **Gate 2**：先在备用端口 **`2222`** 做密钥登录预检，**确认能返回 `uid=0(root)`** 才允许继续。
3. **Gate 3**：双份备份 `wlan_startup.sh`（`/data/lge/` 和同分区 `/lge/app_rw/wlan/`），`awk` 生成新文件并通过 `sh -n` 后才 `mv` 原子替换。
4. **自动熔断死手开关**：后续若连续 **3 次**开机没能正常拉起 SSH，钩子会**自动还原原厂脚本并解除布防**，无需键盘即可自愈。

**如需恢复 Android ADB 通道**：连上 SSH 后执行 `sh /data/lge/wlan/adb-setup.sh`，电脑端再执行 `adb connect 10.173.189.1:5555`。

---

## 阶段三：卸载与恢复原厂

- **只用了临时 SSH**：直接重启车机即可，内存 `/tmp` 与运行时防火墙规则自动清空，100% 恢复原厂。
- **部署了持久化 SSH**：双击 **`pc-tools\4-rollback-ssh.bat`**，自动还原 `wlan_startup.sh`、校验语法、解除布防并提示重启。

---

## 故障排查与紧急救砖卡

### 问题 1：车机屏幕变黑了，是不是变砖了？
- 切控制台（`Ctrl+Alt+F1` / `Alt+F3`）后黑屏或左上角有光标是**正常现象**。
- 点网页绿色 **「切回原厂桌面 (F7)」**（备选 `Ctrl+Alt+F2` / `Alt+F2`）。
- 若彻底死机无反应，**长按车机屏幕左侧电源键 10 秒**强制重启（临时模式下重启一定能恢复）。

### 问题 2：显示 `===ID4_SSH_FAILED===`（最常见：22 端口被占用）
真实 3001 固件默认启用 `sshd.socket` 监听 22 端口，直接再起一个 `Port 22` 会报 `Address already in use`（已实测复现）。在「虚拟键盘」先执行 `cat /tmp/id4_ssh/log` 确认，然后输入以下 3 行改用空闲端口 **`2222`**（零风险）：

```sh
sed -i 's/^Port 22/Port 2222/' /tmp/id4_ssh/sshd.cfg
/usr/sbin/iptables -I INPUT 1 -s 10.173.189.0/24 -p tcp --dport 2222 -j ACCEPT
/usr/sbin/sshd -D -e -f /tmp/id4_ssh/sshd.cfg >/tmp/id4_ssh/log 2>&1 &
```

接着运行 `pc-tools\1-connect-ssh.bat`，端口填 **`2222`**。  
（仓库 [`scripts/id4_ssh_fixed_port22.sh`](scripts/id4_ssh_fixed_port22.sh) 为已在仿真环境通过验证的完整自动回退脚本。）

### 问题 3：显示 `===HASH_MISMATCH_ABORTED===`
模拟打字时丢了某个字符，哈希保护机制已自动拦住未执行。将「打字速度」改为 **稳妥 25ms** 重试即可。

### 问题 4：点了按钮完全没反应 / 没切黑屏
确认右上角是绿色「已连接车机 USB」（换数据线、确认插原生 OTG 口而非 CH340 串口）；若仍未进登录界面，将「切终端热键」改为 **`Alt+F3`** 重试。

### 问题 5：搜不到热点或打不开 `http://192.168.4.1/`
确认板卡指示灯正常；手机连热点时选「保持连接（无互联网）」；浏览器地址栏输入 `http://192.168.4.1/`（非 `https`）。

### 问题 6：笔记本连不上 `10.173.189.1` 或提示 `Permission denied`
用 `ipconfig` 确认无线网卡拿到 `10.173.189.x`（连的是车机热点）；确认先开热点再开临时 SSH；临时版在 `1-connect-ssh.bat` 选 `[1]` 空密码，持久化版选 `[2]` 密钥。

### 问题 7：⚠️ 无限重启紧急救砖卡（建议截图存手机）
- **使用了本仓库加固版**：先让它自然重启 **4 次**，会自动触发 `CIRCUIT BREAKER` 原子还原原厂脚本并解除布防。
- **老教程改坏导致无限重启**：用 S3 工具棒「无限重启自动抢窗救砖」，或用 **有线 USB 键盘 + Type-C 转接头** 按 `Ctrl+Alt+F1`（或 `Alt+F3`）→ `root` 空密码 → 执行：

```sh
sh /data/lge/wlan/rollback.sh
# 若没有 rollback.sh，依次尝试以下手动还原命令：
cp -a /data/lge/wlan_startup.sh.bak /lge/app_rw/wlan/wlan_startup.sh
# 或同分区备份：
cp -a /lge/app_rw/wlan/wlan_startup.sh.orig /lge/app_rw/wlan/wlan_startup.sh
# 或直接删除含 hook.sh 的那一行：
grep -v 'hook.sh' /lge/app_rw/wlan/wlan_startup.sh > /tmp/.w && mv -f /tmp/.w /lge/app_rw/wlan/wlan_startup.sh
chmod 755 /lge/app_rw/wlan/wlan_startup.sh
sh -n /lge/app_rw/wlan/wlan_startup.sh && sync && reboot
```

> **重要避坑**：绝对不要照抄某些旧文档里的 `cp /data/lge/wlan/hook.sh.bak /data/lge/wlan/hook.sh`，那个文件从未被创建，**照做救不回无限重启**。

---

## 一句话速记卡

**P挡开机 → 先开热点 → 插 OTG 口 → 手机连 `ID4-S3-Tool` → `http://192.168.4.1/` → 选 `25ms` + 取消自动 `F7` → 点一键临时 SSH → 看到 `===ID4_SSH_READY===` → 点 `F7` 回桌面 → 电脑连车机热点 → 双击 `1-connect-ssh.bat` + `2-backup-inspect.bat`。**

---

## 免责声明与致谢

- **免责声明**：本仓库仅用于个人自有车辆的学习、排查与可维护性研究，风险自负。不包含任何厂商固件、二进制、提取接口类、车辆数据或凭据；不涉及 bootloader 解锁、dm-verity 关闭或分区刷写。改装可能影响车辆保修与合规，请自行评估并遵守当地法律法规。与大众汽车集团及任何供应商无隶属、赞助或背书关系。
- **致谢**：感谢 `vw-id-headunit-lab` 与 `NullYing` 及 ICAS3 车机研究社区分享的基础原理与 `esp32-hid-web` 开源思路。
- **许可证**：[MIT](LICENSE)（仅覆盖本仓库自编文档与脚本）。
