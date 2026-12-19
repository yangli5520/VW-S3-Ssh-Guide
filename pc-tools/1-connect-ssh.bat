cho off
chcp 65001 >nul
setlocal EnableDelayedExpansion
title ID.4 车机 SSH 连接工具 (1-connect-ssh)

echo ================================================================
echo   ID.4 车机 SSH 连接工具
echo   默认车机 IP：10.173.189.1（请确认笔记本已连上车机 Wi-Fi 热点）
echo ================================================================
echo.

where ssh >nul 2>nul
if errorlevel 1 (
    echo [错误] 未找到 Windows 自带的 ssh 命令。
    echo 请在 Windows「设置 -> 应用 -> 可选功能」中安装「OpenSSH 客户端」，或使用 PuTTY 连接。
    echo.
    pause
    exit /b 1
)

set "CAR_IP=10.173.189.1"
set "CAR_PORT=22"
set "KEY_PATH=%USERPROFILE%\.ssh\id4_ed25519"

echo [1/3] 检查本机网段与车机连通性...
ipconfig | findstr /C:"10.173.189." >nul
if errorlevel 1 (
    echo [提示] 未在 ipconfig 中检测到 10.173.189.x 网段！
    echo        请先将笔记本连接到车机热点（例如 My VW xxxx），不要连手机热点或家里 Wi-Fi。
    echo.
)

ping -n 1 -w 1500 %CAR_IP% >nul 2>nul
if errorlevel 1 (
    echo [警告] 当前无法 ping 通 %CAR_IP%！
    echo        常见原因：1^) 笔记本未连车机热点；2^) 车机热点未开；3^) 车机刚重启还没启动完成。
    set /p "CONT=仍要继续尝试连接吗？(y/N): "
    if /I not "!CONT!"=="y" (
        pause
        exit /b 1
    )
) else (
    echo [OK] 已能 ping 通车机 %CAR_IP%。
)

echo.
set /p "INPUT_PORT=请输入 SSH 端口 [直接回车默认 22，若用了 2222 备用端口则输入 2222]: "
if not "%INPUT_PORT%"=="" set "CAR_PORT=%INPUT_PORT%"

echo.
echo [2/3] 请选择登录方式：
echo   [1] 临时 SSH 免公钥空密码登录（默认，配合 S3 工具棒「一键开通临时 SSH」）
echo   [2] 密钥登录（配合持久化加固版，密钥：%KEY_PATH%）
set /p "MODE=请选择 [1/2，直接回车默认 1]: "
if "%MODE%"=="" set "MODE=1"

echo.
echo [3/3] 正在连接 root@%CAR_IP%:%CAR_PORT% ...
if "%MODE%"=="1" (
    echo 提示：如果提示 password: 请直接按一下【回车】（出厂 root 密码为空）。
    echo.
    ssh -p %CAR_PORT% -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o PubkeyAuthentication=no -o ConnectTimeout=8 root@%CAR_IP%
) else (
    if not exist "%KEY_PATH%" (
        echo [错误] 未找到私钥文件：%KEY_PATH%
        echo        请先运行 3-deploy-safe-ssh.bat 生成并部署密钥。
        pause
        exit /b 1
    )
    ssh -p %CAR_PORT% -i "%KEY_PATH%" -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o ConnectTimeout=8 root@%CAR_IP%
)

echo.
echo 会话已结束（退出码 %ERRORLEVEL%）。
pause
