# ICAS3（vw-id-headunit-lab/icas3-agl-root）教程审计报告

> 审计对象：仓库 `main`（1 个提交，无公开 issue）中的 `README.md`、`docs/*.md`、`scripts/*.sh`
> 审计方式：逐行代码审计 + 文档一致性比对 + 自建开机链模拟器实际运行
> 结论时间：2026-11-24　｜　目标平台假设：MEB Gen1 / ICAS3 / SW 2995

---

## 0. 结论摘要

**教程有 BUG，而且不止一个。** 其中 2 个是「车已经在重启循环里，教程却救不回来」级别：

| 编号 | 结论 | 级别 |
|---|---|---|
| **P0-1** | `docs/persistence.md` 的回滚指令**是错的**（还原了一个从未创建的 `hook.sh.bak`），照做**无法退出重启循环**；README 的回滚才是对的，两处自相矛盾 | 🔴 致命 |
| **P0-2** | 整个方案**没有任何自动熔断 / 死手开关**。注入后一旦开机链出问题，唯一出路是物理 USB 键盘 —— 而教程自己也承认「最坏后果是反复重启、只能靠键盘现场恢复」 | 🔴 致命 |
| **P0-3** | 注入方式 `sed -i '2i ...'` 无语法校验、无原子性、无 diff 复核；在 **busybox sed**（车机上是 busybox，不是 GNU sed）上没有验证过 | 🔴 高 |
| **P1-1** | `hook.sh` 自身**没有 `timeout` / `setsid`**，安全性完全依赖注入行末尾那个 `&`。任何人把调用改成前台（或从别的脚本调用）→ `TimeoutStartSec` → unit failed → `reboot-immediate` → **无限重启** | 🟠 高 |
| **P1-2** | `systemd-run` 没有 `--collect` / `systemctl reset-failed` → unit 一旦残留失败态，之后每次开机都报 `Unit already exists`，**永久失联且不会自愈** | 🟠 高 |
| **P1-3** | `serve.sh` 在**验证密钥能否登录之前**就 `mask --now sshd.socket` + `stop sshd.service`（拆掉厂商通道），且**未覆盖** `PermitRootLogin` / `StrictModes` / `UsePAM` → 出现「unit active、22 在监听、但就是登不上」 | 🟠 高 |
| **P1-4** | 4445 是一个**无认证 root shell**，永久常驻；「只放行本网段」不等于安全（车机热点口令是出厂默认）。且它靠 cgroup 存活，本身是竞态 | 🟠 高 |
| **P1-5** | 日志只在**启动时**轮转一次，`sshd -D -e` 运行期全量写 `/data`；长期有写满 `/data` 的风险（`/data` 写满会连带影响其它 guest） | 🟡 中 |
| **P2-1** | 主机密钥优先复用固件 `/run/sshkey`（`serve.sh:39`）——若该密钥是同型车共用，等于一把钥匙开所有车 | 🟡 中 |
| **P2-2** | `hook.sh:9-10` 在 `firewall-manager` 之前插 iptables 规则（`serve.sh` 才等待防火墙），4445 规则可能被防火墙清掉，「兜底」名不副实 | 🟡 中 |
| **P2-3** | `adb-setup.sh` 里 `<ANDROID_IP>` 是占位符，直接执行会**静默失败**（错误被 `&&` 吞掉），文档没说要先替换 | 🟡 低 |

**一句话**：脚本本身的正向路径（作者车上的路径）是通的；**所有失败路径都没有设计兜底**，而教程恰恰在失败路径上给了错误指引。这就是「有人能上、有人变砖」的结构性原因。

---

## 1. 证据边界（先把话说清楚）

- 仓库只有 1 个提交，**GitHub Issues 为空**，所以拿不到那位车主的日志，也无法断言他的具体死因。
- 本报告的做法是：**把「能导致无法启动」的机制全部枚举出来，逐个用模拟器复现**，再给出可判别的现象对照表和加固补丁。
- 模拟器是**行为模拟**（mock 了 systemd / sshd / iptables / busybox.suid），不是真车仿真。它能证明「逻辑上会怎么死」，不能证明「你那台车的死因一定是 A」。真凶定位请看 §3 的判别表。

---

## 2. 启动链的真相：为什么一个 `&` 决定生死

教程自己写对了关键约束（`docs/persistence.md`「为什么要 background」）：

```ini
# 厂商 unit 里
FailureAction=reboot-immediate
```

`reboot-immediate` 的触发条件**不只是退出码非 0**，还包括 **`TimeoutStartSec` 超时**。而教程的防线只有一条：注入行末尾的 `&`。

```
/data/lge/wlan/hook.sh >/dev/null 2>&1 &     ← 只挡住"退出码"，挡不住"卡住"
```

