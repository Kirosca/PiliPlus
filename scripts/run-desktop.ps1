param(
    [string]$Env = '',
    [switch]$Profile,
    [switch]$Release,
    [switch]$Build,
    [switch]$Doctor,
    [switch]$PubGet
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '_load-env.ps1') -EnvName $Env

if ($Doctor) {
    & $script:FlutterBin doctor -v
    exit $LASTEXITCODE
}

if ($PubGet) {
    & $script:FlutterBin pub get
    exit $LASTEXITCODE
}

# Check Visual Studio C++ toolchain required by Flutter Windows desktop
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$hasVsCpp = $false
if (Test-Path $vswhere) {
    $vsInstall = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>$null
    if ($vsInstall) {
        $hasVsCpp = $true
    }
}

if (-not $hasVsCpp) {
    Write-Host ''
    Write-Host '[!] Visual Studio C++ toolchain not found. Flutter Windows desktop requires it.' -ForegroundColor Yellow
    Write-Host '    Install Visual Studio 2022 (Community or Build Tools) with:' -ForegroundColor Yellow
    Write-Host '    - "Desktop development with C++" workload (default components)' -ForegroundColor Cyan
    Write-Host '    Download: https://visualstudio.microsoft.com/downloads/' -ForegroundColor Cyan
    Write-Host ''
    Write-Host '    Then run again: .\scripts\run-desktop.ps1' -ForegroundColor Green
    exit 1
}

# Workaround: CMake 3.31.6-msvc6 crashes (0xC0000409) when re-configuring an
# existing CMakeCache.txt under a non-ASCII repo path (e.g. Chinese username).
# Removing only CMakeCache.txt keeps downloaded libmpv/ANGLE/packages & obj files.
if ($script:RepoRoot -match '[^\x00-\x7F]') {
    $cmakeCache = Join-Path $script:RepoRoot 'build\windows\x64\CMakeCache.txt'
    if (Test-Path $cmakeCache) {
        Remove-Item -Force $cmakeCache
        Write-Host '[Env] Cleared stale build\windows\x64\CMakeCache.txt (non-ASCII path workaround)' -ForegroundColor DarkGray
    }
}

if ($Build) {
    $buildArgs = @('build', 'windows')
    if ($Profile) {
        $buildArgs += '--profile'
    } elseif ($Release) {
        $buildArgs += '--release'
    } else {
        $buildArgs += '--debug'
    }
    Write-Host "Building PiliPlus Windows: flutter $($buildArgs -join ' ')" -ForegroundColor Green
    & $script:FlutterBin @buildArgs
    exit $LASTEXITCODE
}

$runArgs = @('run', '-d', 'windows')
if ($Release) {
    $runArgs += '--release'
} elseif ($Profile) {
    $runArgs += '--profile'
}

Write-Host "Starting PiliPlus Windows Desktop: flutter $($runArgs -join ' ')" -ForegroundColor Green
& $script:FlutterBin @runArgs
exit $LASTEXITCODE
