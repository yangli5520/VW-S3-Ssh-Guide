$ErrorActionPreference = 'Stop'

$scriptRoot = if ($env:TOOL_DIR) { Join-Path $env:TOOL_DIR "scripts" } elseif ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
Invoke-Expression ([System.IO.File]::ReadAllText((Join-Path $scriptRoot "common.ps1"), [System.Text.Encoding]::UTF8))

Write-Host "=== 大众 ID.4 只读侦察与原厂文件备份 ===" -ForegroundColor Cyan
Write-Host "本脚本仅从车机读取状态并备份到本机，不会修改车机任何文件。" -ForegroundColor Green

$sshExe = Resolve-ToolPath -Name 'ssh'
if (-not $sshExe) {
    Write-Host "[错误] 未找到 ssh.exe！请在 Windows 设置 -> 可选功能中启用 OpenSSH 客户端，或安装 Git for Windows。" -ForegroundColor Red
    return
}

$toolDir = Get-Id4ToolDir
$gw = Get-CarGatewayInfo
if (-not (Confirm-CarHotspotOrExit -GatewayInfo $gw)) {
    return
}
$targetHost = $gw.Gateway

if (-not (Test-TcpPort -HostName $targetHost -Port 22 -TimeoutMs 2500)) {
    Write-Host "[错误] ${targetHost}:22 未连通，请先开通临时 SSH 并连上车机热点。" -ForegroundColor Red
    return
}

$keyPath = Join-Path $env:USERPROFILE ".ssh\id4_ed25519"
$sshArgs = @("-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=NUL")
if (Test-Path $keyPath) {
    $mode = Read-Host "检测到本地私钥 id4_ed25519: 1=免公钥直连[默认], 2=使用私钥"
    if ($mode -eq '2') {
        $sshArgs += @("-i", $keyPath)
    } else {
        $sshArgs += @("-o", "PubkeyAuthentication=no")
        Write-Host "如果提示输密码，直接按【回车】即可（只需按一次）..." -ForegroundColor Yellow
    }
} else {
    $sshArgs += @("-o", "PubkeyAuthentication=no")
    Write-Host "如果提示输密码，直接按【回车】即可（只需按一次）..." -ForegroundColor Yellow
}

$remoteCmd = @'
echo "===START_B64:wlan_startup.sh==="
[ -f /lge/app_rw/wlan/wlan_startup.sh ] && base64 /lge/app_rw/wlan/wlan_startup.sh 2>/dev/null || echo ""
echo "===END_B64==="
echo "===START_B64:wlanmgr.service==="
F=$(find /etc/systemd/system /lib/systemd/system /usr/lib/systemd/system -name 'wlanmgr.service' 2>/dev/null | head -n 1)
[ -n "$F" ] && [ -f "$F" ] && base64 "$F" 2>/dev/null || echo ""
echo "===END_B64==="
echo "===START_REPORT==="
echo "--- id ---"; id
echo "--- uname ---"; uname -a
echo "--- ip addr ---"; ip addr 2>&1
echo "--- ip route ---"; ip route 2>&1
echo "--- iptables INPUT ---"; /usr/sbin/iptables -L INPUT -n -v --line-numbers 2>&1 || /sbin/iptables -L INPUT -n -v --line-numbers 2>&1 || iptables -L INPUT -n -v --line-numbers 2>&1
echo "--- binaries ---"
for b in sshd ssh-keygen base64 openssl sha256sum md5sum adb nc; do
  P=$(command -v "$b" 2>/dev/null || true)
  [ -n "$P" ] || { [ -x "/usr/sbin/$b" ] && P="/usr/sbin/$b"; } || { [ -x "/sbin/$b" ] && P="/sbin/$b"; } || P="MISSING"
  echo "$b => $P"
done
echo "--- ls /lge/app_rw/wlan ---"; ls -la /lge/app_rw/wlan 2>&1
echo "--- ls /data/lge ---"; ls -la /data/lge /data/lge/wlan 2>&1
echo "--- android 192.168.0.99 ---"
ping -c 1 -W 1 192.168.0.99 2>&1 || true
if command -v nc >/dev/null 2>&1; then nc -z -w 1 192.168.0.99 5555 2>&1 && echo "TCP_5555_OPEN" || echo "TCP_5555_CLOSED"; fi
echo "--- tmp ssh log ---"; cat /tmp/id4_ssh/log 2>&1 || true
echo "===END_REPORT==="
'@

$remoteCmdLf = $remoteCmd -replace "`r`n", "`n"
$sshArgs += @("root@$targetHost", "sh -s")

# Pipe via stdin so PowerShell 5.1 never strips inner double quotes
$prevEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$rawLines = $remoteCmdLf | & $sshExe @sshArgs 2>&1
$sshExit = $LASTEXITCODE
$ErrorActionPreference = $prevEap

$rawOut = ($rawLines | ForEach-Object { $_.ToString() }) -join "`n"
if ($sshExit -ne 0 -or [string]::IsNullOrWhiteSpace($rawOut) -or ($rawOut -notmatch "===START_REPORT===")) {
    Write-Host "[错误] SSH 读取失败（退出码: $sshExit），未创建备份目录。" -ForegroundColor Red
    if ($rawOut) { Write-Host $rawOut -ForegroundColor DarkGray }
    return
}

$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$backupDir = Join-Path $toolDir ("backups\" + $stamp)
New-Item -ItemType Directory -Path $backupDir -Force | Out-Null

function Save-B64Section($text, $name, $outPath) {
    $pattern = "(?s)===START_B64:$([regex]::Escape($name))===\s*(.*?)\s*===END_B64==="
    $m = [regex]::Match($text, $pattern)
    if ($m.Success) {
        $b64 = ($m.Groups[1].Value -replace '\s+', '')
        if ($b64.Length -gt 0) {
            try {
                $bytes = [Convert]::FromBase64String($b64)
                [System.IO.File]::WriteAllBytes($outPath, $bytes)
                Write-Host "[已备份] $outPath ($($bytes.Length) 字节)" -ForegroundColor Green
                return
            } catch {
                Write-Host "[警告] $name Base64 解码失败：$($_.Exception.Message)" -ForegroundColor Red
                return
            }
        }
    }
    Write-Host "[未找到] 车机上不存在 $name，跳过。" -ForegroundColor Yellow
}

Save-B64Section $rawOut "wlan_startup.sh" (Join-Path $backupDir "wlan_startup.sh.orig")
Save-B64Section $rawOut "wlanmgr.service" (Join-Path $backupDir "wlanmgr.service")

$repMatch = [regex]::Match($rawOut, "(?s)===START_REPORT===\s*(.*?)\s*===END_REPORT===")
if ($repMatch.Success) {
    $repPath = Join-Path $backupDir "env-report.txt"
    [System.IO.File]::WriteAllText($repPath, $repMatch.Groups[1].Value, [System.Text.Encoding]::UTF8)
    Write-Host "[已保存] 环境侦察报告: $repPath" -ForegroundColor Green
}

Write-Host "`n备份目录：$backupDir" -ForegroundColor Cyan