`hook.sh:4` 是这么起手的：

```sh
echo | /bin/busybox.suid su root -c '...'
```

`busybox su` 在**没有 tty** 的上下文里是否立即返回、是否要读 `/dev/tty` 要密码、不同 busybox 版本行为不一致 —— 这一行是整个方案的单点。它一旦阻塞，`wlan_startup.sh` 永不返回 → 90s 后 `TimeoutStartSec` → unit failed → `reboot-immediate` → 下一次开机同样的路径 → **无限重启**。

作者用 `&` 把这一行丢到后台，正好掩盖了这个风险；一旦有人（或某个固件的 busybox sed）把 `&` 弄丢，风险立刻变成现实。

---

## 3. 「车机无法启动」的三条可信路径 + 判别表

### 路径 A（最常见）：注入行没带 `&`，或 hook 卡住

- 现象：**插钥匙/上电后屏幕反复亮灭，仪表/主机循环重启**；Wi-Fi 热点偶尔出现又消失。
- 模拟器复现：`S1`（见 §4）—— 5 次开机全部 `vendor exit=timeout`，每次都触发 `reboot-immediate`。
- 判别：能不能连上车机热点？能连上但 22/4445 不通 → 更像 A/B；完全没热点 → 路径 A 的概率更高。

### 路径 B：厂商脚本被写坏（sed/busybox 差异、断电写坏、磁盘满）

- 现象：同上，重启循环；但 `wlan_startup.sh` 内容异常（空文件、半行、`&` 变成别的东西）。
- 为什么可能：`sed -i` 在 busybox 上的 `i` 命令语法与 GNU 不完全一致；教程没做 `sh -n` 校验，也没做 diff 复核。**注意：GNU sed 的 `i` 文本里 `&` 不会被替换（已实测）**，所以 `&` 本身不是问题，问题在**可移植性和写入原子性**。
- 判别：进控制台 `head -3 /lge/app_rw/wlan/wlan_startup.sh`、`sh -n` 一下就知道。

### 路径 C：能开机，但「像砖」——unit active、22 在听、就是登不上

- 现象：车机能用，但你怎么都连不上；反复重启/断电尝试，最后可能真的把系统搞进恢复模式。
- 原因：`serve.sh:47-50` 先 `mask --now sshd.socket` + `stop sshd.service`（**拆掉厂商通道**），然后才起自己的 sshd；而 `sshd` 启动参数里**没有覆盖** `PermitRootLogin` / `StrictModes` / `UsePAM`。若固件 `sshd_config` 是 `PermitRootLogin no`，或 `/data` 是 vfat 导致 `StrictModes` 校验失败，结果就是「服务活着、端口在听、密钥登不进」。
- 模拟器复现：`S3` —— `unit active`、`:22 YES`、`root 登录: deny`。
- 判别：`netstat` 有 22 但 `ssh -v` 显示 `Permission denied (publickey)` → 就是这类。

### 路径 D（结构性）：循环之后救不回来

- 教程的 `docs/persistence.md:210` 回滚是：

```sh
cp /data/lge/wlan/hook.sh.bak /data/lge/wlan/hook.sh     # 这个 .bak 从来没被创建过
```

  而且**根本没有删掉 `wlan_startup.sh` 里的注入行**。车主在重启循环里照着这一步做，等于什么都没做。
- README 的回滚是对的（还原 `wlan_startup.sh.bak`），**两份文档互相矛盾**——这本身就是最该修的一个 BUG。
- 模拟器复现：`S2` —— 按 `persistence.md` 回滚后仍然 5/5 次 `timeout`；改按 README 回滚后第 1 次开机就恢复。

### 判别速查

| 现象 | 最可能 | 现场验证 | 处置 |
|---|---|---|---|
| 反复重启，无热点 | A / B | 键盘进控制台看 `head -3` + `sh -n` | `rollback.sh`（见补丁） |
| 反复重启，热点在 | A | 同上 | 同上 |
| 不重启但连不上，22 在听 | C | `ssh -v` 看是否 `publickey denied` | 加 `-o PermitRootLogin=...`，或先回滚 |
| 一切都「正常」但重启后没有 22 | P1-2 | `systemctl status sshd-persistent` 是否 failed | `reset-failed` + `--collect` |

---

## 4. 模拟器：可复跑的验证

位置：`sim/`（在仓库副本目录下）。

```bash
bash sim/run_all.sh          # Windows 上可用 Git Bash；Linux/macOS 直接跑
```

做的事：把真实 `hook.sh` / `serve.sh` 的绝对路径重映射到沙箱，mock 掉 `systemctl`、`systemd-run`、`sshd`、`iptables`、`netstat`、`socat`、`busybox.suid`，用一个 supervisor 模拟 `wlanmgr.service` 的 `FailureAction=reboot-immediate` 与 `KillMode=control-group`（`TimeoutStartSec` 从 90s 压缩为 3s）。

