param(
    [string]$Env = '',
    [string]$Device = '',
    [string]$AvdName = '',
    [switch]$Profile,
    [switch]$Release,
    [switch]$Test,
    [switch]$Analyze,
    [switch]$Doctor,
    [switch]$PubGet,
    [switch]$EmulatorOnly
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '_load-env.ps1') -EnvName $Env

if (-not $AvdName) {
    $AvdName = $script:DefaultAvdName
}

if ($Doctor) {
    & $script:FlutterBin doctor -v
    exit $LASTEXITCODE
}

if ($PubGet) {
    & $script:FlutterBin pub get
    exit $LASTEXITCODE
}

if ($Analyze) {
    & $script:FlutterBin analyze --no-pub
    exit $LASTEXITCODE
}

if ($Test) {
    & $script:FlutterBin test --no-pub test/bili_feed/
    exit $LASTEXITCODE
}

function Get-OnlineAndroidDevices {
    $adbOutput = & $script:AdbBin devices
    return @($adbOutput | Select-String -Pattern '^\S+\s+device$' | ForEach-Object {
        ($_.Line -split '\s+')[0]
    })
}

$onlineDevices = @(Get-OnlineAndroidDevices)

if (-not $Device -and $onlineDevices.Count -eq 0) {
    Write-Host "No running Android device found. Launching virtual phone [$AvdName]..." -ForegroundColor Cyan
    Start-Process -FilePath $script:EmulatorBin -ArgumentList @('-avd', $AvdName, '-gpu', 'auto', '-no-snapshot-save') -WindowStyle Normal
    Write-Host 'Waiting for emulator to boot...' -ForegroundColor Cyan
    & $script:AdbBin wait-for-device | Out-Null

    $waited = 0
    while ($waited -lt 120) {
        $booted = (& $script:AdbBin shell getprop sys.boot_completed 2>$null)
        if ($booted -and $booted.Trim() -eq '1') {
            break
        }
        Start-Sleep -Seconds 2
        $waited += 2
    }

    $onlineDevices = @(Get-OnlineAndroidDevices)
    if ($onlineDevices.Count -eq 0) {
        Write-Error 'Emulator started but no online ADB device was detected.'
        exit 1
    }
}

if ($EmulatorOnly) {
    Write-Host "Virtual phone [$AvdName] is ready: $($onlineDevices -join ', ')" -ForegroundColor Green
    exit 0
}

if (-not $Device) {
    $Device = $onlineDevices[0]
}

Ensure-PlatformPatches 'android'

$workDir = Resolve-AsciiWorkDir
$runArgs = @('run', '-d', $Device)
if ($Release) {
    $runArgs += '--release'
} elseif ($Profile) {
    $runArgs += '--profile'
}

Write-Host "Starting PiliPlus on [$Device]: flutter $($runArgs -join ' ')" -ForegroundColor Green
Push-Location $workDir
try {
    & $script:FlutterBin @runArgs
    exit $LASTEXITCODE
} finally {
    Pop-Location
}
