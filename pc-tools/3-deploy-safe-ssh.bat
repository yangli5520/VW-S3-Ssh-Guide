cho off
chcp 65001 >nul
setlocal EnableDelayedExpansion
title ID.4 安全加固版持久化 SSH 部署 (3-deploy-safe-ssh)

echo ================================================================
echo   ID.4 安全加固版持久化 SSH 部署工具（进阶可选！）
echo   特性：
echo     1) 先在 2222 端口做密钥预检，确认能登录才碰 22 端口
echo     2) 双份备份 wlan_startup.sh + awk 原子替换 + sh -n 语法校验
echo     3) 内置「连续 3 次启动失败自动熔断还原」防无限重启死手开关
echo ================================================================
echo.
echo [安全提示] 如果你只是临时进车机查看或备份，完全【不需要】运行本脚本！
echo            只有确定需要「车机重启后免键盘自动开 SSH」时才继续。
echo.
set /p "CONFIRM=确认已做完 2-backup-inspect.bat 且确认 USB/S3 键盘能进 root？(y/N): "
if /I not "%CONFIRM%"=="y" (
    echo 已取消。
    pause
    exit /b 0
)

set "CAR_IP=10.173.189.1"
set "CUR_PORT=22"
set "KEY_PATH=%USERPROFILE%\.ssh\id4_ed25519"
set "SCRIPT_DIR=%~dp0..\scripts"

if not exist "%SCRIPT_DIR%\hook.sh" (
    echo [错误] 找不到加固脚本目录：%SCRIPT_DIR%
    pause
    exit /b 1
)

if not exist "%KEY_PATH%" (
    echo [步骤 0] 未检测到本机专用密钥，正在生成 %KEY_PATH% ...
    if not exist "%USERPROFILE%\.ssh" mkdir "%USERPROFILE%\.ssh"
    ssh-keygen -t ed25519 -C "id4-car" -f "%KEY_PATH%" -N ""
    if errorlevel 1 (
        echo [错误] 生成 SSH 密钥失败。
        pause
        exit /b 1
    )
)
echo [OK] 本机私钥就绪：%KEY_PATH%
echo.

set /p "INPUT_PORT=请输入当前临时 SSH 端口 [直接回车默认 22]: "
if not "%INPUT_PORT%"=="" set "CUR_PORT=%INPUT_PORT%"

set "SSH_TMP=-p %CUR_PORT% -o PubkeyAuthentication=no -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o ConnectTimeout=10"
set "SCP_TMP=-P %CUR_PORT% -o PubkeyAuthentication=no -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL"
set "SSH_KEY=-o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o ConnectTimeout=10 -i "%KEY_PATH%""

echo [Gate 1] 创建目录并上传加固脚本（暂不改动 wlan_startup.sh）...
echo 提示：若多次提示 password:，每次直接按【回车】。
ssh %SSH_TMP% root@%CAR_IP% "mkdir -p /data/lge/wlan /data/lge/ssh && chmod 700 /data/lge/ssh"
if errorlevel 1 goto :FAIL

scp %SCP_TMP% "%SCRIPT_DIR%\hook.sh" "%SCRIPT_DIR%\serve.sh" "%SCRIPT_DIR%\deploy.sh" "%SCRIPT_DIR%\rollback.sh" "%SCRIPT_DIR%\adb-setup.sh" root@%CAR_IP%:/data/lge/wlan/
if errorlevel 1 goto :FAIL

scp %SCP_TMP% "%KEY_PATH%.pub" root@%CAR_IP%:/data/lge/ssh/id4_new.pub
if errorlevel 1 goto :FAIL

ssh %SSH_TMP% root@%CAR_IP% "chmod 755 /data/lge/wlan/*.sh && cat /data/lge/ssh/id4_new.pub >> /data/lge/ssh/authorized_keys && sort -u /data/lge/ssh/authorized_keys -o /data/lge/ssh/authorized_keys 2>/dev/null || true; rm -f /data/lge/ssh/id4_new.pub; chmod 600 /data/lge/ssh/authorized_keys; sh -n /data/lge/wlan/hook.sh && sh -n /data/lge/wlan/serve.sh && sh -n /data/lge/wlan/deploy.sh && sh -n /data/lge/wlan/rollback.sh && echo SYNTAX_OK"
if errorlevel 1 goto :FAIL

echo.
echo [Gate 2] 正在 2222 端口做密钥预检（此时原厂 22 端口完全不动！）...
ssh %SSH_TMP% root@%CAR_IP% "PORT=2222 nohup sh /data/lge/wlan/serve.sh >/dev/null 2>&1 & sleep 4; netstat -lnt | grep ':2222 '"
echo 正在尝试用你的私钥连接 2222 端口验证 id...
ssh -p 2222 %SSH_KEY% root@%CAR_IP% "id"
if errorlevel 1 (
    echo.
    echo [Gate 2 未通过！] 2222 端口密钥登录失败！
    echo 未修改 wlan_startup.sh，车机依然完全安全。
    echo 请查看车机 /data/lge/ssh/boot-hook.log 排查后再重试。
    ssh %SSH_TMP% root@%CAR_IP% "cat /data/lge/ssh/boot-hook.log 2>/dev/null | tail -n 30; pkill -f 'sshd.*-p 2222' 2>/dev/null || true"
    pause
    exit /b 1
)
echo [Gate 2 通过！] 密钥登录 2222 端口成功！正在关闭临时 2222 实例...
ssh %SSH_TMP% root@%CAR_IP% "pkill -f 'sshd.*-p 2222' 2>/dev/null || true"

echo.
set /p "GO_DEPLOY=[Gate 3] 即将备份并原子写入 wlan_startup.sh 第 2 行并布防熔断，确认继续吗？(y/N): "
if /I not "%GO_DEPLOY%"=="y" (
    echo 已停止在 Gate 3 之前，厂商启动脚本未被修改。
    pause
    exit /b 0
)

ssh %SSH_TMP% root@%CAR_IP% "sh /data/lge/wlan/deploy.sh"
if errorlevel 1 goto :FAIL

echo.
echo [Gate 4] 正在不重启先试拉起一次 hook.sh（等待 6 秒）...
ssh %SSH_TMP% root@%CAR_IP% "sh /data/lge/wlan/hook.sh; sleep 6; systemctl is-active sshd-persistent.service; netstat -lnt | grep ':22 '"
echo 正在验证 22 端口密钥登录...
ssh -p 22 %SSH_KEY% root@%CAR_IP% "id && echo GATE4_OK"
if errorlevel 1 (
    echo.
    echo [警告] Gate 4 密钥登录 22 端口未通过！为安全起见，请立刻运行 4-rollback-ssh.bat 回滚！
    pause
    exit /b 1
)

echo.
echo ================================================================
echo   [Gate 4 全部通过！] 持久化 SSH 已在 22 端口就绪并验证密钥可登！
echo   下一步（Gate 5 冷启动验证）：
echo     1) 执行 sync ^&^& reboot 重启车机；
echo     2) 车机开机后（约 60 秒）重新连上车机热点；
echo     3) 运行 1-connect-ssh.bat 选 [2] 密钥登录，确认仍能进入 root。
echo   注意：千万不要删除 /data/lge/wlan_startup.sh.bak 备份！
echo ================================================================
pause
exit /b 0

:FAIL
echo.
echo [失败] 部署中途出错，请查看上方提示。如不确定是否已改动 wlan_startup.sh，请立即运行 4-rollback-ssh.bat 回滚！
pause
exit /b 1
