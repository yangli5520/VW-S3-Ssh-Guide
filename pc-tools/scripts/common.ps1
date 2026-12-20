# Shared portable helpers for ID.4 S3 PC tools (Windows PowerShell 5.1+ compatible)

function Get-Id4ToolDir {
    if ($env:TOOL_DIR -and $env:TOOL_DIR.Trim() -ne '') {
        return $env:TOOL_DIR.TrimEnd('\', '/')
    }
    if ($PSScriptRoot -and $PSScriptRoot.Trim() -ne '') {
        return (Split-Path -Parent $PSScriptRoot)
    }
    return (Get-Location).Path
}

function Resolve-ToolPath {
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('ssh', 'ssh-keygen', 'adb')]
        [string]$Name
    )

    $cmd = Get-Command $Name -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source -and (Test-Path -LiteralPath $cmd.Source -PathType Leaf)) {
        return $cmd.Source
    }

    $candidates = @()
    if ($Name -eq 'ssh' -or $Name -eq 'ssh-keygen') {
        $exe = "$Name.exe"
        if ($env:SystemRoot) {
            $candidates += (Join-Path $env:SystemRoot "System32\OpenSSH\$exe")
            $candidates += (Join-Path $env:SystemRoot "Sysnative\OpenSSH\$exe")
        }
        if ($env:ProgramFiles) {
            $candidates += (Join-Path $env:ProgramFiles "Git\usr\bin\$exe")
        }
        if (${env:ProgramFiles(x86)}) {
            $candidates += (Join-Path ${env:ProgramFiles(x86)} "Git\usr\bin\$exe")
        }
        if ($env:LOCALAPPDATA) {
            $candidates += (Join-Path $env:LOCALAPPDATA "Programs\Git\usr\bin\$exe")
        }
    } elseif ($Name -eq 'adb') {
        $toolDir = Get-Id4ToolDir
        $candidates += (Join-Path $toolDir "platform-tools\adb.exe")
        $candidates += "C:\platform-tools\adb.exe"
        if ($env:LOCALAPPDATA) {
            $candidates += (Join-Path $env:LOCALAPPDATA "Android\Sdk\platform-tools\adb.exe")
        }
    }

    foreach ($p in $candidates) {
        if ($p -and (Test-Path -LiteralPath $p -PathType Leaf)) {
            return $p
        }
    }
    return $null
}

function Get-CarGatewayInfo {
    $result = @{
        Found   = $false
        IpList  = ""
        Gateway = "10.173.189.1"
    }
    try {
        $carNet = Get-NetIPConfiguration -ErrorAction SilentlyContinue |
            Where-Object { $_.IPv4Address -and ($_.IPv4Address.IPAddress -like "10.173.*") } |
            Select-Object -First 1
        if ($carNet) {
            $result.Found = $true
            $result.IpList = (($carNet.IPv4Address.IPAddress) -join ', ')
            if ($carNet.IPv4DefaultGateway -and $carNet.IPv4DefaultGateway.NextHop) {
                $result.Gateway = $carNet.IPv4DefaultGateway.NextHop
            }
        }
    } catch {
        # Fallback silently to default gateway 10.173.189.1
    }
    return $result
}

function Test-TcpPort {
    param(
        [Parameter(Mandatory = $true)][string]$HostName,
        [Parameter(Mandatory = $true)][int]$Port,
        [int]$TimeoutMs = 2000
    )

    $tcp = $null
    try {
        $tcp = New-Object System.Net.Sockets.TcpClient
        $ar = $tcp.BeginConnect($HostName, $Port, $null, $null)
        if (-not $ar.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) {
            return $false
        }
        $tcp.EndConnect($ar)
        return $tcp.Connected
    } catch {
        return $false
    } finally {
        if ($tcp) { $tcp.Close() }
    }
}

