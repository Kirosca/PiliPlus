param(
    [ValidateSet('', 'desktop', 'phone', 'phone-profile', 'phone-tcpip', 'emulator', 'patch-android', 'patch-windows', 'check', 'build-windows')]
    [string]$Action = '',
    [string]$Env = ''
)

$ErrorActionPreference = 'Stop'

$scriptsDir = $PSScriptRoot

function Invoke-DevScript {
    param(
        [string]$Name,
        [hashtable]$ScriptParams = @{}
    )
    $path = Join-Path $scriptsDir $Name
    if (-not (Test-Path $path)) {
        Write-Host "错误：找不到脚本：$path" -ForegroundColor Red
        exit 1
    }
    $params = @{} + $ScriptParams
    if ($Env -ne '') {
        $params['Env'] = $Env
    }
    & $path @params
    exit $LASTEXITCODE
}

if ($Action -eq '') {
    Write-Host '=== PiliPlus 开发总入口 ===' -ForegroundColor Cyan
    Write-Host ''
    Write-Host '  [1] 启动 Windows 桌面版'
    Write-Host '  [2] 启动真机调试（无线 / USB）'
    Write-Host '  [3] 首次连接真机（USB 转 Wi-Fi）'
    Write-Host '  [4] 启动安卓模拟器'
    Write-Host '  [5] 环境检查 + 打补丁（Android）'
    Write-Host '  [6] 环境检查 + 打补丁（Windows）'
    Write-Host '  [7] 仅检查开发环境（不改动）'
    Write-Host '  [8] 编译 Windows Debug 版'
    Write-Host '  [9] 启动真机测试（Profile 模式，无热重载/独立包名）'
    Write-Host '  [0] 退出'
    Write-Host ''
    $choice = (Read-Host '请输入 0-9（直接回车默认 1）').Trim()
    switch ($choice) {
        '0' { exit 0 }
        '2' { $Action = 'phone' }
        '3' { $Action = 'phone-tcpip' }
        '4' { $Action = 'emulator' }
        '5' { $Action = 'patch-android' }
        '6' { $Action = 'patch-windows' }
        '7' { $Action = 'check' }
        '8' { $Action = 'build-windows' }
        '9' { $Action = 'phone-profile' }
        default { $Action = 'desktop' }
    }
    Write-Host ''
}

switch ($Action) {
    'desktop'       { Invoke-DevScript 'run-desktop.ps1' }
    'phone'         { Invoke-DevScript 'run-phone.ps1' }
    'phone-profile' { Invoke-DevScript 'run-phone.ps1' @{ Profile = $true } }
    'phone-tcpip'   { Invoke-DevScript 'run-phone.ps1' @{ TcpIp = $true } }
    'emulator'      { Invoke-DevScript 'run-emulator.ps1' }
    'patch-android' { Invoke-DevScript 'check-and-patch.ps1' @{ Platform = 'android' } }
    'patch-windows' { Invoke-DevScript 'check-and-patch.ps1' @{ Platform = 'windows' } }
    'check'         { Invoke-DevScript 'check-and-patch.ps1' @{ CheckOnly = $true } }
    'build-windows' { Invoke-DevScript 'run-desktop.ps1' @{ Build = $true } }
}