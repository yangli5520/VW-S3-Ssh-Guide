$ErrorActionPreference = 'Stop'

$scriptRoot = if ($env:TOOL_DIR) { Join-Path $env:TOOL_DIR "scripts" } elseif ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
Invoke-Expression ([System.IO.File]::ReadAllText((Join-Path $scriptRoot "common.ps1"), [System.Text.Encoding]::UTF8))

Write-Host "=== 大众 ID.4 SSH 加密隧道 -> ADB 安装 APK ===" -ForegroundColor Cyan
Write-Host "此方式无需在车机热点暴露 5555 端口，全部流量走 SSH 加密隧道。" -ForegroundColor Green

$sshExe = Resolve-ToolPath -Name 'ssh'
if (-not $sshExe) {
    Write-Host "[错误] 未找到 ssh.exe！请在 Windows 设置 -> 可选功能中启用 OpenSSH 客户端，或安装 Git for Windows。" -ForegroundColor Red
    return
}

$adbExe = Resolve-ToolPath -Name 'adb'
$adbInPath = [bool](Get-Command adb -ErrorAction SilentlyContinue)
if (-not $adbExe) {
    Write-Host "[提示] 本机未检测到 adb.exe（Android Platform-Tools，仅安装 APK 时需要）。" -ForegroundColor Yellow
    $dlAns = Read-Host "是否现在从 Google 官方一键下载并解压到 pc-tools\platform-tools\? (有外网选 Y，车内无外网选 n) [Y/n]"
    if ([string]::IsNullOrWhiteSpace($dlAns) -or $dlAns -in @('y', 'Y')) {
        $adbExe = Install-AndroidPlatformTools
        $adbInPath = $false
    } else {
        Write-Host "已跳过下载。后续如需安装 APK，可重新运行本脚本选择 Y 或手动解压至 pc-tools\platform-tools\。" -ForegroundColor DarkGray
    }
} elseif (-not $adbInPath) {
    Write-Host "[提示] 已自动检测到 adb：$adbExe（不在 PATH 中，下文已给出带完整路径的命令）。" -ForegroundColor Green
}

$gw = Get-CarGatewayInfo
if (-not (Confirm-CarHotspotOrExit -GatewayInfo $gw)) {
    return
}

if (Test-TcpPort -HostName "127.0.0.1" -Port 5555 -TimeoutMs 300) {
    Write-Host "[错误] 本机 127.0.0.1:5555 端口已被占用（可能已有一个隧道或本地模拟器正在运行）。" -ForegroundColor Red
    return
}

$targetHost = $gw.Gateway
$portInfo = Resolve-CarSshPort -HostName $targetHost -TimeoutMs 2500
if ($portInfo.Port -eq 0) {
    if ($portInfo.Factory22Blocked) {
        Write-Host "[错误] 检测到 ${targetHost}:22 被原厂 sshd.socket 占用，且 2222 端口尚未开启。请先用 v1.1+ 固件开通临时 SSH。" -ForegroundColor Red
    } else {
        Write-Host "[错误] ${targetHost} 的临时 SSH (2222 / 22) 未连通，请先开通临时 SSH 并连上车机热点。" -ForegroundColor Red
    }
    return
}
Write-Host "已自动锁定临时 SSH 端口：$($portInfo.Port) ($($portInfo.Banner))" -ForegroundColor Green
Write-Host "[提示] 原厂 3001 系统默认关闭 192.168.0.99:5555，需先在车机安卓侧开启 ADB 调试后方可连接。" -ForegroundColor Yellow

$androidIp = Read-Host "请输入车机内部安卓子系统 IP（直接回车默认 192.168.0.99）"
if ([string]::IsNullOrWhiteSpace($androidIp)) { $androidIp = "192.168.0.99" }

$keyPath = Join-Path $env:USERPROFILE ".ssh\id4_ed25519"
$sshArgs = @("-p", "$($portInfo.Port)", "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=NUL", "-N", "-L", "5555:${androidIp}:5555")
if (Test-Path $keyPath) {
    $mode = Read-Host "检测到本地私钥 id4_ed25519: 1=免公钥直连[默认], 2=使用私钥"
    if ($mode -eq '2') { $sshArgs += @("-i", $keyPath) } else { $sshArgs += @("-o", "PubkeyAuthentication=no") }
} else {
    $sshArgs += @("-o", "PubkeyAuthentication=no")
}
$sshArgs += "root@$targetHost"

Write-Host ""
Write-Host "如果提示输密码，请直接按【回车】！" -ForegroundColor Yellow
Write-Host "按回车后窗口看似停住不动，即代表隧道已建立，请【保持本窗口不要关闭】！" -ForegroundColor Cyan
Write-Host "请另开一个 PowerShell 窗口执行以下命令：" -ForegroundColor White
if ($adbExe -and -not $adbInPath) {
    Write-Host ('  & "' + $adbExe + '" connect 127.0.0.1:5555') -ForegroundColor Green
    Write-Host ('  & "' + $adbExe + '" devices') -ForegroundColor Green
    Write-Host ('  & "' + $adbExe + '" install -r "C:\你的路径\安装包.apk"') -ForegroundColor Green
} else {
    Write-Host "  adb connect 127.0.0.1:5555" -ForegroundColor Green
    Write-Host "  adb devices" -ForegroundColor Green
    Write-Host '  adb install -r "C:\你的路径\安装包.apk"' -ForegroundColor Green
}
Write-Host ""

& $sshExe @sshArgs