**实际运行结果（原文摘录）**

```
S0 原版 + 正确的 &           → 开机成功；unit active；:22 YES；4445 存活
S1 原版 + 漏写 &             → boot#1..5 全部 timeout → 每轮 reboot-immediate → 无限重启
S2 按 persistence.md 回滚    → cp: cannot stat 'hook.sh.bak' → 仍 5/5 timeout（救不回来）
   改按 README 回滚          → 第 1 次开机恢复
S3 固件 PermitRootLogin no   → 开机成功、unit active、:22 在听，但 root 登录 deny
S4 22 被别的进程占住         → 服务反复失败；再次 systemd-run 直接 "Unit already exists" → 永久失联
S5 加固版 + 同样的故障       → 第 4 次开机触发熔断，自动原子还原厂商脚本，下轮干净启动
S6 加固版 + 正常环境         → 开机成功；4445 不再常驻
```

一个额外发现：**同一份脚本、同样的正确配置，S0 与 S6 两次运行里 4445 的存活状态不同**。这不是模拟器 bug —— 这正是真实系统里的**竞态**：`hook.sh` 被 `&` 丢到后台，而 `wlan_startup.sh` 一退出，systemd 就会按 `KillMode=control-group` 清掉同 cgroup 的残余进程。hook 里的 socat / su 是否被杀，取决于它们和「vendor 脚本退出」谁先谁后。这也解释了为什么**同一个教程在不同车上表现不一致**。

---

## 5. 加固补丁（`sim/patched/`）

### `hook.sh`（重写，核心是熔断）
- 全程 `su -c` 内执行，**不依赖调用方是否加 `&`**（内部全部 `&` + 立即返回）；
- **启动计数器 + 死手开关**：连续失败 N 次（默认 3）自动 `cp -a bak → mv -f` **原子还原**厂商脚本并解除布防，**无需键盘即可自愈**；
- `systemctl reset-failed` + `systemd-run --collect`，消灭 `already exists` 死锁；
- 4445 兜底默认**不启用**（`FALLBACK_SHELL` 才开），只在真的需要时手工开一次。

### `serve.sh`（重写，核心是「先验证，再拆桥」）
- `authorized_keys` 为空 → **直接拒绝，不碰厂商 sshd**；
- 先在 **2222** 起一个 canary 实例：起得来才继续，起不来就中止，**厂商 sshd 原封不动**；
- 显式覆盖 `PermitRootLogin=prohibit-password`、`PubkeyAuthentication=yes`、`PasswordAuthentication=no`、`StrictModes=no`、`UsePAM=no`；
- 成功 `exec sshd` 前把计数器清零（= 只有真的起来了才认为这一轮成功）。

### `deploy.sh`（新）
- 预检（root、文件、公钥、空间、语法）；
- 双份备份（`/data` + `/lge/app_rw` 同分区）+ sha256；
- **awk 生成 → `sh -n` 校验 → `mv` 原子替换**，任何一步失败原文件不动；
- 幂等；注入后复核第 2 行；`touch armed` 布防。

### `rollback.sh`（新）
- 三条路径：`/data` 备份 → 同分区备份 → `grep -v` 按模式删除注入行（**原子**）；
- 语法校验 + 停 unit + `unmask` 恢复厂商 sshd + 解除布防。

> 补丁已通过 `sh -n` 语法检查，并在模拟器 S5/S6 中验证：故障时能自愈，正常时能起。

---

## 6. 上车部署 Runbook（每一步都有 Gate）

> 前提：**只对自己的车**；车辆静止、驻车、电量充足；**先确认 USB 键盘能进 root 控制台**（做不到就不要开始——这一条教程说对了）。

### 阶段 0 · 预检（10 分钟，不动任何东西）
```sh
uname -r                                   # 期望 4.14.137-*
ls /lge/app_ro/network/firewall_rules.IPv4 # 存在 → ICAS3
cat /lge/app_rw/wlan/wlan_startup.sh       # 看它长什么样、第 1 行是不是 shebang
head -1 /lge/app_rw/wlan/wlan_startup.sh   # 顺便看有没有 CRLF：cat -A 出现 ^M 就要先处理
df -k /data /lge/app_rw                    # 余量 > 50MB
sed --version 2>/dev/null || busybox sed --help | head -3   # 确认是 busybox sed
```
**Gate 0**：键盘进 root 成功 + `wlan_startup.sh` 是普通 `sh` 脚本 + `/data` 有余量。否则停止。

