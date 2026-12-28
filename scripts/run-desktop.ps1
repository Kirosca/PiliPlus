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

$workDir = Resolve-AsciiWorkDir

# If an existing CMakeCache.txt was generated from a different source path (e.g. legacy non-ASCII path),
# clear only CMakeCache.txt once so CMake reconfigures cleanly against $workDir while keeping obj/libs.
$cmakeCache = Join-Path $workDir 'build\windows\x64\CMakeCache.txt'
if (Test-Path -LiteralPath $cmakeCache) {
    $expectedHome = ($workDir -replace '\\', '/') + '/windows'
    $homeLine = Select-String -LiteralPath $cmakeCache -Pattern '^CMAKE_HOME_DIRECTORY:INTERNAL=(.+)$' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($homeLine -and ($homeLine.Matches[0].Groups[1].Value.Trim() -ine $expectedHome)) {
        Remove-Item -Force -LiteralPath $cmakeCache
        Write-Host '[Env] Cleared stale build\windows\x64\CMakeCache.txt (switched to ASCII junction path)' -ForegroundColor DarkGray
    }
}

Push-Location $workDir
try {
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
} finally {
    Pop-Location
}
