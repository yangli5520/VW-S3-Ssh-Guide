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

$keyPath = Join-Path $env:USERPROFILE ".ssh\id4_ed25519"
$sshArgs = @("-p", "$($portInfo.Port)", "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=NUL")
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
echo "--- netstat ssh/adb ---"; netstat -lntp 2>/dev/null | grep -E ':22 |:2222 |:5555 ' || true
echo "--- systemctl ssh ---"; systemctl list-units '*ssh*' --all 2>/dev/null || true
echo "--- br0 neighbors ---"; ip neigh show dev br0 2>&1 || cat /proc/net/arp 2>&1 || true
echo "--- android 192.168.0.99 ---"
ping -c 1 -W 1 192.168.0.99 2>&1 || true
if command -v bash >/dev/null 2>&1; then
  bash -c 'exec 3<>/dev/tcp/192.168.0.99/5555 && echo TCP_5555_OPEN || echo TCP_5555_CLOSED' 2>/dev/null &
  _p=$!
  sleep 2
  kill "$_p" 2>/dev/null && echo "TCP_5555_TIMEOUT"
  wait "$_p" 2>/dev/null || true
fi
echo "--- tmp ssh log ---"; cat /tmp/id4_ssh/log 2>&1 || true
echo "===END_REPORT==="
exit 0 #
'@

$remoteCmdLf = $remoteCmd -replace "`r`n", "`n"
$sshArgs += @("root@$targetHost", "sh -s")

# Write raw UTF-8 (no BOM) LF-only bytes via ProcessStartInfo so PowerShell 5.1
# never injects a UTF-8 BOM or CRLF into sh -s stdin.
$argString = ($sshArgs | ForEach-Object {
    if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ }
}) -join ' '

$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $sshExe
$psi.Arguments = $argString
$psi.UseShellExecute = $false
$psi.RedirectStandardInput = $true
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
$psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8

$proc = New-Object System.Diagnostics.Process
$proc.StartInfo = $psi
# .NET 4.x under chcp 65001 emits a UTF-8 BOM on Process.StandardInput unless
# Console.InputEncoding has encoderShouldEmitUTF8Identifier = false.
$prevInputEnc = [Console]::InputEncoding
try {
    [Console]::InputEncoding = New-Object System.Text.UTF8Encoding($false)
    [void]$proc.Start()
} finally {
    [Console]::InputEncoding = $prevInputEnc
}

$outTask = $proc.StandardOutput.ReadToEndAsync()
$errTask = $proc.StandardError.ReadToEndAsync()

$payloadBytes = [System.Text.Encoding]::UTF8.GetBytes($remoteCmdLf + "`n")
$proc.StandardInput.BaseStream.Write($payloadBytes, 0, $payloadBytes.Length)
$proc.StandardInput.BaseStream.Flush()
$proc.StandardInput.BaseStream.Close()

$proc.WaitForExit()
$sshExit = $proc.ExitCode
$rawOut = $outTask.Result
$rawErr = $errTask.Result
$proc.Dispose()

if ($sshExit -ne 0 -or [string]::IsNullOrWhiteSpace($rawOut) -or ($rawOut -notmatch "===START_REPORT===")) {
    Write-Host "[错误] SSH 读取失败（退出码: $sshExit），未创建备份目录。" -ForegroundColor Red
    if ($rawErr) { Write-Host $rawErr -ForegroundColor DarkGray }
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
Write-Host ""
