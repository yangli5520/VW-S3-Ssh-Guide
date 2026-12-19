cho off
chcp 65001 >nul
setlocal EnableDelayedExpansion
title ID.4 车机只读体检与关键文件备份 (2-backup-inspect)

echo ================================================================
echo   ID.4 车机只读体检与关键文件备份（绝不修改车机任何文件！）
echo ================================================================
echo.

where ssh >nul 2>nul
if errorlevel 1 (
    echo [错误] 未找到 Windows 自带 ssh 命令，请先安装「OpenSSH 客户端」。
    pause
    exit /b 1
)

set "CAR_IP=10.173.189.1"
set "CAR_PORT=22"
set "KEY_PATH=%USERPROFILE%\.ssh\id4_ed25519"

set /p "INPUT_PORT=请输入 SSH 端口 [直接回车默认 22]: "
if not "%INPUT_PORT%"=="" set "CAR_PORT=%INPUT_PORT%"

set /p "MODE=登录方式：[1] 空密码临时 SSH（默认）  [2] 密钥登录 : "
if "%MODE%"=="" set "MODE=1"

set "SSH_AUTH=-o PubkeyAuthentication=no"
if "%MODE%"=="2" (
    if not exist "%KEY_PATH%" (
        echo [错误] 未找到私钥：%KEY_PATH%
        pause
        exit /b 1
    )
    set "SSH_AUTH=-i "%KEY_PATH%""
)

set "SSH_OPTS=-p %CAR_PORT% %SSH_AUTH% -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o ConnectTimeout=10"

for /f %%i in ('powershell -NoProfile -Command "Get-Date -Format yyyyMMdd-HHmmss"') do set "TS=%%i"
set "BAK_DIR=%~dp0backups\%TS%"
mkdir "%BAK_DIR%" >nul 2>nul

echo.
echo [1/3] 正在只读采集车机信息到：
echo       %BAK_DIR%
echo       （若提示输入密码，直接按【回车】即可）
echo.

ssh %SSH_OPTS% root@%CAR_IP% "echo '=== ID ==='; id; echo '=== UNAME ==='; uname -a; echo '=== ICAS3 CHECK ==='; ls -la /lge/app_ro/network/firewall_rules.IPv4 2>&1; echo '=== DISK ==='; df -h /data /lge/app_rw 2>&1; echo '=== PORTS ==='; netstat -lnt 2>&1; echo '=== UNITS ==='; systemctl is-active sshd.socket sshd.service wlanmgr.service firewall-manager.service 2>&1; echo '=== WLAN_STARTUP HEAD ==='; head -n 10 /lge/app_rw/wlan/wlan_startup.sh 2>&1; echo '=== EXISTING BACKUPS ==='; ls -la /data/lge/ /lge/app_rw/wlan/ 2>&1; echo '=== HOOK LOG ==='; tail -n 30 /data/lge/wlan/hook.log /data/lge/ssh/boot-hook.log 2>&1" > "%BAK_DIR%\inspect-report.txt" 2>&1

if errorlevel 1 (
    echo [错误] 采集失败！请检查车机热点连接、端口（22 或 2222）和 SSH 是否已就绪。
    echo 详细输出已保存至：%BAK_DIR%\inspect-report.txt
    type "%BAK_DIR%\inspect-report.txt"
    pause
    exit /b 1
)

echo [2/3] 正在备份原厂启动脚本 wlan_startup.sh 到电脑...
ssh %SSH_OPTS% root@%CAR_IP% "cat /lge/app_rw/wlan/wlan_startup.sh" > "%BAK_DIR%\wlan_startup.sh"

echo [3/3] 正在备份当前防火墙规则 iptables-save 到电脑...
ssh %SSH_OPTS% root@%CAR_IP% "/usr/sbin/iptables-save 2>/dev/null || iptables-save 2>/dev/null" > "%BAK_DIR%\iptables.rules"

echo.
echo ================================================================
echo   [完成] 只读体检与备份成功！车机未被做任何修改。
echo   备份目录：%BAK_DIR%
echo   - inspect-report.txt （系统信息、磁盘空间、端口、服务状态）
echo   - wlan_startup.sh    （原厂关键启动脚本电脑副本，请妥善保管）
echo   - iptables.rules     （当前防火墙规则快照）
echo ================================================================
echo.
echo --- 关键摘要预览 ---
type "%BAK_DIR%\inspect-report.txt" | more
echo.
pause
