param(
    [string]$Env = '',
    [string]$Pair = '',
    [string]$Connect = '',
    [switch]$TcpIp,
    [switch]$InstallRelease,
    [switch]$Profile,
    [string]$TargetPlatform = 'android-arm64'
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '_load-env.ps1') -EnvName $Env

$cacheFile = Join-Path $script:TmpDir 'pili_phone_addr.txt'

function Get-RealDevices {
    $lines = & $script:AdbBin devices | Select-Object -Skip 1
    $devs = @()
    foreach ($line in $lines) {
        if ($line -match '^\s*(\S+)\s+device\s*$') {
            $id = $Matches[1]
            if ($id -notlike 'emulator-*') {
                $devs += $id
            }
        }
    }
    return $devs
}

function Get-PhoneWifiIp([string]$serial) {
    $routeOut = (& $script:AdbBin -s $serial shell ip route 2>$null) -join "`n"
    if ($routeOut -match 'src\s+(\d+\.\d+\.\d+\.\d+)') {
        return $Matches[1]
    }
    $addrOut = (& $script:AdbBin -s $serial shell ip addr show wlan0 2>$null) -join "`n"
    if ($addrOut -match 'inet\s+(\d+\.\d+\.\d+\.\d+)/') {
        return $Matches[1]
    }
    return ''
}

Write-Host '=== PiliPlus Wireless Phone Hot-Reload Helper ===' -ForegroundColor Cyan

if ($TcpIp) {
    $usbDevices = @(Get-RealDevices | Where-Object { $_ -notmatch ':\d+$' })
    if ($usbDevices.Count -eq 0) {
        Write-Host 'ERROR: No USB-connected Android/HarmonyOS phone found.' -ForegroundColor Red
        Write-Host "Please plug in USB cable and enable 'USB debugging' + 'Allow ADB debugging in charge only mode'." -ForegroundColor Yellow
        exit 1
    }
    $usbId = $usbDevices[0]
    Write-Host "[1/3] Detected USB phone: $usbId" -ForegroundColor Green
    $phoneIp = Get-PhoneWifiIp $usbId
    if ($phoneIp -eq '') {
        $phoneIp = Read-Host 'Could not auto-detect Wi-Fi IP. Please enter phone IP (e.g. 192.168.1.88)'
    } else {
        Write-Host "[2/3] Detected phone Wi-Fi IP: $phoneIp" -ForegroundColor Green
    }
    Write-Host '[3/3] Switching ADB to TCP/IP mode (port 5555)...' -ForegroundColor Yellow
    & $script:AdbBin -s $usbId tcpip 5555
    Start-Sleep -Seconds 2
    $wifiAddr = "${phoneIp}:5555"
    & $script:AdbBin connect $wifiAddr
    New-Item -ItemType Directory -Force -Path $script:TmpDir | Out-Null
    Set-Content -Path $cacheFile -Value $wifiAddr -Encoding ASCII
    Write-Host ''
    Write-Host "Wireless ADB connected: $wifiAddr" -ForegroundColor Green
    Write-Host '>>> You can UNPLUG the USB cable now! <<<' -ForegroundColor Yellow
    Write-Host ''
    $Connect = $wifiAddr
}

if ($Pair -ne '') {
    Write-Host "[Pair] Pairing with $Pair ..." -ForegroundColor Yellow
    & $script:AdbBin pair $Pair
}

if ($Connect -ne '' -and -not $TcpIp) {
    Write-Host "[Connect] Connecting to $Connect ..." -ForegroundColor Yellow
    & $script:AdbBin connect $Connect
    New-Item -ItemType Directory -Force -Path $script:TmpDir | Out-Null
    Set-Content -Path $cacheFile -Value $Connect -Encoding ASCII
}

$devices = @(Get-RealDevices)

if ($devices.Count -eq 0 -and (Test-Path $cacheFile)) {
    $savedAddr = (Get-Content $cacheFile -Raw).Trim()
    if ($savedAddr -ne '') {
        Write-Host "Trying last saved wireless phone: $savedAddr ..." -ForegroundColor Yellow
        & $script:AdbBin connect $savedAddr | Out-Null
        $devices = @(Get-RealDevices)
    }
}

if ($devices.Count -eq 0) {
    Write-Host ''
    Write-Host 'No real Android/HarmonyOS phone detected via ADB.' -ForegroundColor Yellow
    Write-Host '  - HarmonyOS / classic Android: plug USB once and run: .\scripts\run-phone.ps1 -TcpIp' -ForegroundColor Gray
    Write-Host '  - Android 11+ wireless debugging: enter IP:Port below' -ForegroundColor Gray
    Write-Host ''
    $needPair = Read-Host 'First time pairing Android 11+ wireless debugging? (y/N)'
    if ($needPair -eq 'y' -or $needPair -eq 'Y') {
        $pairAddr = Read-Host 'Enter Pairing IP:Port'
        $pairCode = Read-Host 'Enter 6-digit Pairing Code'
        & $script:AdbBin pair $pairAddr $pairCode
    }
    $connAddr = Read-Host 'Enter Wireless IP:Port (or press Enter to exit)'
    if ($connAddr -ne '') {
        & $script:AdbBin connect $connAddr
        New-Item -ItemType Directory -Force -Path $script:TmpDir | Out-Null
        Set-Content -Path $cacheFile -Value $connAddr -Encoding ASCII
    }
    $devices = @(Get-RealDevices)
}

if ($devices.Count -eq 0) {
    Write-Host 'ERROR: Still no connected phone found.' -ForegroundColor Red
    exit 1
}

# Prefer wireless device (ip:port) if -TcpIp was used so unplugging USB won't drop flutter run
if ($TcpIp -and $Connect -ne '') {
    $target = $Connect
} else {
    $wifiDev = @($devices | Where-Object { $_ -match ':\d+$' })
    $target = if ($wifiDev.Count -gt 0) { $wifiDev[0] } else { $devices[0] }
}

Write-Host "Target phone: $target" -ForegroundColor Green

if ($InstallRelease) {
    $apk = 'build\app\outputs\flutter-apk\app-release.apk'
    if (-not (Test-Path $apk)) {
        Write-Host "ERROR: $apk not found. Build release APK first." -ForegroundColor Red
        exit 1
    }
    Write-Host "Installing $apk onto $target ..." -ForegroundColor Cyan
    & $script:AdbBin -s $target install -r $apk
    exit $LASTEXITCODE
}

Write-Host ''
$flutterArgs = @('run', '-d', $target)
if ($TargetPlatform -ne '') {
    $flutterArgs += @('--target-platform', $TargetPlatform)
}
if ($Profile) {
    $flutterArgs += '--profile'
    Write-Host "Starting Flutter Profile run on $target (platform: $(if ($TargetPlatform) { $TargetPlatform } else { 'all' })) ..." -ForegroundColor Cyan
    Write-Host "Tips: profile mode has no hot reload; press 'q' to quit." -ForegroundColor Green
} else {
    Write-Host "Starting Flutter Debug Hot-Reload on $target (platform: $(if ($TargetPlatform) { $TargetPlatform } else { 'all' })) ..." -ForegroundColor Cyan
    Write-Host "Tips: press 'r' for 0.5s Hot Reload, 'R' for Hot Restart, 'q' to quit." -ForegroundColor Green
}
Write-Host ''
& $script:FlutterBin @flutterArgs
