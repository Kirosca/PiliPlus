param(
    [string]$EnvName = ''
)

# Resolve repository root (parent of scripts/)
$script:RepoRoot = Split-Path -Parent $PSScriptRoot
$envDir = Join-Path $PSScriptRoot 'env'

# 3-tier environment profile resolution:
#   1. Explicit -Env <name>
#   2. Machine hostname: scripts/env/<COMPUTERNAME>.ps1
#   3. Fallback: scripts/env/default.ps1
$envFile = $null
if ($EnvName -ne '') {
    $candidate = Join-Path $envDir "$EnvName.ps1"
    if (-not (Test-Path $candidate)) {
        Write-Host "ERROR: Environment profile not found: $candidate" -ForegroundColor Red
        exit 1
    }
    $envFile = $candidate
} else {
    $hostFile = Join-Path $envDir "$($env:COMPUTERNAME).ps1"
    if (Test-Path $hostFile) {
        $envFile = $hostFile
    } else {
        $envFile = Join-Path $envDir 'default.ps1'
    }
}

if (-not (Test-Path $envFile)) {
    Write-Host "ERROR: Default environment profile missing: $envFile" -ForegroundColor Red
    exit 1
}

. $envFile

if (-not $script:TmpDir) {
    $script:TmpDir = Join-Path $env:TEMP 'piliplus_dev'
}
if (-not $script:DefaultAvdName) {
    $script:DefaultAvdName = 'PiliPlus_Phone'
}

$pathParts = @()
if ($script:ToolsDir -and (Test-Path $script:ToolsDir)) { $pathParts += $script:ToolsDir }
if ($env:FLUTTER_ROOT) { $pathParts += (Join-Path $env:FLUTTER_ROOT 'bin') }
if ($env:JAVA_HOME) { $pathParts += (Join-Path $env:JAVA_HOME 'bin') }
if ($env:ANDROID_HOME) {
    $pathParts += (Join-Path $env:ANDROID_HOME 'platform-tools')
    $pathParts += (Join-Path $env:ANDROID_HOME 'emulator')
    $pathParts += (Join-Path $env:ANDROID_HOME 'cmdline-tools\latest\bin')
}
if ($pathParts.Count -gt 0) {
    $env:PATH = (($pathParts -join ';') + ';' + $env:PATH)
}

$script:FlutterBin = if ($env:FLUTTER_ROOT) { Join-Path $env:FLUTTER_ROOT 'bin\flutter.bat' } else { 'flutter' }
$script:AdbBin = if ($env:ANDROID_HOME) { Join-Path $env:ANDROID_HOME 'platform-tools\adb.exe' } else { 'adb' }
$script:EmulatorBin = if ($env:ANDROID_HOME) { Join-Path $env:ANDROID_HOME 'emulator\emulator.exe' } else { 'emulator' }

Set-Location $script:RepoRoot
Write-Host "[Env] Profile: $(Split-Path -Leaf $envFile) (Host: $($env:COMPUTERNAME))" -ForegroundColor DarkGray

function Resolve-AsciiWorkDir {
    if ($script:RepoRoot -notmatch '[^\x00-\x7F]') {
        return $script:RepoRoot
    }

    if ($script:TmpDir -and ($script:TmpDir -notmatch '[^\x00-\x7F]')) {
        $baseDir = $script:TmpDir
        $linkPath = Join-Path $baseDir 'piliplus_work'
    } else {
        $driveRoot = [System.IO.Path]::GetPathRoot($script:RepoRoot)
        $baseDir = $driveRoot
        $linkPath = Join-Path $driveRoot '.piliplus_work'
    }

    if (-not (Test-Path $baseDir)) {
        New-Item -ItemType Directory -Force -Path $baseDir | Out-Null
    }

    $normalizedRepo = $script:RepoRoot.TrimEnd('\')
    if (Test-Path -LiteralPath $linkPath) {
        $item = Get-Item -LiteralPath $linkPath -Force
        if (-not ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) {
            Write-Host "ERROR: Expected NTFS junction at '$linkPath', but found a regular directory/file." -ForegroundColor Red
            exit 1
        }
        $currentTarget = ''
        if ($item.Target) {
            $currentTarget = ($item.Target | Select-Object -First 1).ToString().TrimEnd('\')
        }
        if ($currentTarget -ine $normalizedRepo) {
            cmd /c rmdir "$linkPath" | Out-Null
            New-Item -ItemType Junction -Path $linkPath -Target $script:RepoRoot | Out-Null
        }
    } else {
        New-Item -ItemType Junction -Path $linkPath -Target $script:RepoRoot | Out-Null
    }

    Write-Host "[Env] ASCII junction active: $linkPath" -ForegroundColor DarkGray
    return $linkPath
}
