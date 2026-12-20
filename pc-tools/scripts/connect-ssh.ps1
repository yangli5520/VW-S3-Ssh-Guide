$ErrorActionPreference = 'Stop'

$scriptRoot = if ($env:TOOL_DIR) { Join-Path $env:TOOL_DIR "scripts" } elseif ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
Invoke-Expression ([System.IO.File]::ReadAllText((Join-Path $scriptRoot "common.ps1"), [System.Text.Encoding]::UTF8))

Write-Host "=== 大众 ID.4 一键连接临时 SSH ===" -ForegroundColor Cyan

$sshExe = Resolve-ToolPath -Name 'ssh'
if (-not $sshExe) {
    Write-Host "[错误] 未找到 ssh.exe！请在 Windows 设置 -> 可选功能中启用 OpenSSH 客户端，或安装 Git for Windows。" -ForegroundColor Red
    return
}

$gw = Get-CarGatewayInfo
if (-not (Confirm-CarHotspotOrExit -GatewayInfo $gw)) {
    return
}
$targetHost = $gw.Gateway

Write-Host "正在自动探测车机 ${targetHost} 临时 SSH 端口 (2222 / 22) ..."
$portInfo = Resolve-CarSshPort -HostName $targetHost -TimeoutMs 2500
if ($portInfo.Port -eq 0) {
    Write-Host "[未就绪] ${targetHost} 未检测到可用的临时 SSH 服务 (2222 / 22)！" -ForegroundColor Red
    if ($portInfo.Factory22Blocked) {
        Write-Host "[原因] 检测到 22 端口被原厂 sshd.socket 占用（会直接断开连接），且 2222 端口尚未开启。" -ForegroundColor Yellow
        Write-Host "请使用 v1.1+ 固件重新点击【一键开通临时 SSH】（会自动改用 2222 端口，不动原厂服务）。" -ForegroundColor Yellow
    } else {
        Write-Host "请确认："
        Write-Host "  1. 手机已连 ID4-S3-Tool 并点击【一键开通临时 SSH】且等待进度条走到 100%；"
        Write-Host "  2. 车机屏幕已打开车机热点，且笔记本已连入该热点。"
    }
    return
}
Write-Host "$($portInfo.Port) 端口临时 SSH 已就绪！($($portInfo.Banner))" -ForegroundColor Green

$keyPath = Join-Path $env:USERPROFILE ".ssh\id4_ed25519"
$sshArgs = @("-p", "$($portInfo.Port)", "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=NUL")

if (Test-Path $keyPath) {
    $mode = Read-Host "检测到本地私钥 id4_ed25519，是否用私钥连接? (1=免公钥直连[默认], 2=使用私钥)"
    if ($mode -eq '2') {
        $sshArgs += @("-i", $keyPath)
    } else {
        $sshArgs += @("-o", "PubkeyAuthentication=no")
        Write-Host "如果提示输入密码，直接按【回车】即可进入！" -ForegroundColor Yellow
    }
} else {
    $sshArgs += @("-o", "PubkeyAuthentication=no")
    Write-Host "如果提示输入密码，直接按【回车】即可进入！" -ForegroundColor Yellow
}

$sshArgs += "root@$targetHost"
& $sshExe @sshArgs
