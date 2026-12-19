cho off
chcp 65001 >nul
setlocal EnableDelayedExpansion
title ID.4 一键卸载持久化 SSH 并恢复原厂 (4-rollback-ssh)

echo ================================================================
echo   ID.4 一键卸载持久化 SSH 并恢复原厂 wlan_startup.sh
echo ================================================================
echo.

set "CAR_IP=10.173.189.1"
set "CAR_PORT=22"
set "KEY_PATH=%USERPROFILE%\.ssh\id4_ed25519"

set /p "INPUT_PORT=请输入当前 SSH 端口 [直接回车默认 22]: "
if not "%INPUT_PORT%"=="" set "CAR_PORT=%INPUT_PORT%"

set /p "MODE=登录方式：[1] 密钥登录（默认）  [2] 空密码临时 SSH : "
if "%MODE%"=="" set "MODE=1"

if "%MODE%"=="1" (
    set "SSH_AUTH=-i "%KEY_PATH%""
) else (
    set "SSH_AUTH=-o PubkeyAuthentication=no"
)

set "SSH_OPTS=-p %CAR_PORT% %SSH_AUTH% -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o ConnectTimeout=10"

echo.
echo [1/2] 正在车机执行回滚并校验语法...
ssh %SSH_OPTS% root@%CAR_IP% "if [ -x /data/lge/wlan/rollback.sh ]; then sh /data/lge/wlan/rollback.sh; else if [ -s /data/lge/wlan_startup.sh.bak ]; then cp -a /data/lge/wlan_startup.sh.bak /lge/app_rw/wlan/wlan_startup.sh; elif [ -s /lge/app_rw/wlan/wlan_startup.sh.orig ]; then cp -a /lge/app_rw/wlan/wlan_startup.sh.orig /lge/app_rw/wlan/wlan_startup.sh; elif [ -s /data/lge/ssh/wlan.installbak ]; then cp -a /data/lge/ssh/wlan.installbak /lge/app_rw/wlan/wlan_startup.sh; else grep -v 'lge/wlan/hook.sh' /lge/app_rw/wlan/wlan_startup.sh > /tmp/.w.new && mv -f /tmp/.w.new /lge/app_rw/wlan/wlan_startup.sh; fi; chmod 755 /lge/app_rw/wlan/wlan_startup.sh; rm -f /data/lge/wlan/armed /data/lge/wlan/boot_count; systemctl stop sshd-persistent.service 2>/dev/null; systemctl reset-failed sshd-persistent.service 2>/dev/null; systemctl unmask --runtime sshd.socket 2>/dev/null; systemctl start sshd.socket 2>/dev/null; fi; sh -n /lge/app_rw/wlan/wlan_startup.sh && echo RESTORE_SYNTAX_OK && head -n 5 /lge/app_rw/wlan/wlan_startup.sh"

if errorlevel 1 (
    echo [错误] 无法通过 SSH 执行回滚！如果车机已失联，请按说明手册使用 USB 键盘或 S3 工具棒进控制台现场还原。
    pause
    exit /b 1
)

echo.
set /p "DO_REBOOT=[2/2] 回滚语法校验已通过。是否现在重启车机以恢复原厂状态？(y/N): "
if /I "%DO_REBOOT%"=="y" (
    ssh %SSH_OPTS% root@%CAR_IP% "sync; reboot"
    echo 已发送重启指令，请等待车机重新开机（约 40~90 秒）。
) else (
    echo 已保留当前运行状态，建议稍后手动重启一次车机确认完全复原。
)

echo.
pause
