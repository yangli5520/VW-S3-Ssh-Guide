$ErrorActionPreference = 'Stop'

$scriptRoot = if ($env:TOOL_DIR) { Join-Path $env:TOOL_DIR "scripts" } elseif ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
Invoke-Expression ([System.IO.File]::ReadAllText((Join-Path $scriptRoot "common.ps1"), [System.Text.Encoding]::UTF8))

Write-Host "=== 生成/查看电脑端 Ed25519 SSH 密钥（可选安全加固用） ===" -ForegroundColor Cyan

$keygenExe = Resolve-ToolPath -Name 'ssh-keygen'
if (-not $keygenExe) {
    Write-Host "[错误] 未找到 ssh-keygen.exe！请在 Windows 设置 -> 可选功能中启用 OpenSSH 客户端，或安装 Git for Windows。" -ForegroundColor Red
    return
}

$sshDir = Join-Path $env:USERPROFILE ".ssh"
if (-not (Test-Path $sshDir)) {
    New-Item -ItemType Directory -Path $sshDir -Force | Out-Null
}

$keyPath = Join-Path $sshDir "id4_ed25519"
$pubPath = "$keyPath.pub"

if (-not (Test-Path $keyPath)) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $keygenExe
    $psi.Arguments = "-t ed25519 -C id4-mycar -f `"$keyPath`" -N `"`""
    $psi.UseShellExecute = $false
    $proc = [System.Diagnostics.Process]::Start($psi)
    $proc.WaitForExit()
    if ($proc.ExitCode -ne 0) {
        Write-Host "[错误] ssh-keygen 生成失败（退出码: $($proc.ExitCode)）。" -ForegroundColor Red
        return
    }
    Write-Host "[完成] 已生成新的密钥对。" -ForegroundColor Green
} else {
    Write-Host "[提示] 检测到已有密钥，直接读取公钥：$pubPath" -ForegroundColor Yellow
}

$pubContent = (Get-Content -Path $pubPath -Raw).Trim()
Write-Host "`n你的公钥内容如下（已自动复制到剪贴板）：" -ForegroundColor Cyan
Write-Host $pubContent -ForegroundColor Green
Set-Clipboard -Value $pubContent
Write-Host "`n提示：用电脑连上 ID4-S3-Tool WiFi 打开 http://192.168.4.1 -> 【救砖与设置】粘贴保存即可用于临时 SSH 公钥认证。"
