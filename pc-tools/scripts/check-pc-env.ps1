$ErrorActionPreference = 'Stop'

$scriptRoot = if ($env:TOOL_DIR) { Join-Path $env:TOOL_DIR "scripts" } elseif ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
Invoke-Expression ([System.IO.File]::ReadAllText((Join-Path $scriptRoot "common.ps1"), [System.Text.Encoding]::UTF8))

Write-Host "=== 大众 ID.4 上车前电脑环境一键自检 ===" -ForegroundColor Cyan
Write-Host ""

$hasError = $false

# 1. SSH & ssh-keygen
Write-Host "[1/4] 检查 SSH 客户端 (ssh / ssh-keygen)" -ForegroundColor White
$sshExe = Resolve-ToolPath -Name 'ssh'
$sshInPath = [bool](Get-Command ssh -ErrorAction SilentlyContinue)
if ($sshExe) {
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $sshVer = ((& $sshExe -V 2>&1) | ForEach-Object { $_.ToString() }) -join ' '
    $ErrorActionPreference = $prevEap
    $pathNote = if ($sshInPath) { "（已在 PATH 中）" } else { "（不在 PATH 中，脚本已自动兜底绝对路径）" }
    Write-Host "  [正常] ssh: $sshExe $pathNote" -ForegroundColor Green
    if ($sshVer) { Write-Host "         版本: $sshVer" -ForegroundColor DarkGray }
} else {
    Write-Host "  [缺失] 未找到 ssh.exe！请在 Windows 设置 -> 可选功能中安装 OpenSSH 客户端，或安装 Git for Windows。" -ForegroundColor Red
    $hasError = $true
}

$keygenExe = Resolve-ToolPath -Name 'ssh-keygen'
$keygenInPath = [bool](Get-Command ssh-keygen -ErrorAction SilentlyContinue)
if ($keygenExe) {
    $kgNote = if ($keygenInPath) { "（已在 PATH 中）" } else { "（不在 PATH 中，脚本已自动兜底绝对路径）" }
    Write-Host "  [正常] ssh-keygen: $keygenExe $kgNote" -ForegroundColor Green
} else {
    Write-Host "  [缺失] 未找到 ssh-keygen.exe（仅 4-gen-ssh-key.bat 需要）。" -ForegroundColor Yellow
}

# 2. ADB (optional, for APK sideloading)
Write-Host ""
Write-Host "[2/4] 检查 ADB 工具 (仅安装 APK 时需要)" -ForegroundColor White
$adbExe = Resolve-ToolPath -Name 'adb'
if ($adbExe) {
    $adbInPath = [bool](Get-Command adb -ErrorAction SilentlyContinue)
    $adbNote = if ($adbInPath) { "（已在 PATH 中）" } else { "（不在 PATH 中，脚本会提示绝对路径）" }
    Write-Host "  [正常] adb: $adbExe $adbNote" -ForegroundColor Green
} else {
    Write-Host "  [可选未安装] 未找到 adb.exe（不影响 SSH 连接与原厂备份）。" -ForegroundColor Yellow
    Write-Host "               如需安装车机 APK，可在有外网时运行 3-adb-tunnel.bat 一键自动下载，或手动解压至 pc-tools\platform-tools\。" -ForegroundColor DarkGray
}

# 3. ESP32-S3 USB state (generic VID_303A check, no hardcoded COM port)
Write-Host ""
Write-Host "[3/4] 检查 ESP32-S3 板卡 USB 状态" -ForegroundColor White
try {
    $espDevs = @(Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue |
        Where-Object { $_.DeviceID -match 'VID_303A' })
    $hidDevs = @($espDevs | Where-Object { $_.DeviceID -match '^HID\\' -or $_.Name -match 'HID|Keyboard|键盘|输入设备' })
    $romDevs = @($espDevs | Where-Object { $_.Name -match 'COM\d+|JTAG|Serial|串行' })
    if ($hidDevs.Count -gt 0) {
        $names = ($hidDevs.Name | Select-Object -Unique) -join ', '
        Write-Host "  [正常] 已检测到 ESP32-S3 USB HID 键盘设备: $names" -ForegroundColor Green
        Write-Host "         可将电脑输入法切至英文(EN)打开记事本，配合手机网页【虚拟键盘】做打字自测。" -ForegroundColor DarkGray
    } elseif ($romDevs.Count -gt 0) {
        $names = ($romDevs.Name | Select-Object -Unique) -join ', '
        Write-Host "  [注意] 检测到板卡处于 ROM 下载/串口模式: $names" -ForegroundColor Yellow
        Write-Host "         若已完成烧录，请点按一下板载 RST 键（或重插 OTG 线）以退出下载模式并启动固件。" -ForegroundColor Yellow
    } elseif ($espDevs.Count -gt 0) {
        $names = ($espDevs.Name | Select-Object -Unique) -join ', '
        Write-Host "  [正常] 已检测到 ESP32-S3 USB 设备: $names" -ForegroundColor Green
    } else {
        Write-Host "  [未插电脑] 未检测到 ESP32-S3（VID_303A）。" -ForegroundColor DarkGray
        Write-Host "             若已拔下准备上车属正常；如已插入电脑，请确认插在原生 USB-OTG 口并使用数据线。" -ForegroundColor DarkGray
    }
} catch {
    Write-Host "  [提示] 无法查询 USB 设备列表：$($_.Exception.Message)" -ForegroundColor Yellow
}

# 4. Car hotspot & SSH port (2222 / 22)
Write-Host ""
Write-Host "[4/4] 检查车机热点网段与临时 SSH 端口 (2222 / 22)" -ForegroundColor White
$gw = Get-CarGatewayInfo
if ($gw.Found) {
    Write-Host "  [已连热点] 本机 IP: $($gw.IpList) -> 车机网关: $($gw.Gateway)" -ForegroundColor Green
    $portInfo = Resolve-CarSshPort -HostName $gw.Gateway -TimeoutMs 1500
    if ($portInfo.Port -gt 0) {
        Write-Host "  [正常] $($gw.Gateway):$($portInfo.Port) 临时 SSH 已就绪 ($($portInfo.Banner))，可直接运行 1-connect-ssh.bat！" -ForegroundColor Green
    } elseif ($portInfo.Factory22Blocked) {
        Write-Host "  [注意] 检测到 22 端口被原厂 sshd.socket 占用，且 2222 端口尚未开启，请用 v1.1+ 固件执行一键开通临时 SSH。" -ForegroundColor Yellow
    } else {
        Write-Host "  [未就绪] 已连车机热点，但 $($gw.Gateway) 的 2222/22 临时 SSH 尚未开启（请先用 S3 板卡执行一键开通临时 SSH）。" -ForegroundColor Yellow
    }
} else {
    Write-Host "  [未连车机热点] 当前未检测到 10.173.x.x 网段（在家自测属正常；上车后请连 My VW xxxx 热点）。" -ForegroundColor DarkGray
}

Write-Host ""
if ($hasError) {
    Write-Host "=== 自检结束：存在必须处理的缺失项，请按上方红色提示操作 ===" -ForegroundColor Red
} else {
    Write-Host "=== 自检结束：电脑端 SSH 基础环境已就绪 ===" -ForegroundColor Green
}