### 阶段 1 · 只放文件，不动厂商脚本
```sh
mkdir -p /data/lge/wlan /data/lge/ssh
# 传 hook.sh / serve.sh / deploy.sh / rollback.sh 到 /data/lge/wlan/
chmod 755 /data/lge/wlan/*.sh
sh -n /data/lge/wlan/hook.sh && sh -n /data/lge/wlan/serve.sh
sh /data/lge/wlan/hook.sh; sleep 5; netstat -lnt | grep ':22 '   # armed 还没创建，应是"什么都不做"
```
**Gate 1**：两个脚本 `sh -n` 通过，且 hook 在**未布防**时不产生任何副作用。

### 阶段 2 · 先验证「密钥能登录」，再谈持久化
```sh
# 放公钥
cat > /data/lge/ssh/authorized_keys   # 粘贴笔电 id_ed25519.pub，Ctrl-D
chmod 600 /data/lge/ssh/authorized_keys

# 手工在 2222 起一个实例（不碰 22、不碰厂商 sshd）
PORT=2222 sh /data/lge/wlan/serve.sh &     # 或直接用补丁里的 canary 逻辑
ss -lnt | grep 2222
# 笔电： ssh -p 2222 -i ~/.ssh/id_ed25519 root@10.173.189.1 id
```
**Gate 2**：`ssh -p 2222 ... id` 返回 `uid=0`。**这一步不过，绝不进入阶段 3。**（教程原版跳过了这一步，直接拆 22 —— 这是 P1-3 的根因。）

### 阶段 3 · 注入 + 布防
```sh
sh /data/lge/wlan/deploy.sh
```
脚本会：备份 → awk 生成 → `sh -n` 校验 → 原子 `mv` → 复核第 2 行 → `touch armed`。
**Gate 3**：`head -3 /lge/app_rw/wlan/wlan_startup.sh` 第 2 行是注入行；`sh -n` 通过。

### 阶段 4 · 不重启先验证
```sh
sh /data/lge/wlan/hook.sh; sleep 5
systemctl is-active sshd-persistent.service
netstat -lnt | grep ':22 '
# 笔电： ssh -p 22 -i <KEY> root@<AGL_IP> id
```
**Gate 4**：22 端口上是**我们的** sshd，能登录。

### 阶段 5 · 冷启动验证（唯一会暴露问题的时刻）
```sh
sync; reboot
```
起来后立刻验证 22 + 登录。然后**再断电一次**（真冷启动，模拟车主日常）。
**Gate 5**：两次冷启动都能自动恢复。

### 阶段 6 · 收尾
- 关闭 4445（如果开过）：`pkill -f "TCP-LISTEN:4445"`，并从 hook 里去掉；
- 保留 `/data/lge/wlan_startup.sh.bak`（**别删**）；
- 记录：当前 `boot_count` 应被清零、`armed` 存在、`hook.log` 无 `CIRCUIT BREAKER`。

### 阶段 7（可选）· 卸载
```sh
sh /data/lge/wlan/rollback.sh && reboot
```

### 部署期间的三条铁律
1. **任何一步之后不确定，就回滚，不要「再试一次」。**
2. 每次改动前后都 `sync`；不要在低电量/OTA 进行中操作。
3. 车上别放「唯一副本」——备份要在 `/data` 和 `/lge/app_rw` 各一份（同分区备份才能同生共死）。

---

## 7. 应急恢复卡（打印/截图存手机）

> 症状：车机反复重启或连不上。

1. USB 键盘插车机 → `Alt+F3`（或 `Ctrl+Alt+F1`）→ 用户名 `root` → 密码直接回车。
2. 能进 shell 就执行：
   ```sh
   sh /data/lge/wlan/rollback.sh
   reboot
   ```
3. `rollback.sh` 不在（/data 被清）就手打：
   ```sh
   cp -a /lge/app_rw/wlan/wlan_startup.sh.orig /lge/app_rw/wlan/wlan_startup.sh
   sh -n /lge/app_rw/wlan/wlan_startup.sh && reboot
   ```
4. 连 `root` 都进不去 → 只能用厂商恢复流程（4S 店 / OTA 重刷），这也是为什么**阶段 0 必须先验证键盘**。

---

## 8. 边界与风险

- 本报告只做**代码审计与离线模拟**，没有接触任何真实车辆；上车操作请自行承担风险。
- 修改厂商脚本可能影响保修与合规；不同固件（尤其 Gen2 / ID.S 5.0）路径与 unit 名可能不同，**不要照抄**。
- 不建议在行驶中、OTA 过程中、低电量时操作。
- 仓库未包含固件/二进制/凭据，本报告也不涉及绕过任何安全机制；讨论的是**用户自己车辆的可维护性**与**失败路径的工程缺陷**。