function Test-SshBanner {
    param(
        [Parameter(Mandatory = $true)][string]$HostName,
        [Parameter(Mandatory = $true)][int]$Port,
        [int]$TimeoutMs = 2000
    )

    $result = @{
        TcpOpen  = $false
        SshReady = $false
        Banner   = ""
    }
    $tcp = $null
    $stream = $null
    try {
        $tcp = New-Object System.Net.Sockets.TcpClient
        $ar = $tcp.BeginConnect($HostName, $Port, $null, $null)
        if (-not $ar.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) {
            return $result
        }
        $tcp.EndConnect($ar)
        if (-not $tcp.Connected) {
            return $result
        }
        $result.TcpOpen = $true

        $stream = $tcp.GetStream()
        $stream.ReadTimeout = $TimeoutMs
        $buf = New-Object byte[] 64
        $read = $stream.Read($buf, 0, $buf.Length)
        if ($read -gt 0) {
            $raw = [System.Text.Encoding]::ASCII.GetString($buf, 0, $read)
            $line = (($raw -split "[\r\n]+")[0]).Trim()
            $result.Banner = $line
            if ($line.StartsWith("SSH-")) {
                $result.SshReady = $true
            }
        }
    } catch {
        # Keep TcpOpen if connect succeeded and the peer reset before sending a banner
    } finally {
        if ($stream) { $stream.Close() }
        if ($tcp) { $tcp.Close() }
    }
    return $result
}

function Resolve-CarSshPort {
    param(
        [Parameter(Mandatory = $true)][string]$HostName,
        [int]$TimeoutMs = 2000
    )

    $p2222 = Test-SshBanner -HostName $HostName -Port 2222 -TimeoutMs $TimeoutMs
    if ($p2222.SshReady) {
        return @{
            Port             = 2222
            Banner           = $p2222.Banner
            Factory22Blocked = $false
        }
    }

    $p22 = Test-SshBanner -HostName $HostName -Port 22 -TimeoutMs $TimeoutMs
    if ($p22.SshReady) {
        return @{
            Port             = 22
            Banner           = $p22.Banner
            Factory22Blocked = $false
        }
    }

    return @{
        Port             = 0
        Banner           = ""
        Factory22Blocked = [bool]$p22.TcpOpen
    }
}

function Confirm-CarHotspotOrExit {
    param(
        [Parameter(Mandatory = $true)][hashtable]$GatewayInfo
    )

    if ($GatewayInfo.Found) {
        Write-Host ("本机车机网段 IP: " + $GatewayInfo.IpList + " -> 目标网关: " + $GatewayInfo.Gateway) -ForegroundColor Green
        return $true
    }

    Write-Host "[提示] 本机当前未检测到 10.173.x.x 车机热点网段 IP。" -ForegroundColor Yellow
    Write-Host "请先将笔记本 WiFi 连接到车机热点（通常名为 My VW xxxx）。"
    Write-Host "注意：如开启了代理/VPN（尤其是 TUN 模式），请先关闭以免劫持 10.173.x.x 流量。" -ForegroundColor Yellow
    $ans = Read-Host "是否仍继续尝试连接 $($GatewayInfo.Gateway) ? (y/N)"
    return ($ans -in @('y', 'Y'))
}

function Install-AndroidPlatformTools {
    $toolDir = Get-Id4ToolDir
    $zipPath = Join-Path $toolDir "platform-tools-latest-windows.zip"
    $adbPath = Join-Path $toolDir "platform-tools\adb.exe"
    $url = "https://dl.google.com/android/repository/platform-tools-latest-windows.zip"

    Write-Host "正在从 Google 官方下载 Android Platform-Tools ..." -ForegroundColor Cyan
    Write-Host "  $url" -ForegroundColor DarkGray
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $url -OutFile $zipPath -UseBasicParsing -TimeoutSec 120
        Write-Host "下载完成，正在解压到 $toolDir\platform-tools\ ..." -ForegroundColor Cyan
        # Official zip contains a top-level "platform-tools/" directory
        Expand-Archive -LiteralPath $zipPath -DestinationPath $toolDir -Force
        if (Test-Path -LiteralPath $adbPath -PathType Leaf) {
            Write-Host "[完成] 已就绪: $adbPath" -ForegroundColor Green
            return $adbPath
        }
        Write-Host "[错误] 解压后未找到 $adbPath，请手动下载解压。" -ForegroundColor Red
        return $null
    } catch {
        Write-Host "[错误] 下载或解压失败：$($_.Exception.Message)" -ForegroundColor Red
        Write-Host "请检查外网连接，或手动下载解压 Android Platform-Tools 到 pc-tools\platform-tools\。" -ForegroundColor Yellow
        return $null
    } finally {
        if (Test-Path -LiteralPath $zipPath) {
            Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue
        }
    }
}
