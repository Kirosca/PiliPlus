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

function Test-PatchApplied([string]$TargetDir, [string]$PatchFile) {
    if (-not (Test-Path -LiteralPath $TargetDir) -or -not (Test-Path -LiteralPath $PatchFile)) { return $false }
    $prevEap = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        & git -C $TargetDir apply --reverse --check --ignore-whitespace $PatchFile *> $null
        return ($LASTEXITCODE -eq 0)
    } finally {
        $ErrorActionPreference = $prevEap
    }
}

function Get-PubHostedPackageDirs([string]$Filter) {
    $pubCacheDir = if ($env:PUB_CACHE) { $env:PUB_CACHE } else { "$env:LOCALAPPDATA\Pub\Cache" }
    $hostedRoot = Join-Path $pubCacheDir 'hosted'
    if (-not (Test-Path -LiteralPath $hostedRoot)) { return @() }
    return @(Get-ChildItem -LiteralPath $hostedRoot -Directory -ErrorAction SilentlyContinue | ForEach-Object {
        Get-ChildItem -LiteralPath $_.FullName -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like $Filter }
    })
}

function Clear-DartIncrementalCache {
    $cleared = $false
    $flutterBuildDir = Join-Path $script:RepoRoot '.dart_tool\flutter_build'
    if (Test-Path -LiteralPath $flutterBuildDir) {
        Remove-Item -LiteralPath $flutterBuildDir -Recurse -Force -ErrorAction SilentlyContinue
        $cleared = $true
    }
    $buildDir = Join-Path $script:RepoRoot 'build'
    if (Test-Path -LiteralPath $buildDir) {
        $dills = @(Get-ChildItem -LiteralPath $buildDir -Filter '*.dill' -File -ErrorAction SilentlyContinue)
        foreach ($dill in $dills) {
            Remove-Item -LiteralPath $dill.FullName -Force -ErrorAction SilentlyContinue
            $cleared = $true
        }
    }
    if ($cleared) {
        Write-Host '[Patch] Cleared stale Dart incremental compiler cache (.dart_tool\flutter_build / build\*.dill)' -ForegroundColor DarkGray
    }
}

function Ensure-PlatformPatches([string]$Platform) {
    $plat = $Platform.ToLower()
    $needsPatch = $false
    $reasons = @()

    # 1. If pubspec.lock is newer than .dart_tool/package_config.json (e.g. after git pull),
    #    flutter run would trigger pub get and overwrite patched material_ui / cupertino_ui.
    $lockPath = Join-Path $script:RepoRoot 'pubspec.lock'
    $pkgCfgPath = Join-Path $script:RepoRoot '.dart_tool\package_config.json'
    if (Test-Path -LiteralPath $lockPath) {
        if (-not (Test-Path -LiteralPath $pkgCfgPath)) {
            $needsPatch = $true
            $reasons += 'package_config.json missing'
        } elseif ((Get-Item -LiteralPath $lockPath).LastWriteTimeUtc -gt (Get-Item -LiteralPath $pkgCfgPath).LastWriteTimeUtc) {
            $needsPatch = $true
            $reasons += 'pubspec.lock updated'
        }
    }

    # 2. Check Flutter SDK patches
    if (-not $needsPatch -and $env:FLUTTER_ROOT -and (Test-Path -LiteralPath $env:FLUTTER_ROOT)) {
        $sdkPatches = @('lib\scripts\scrollable.patch')
        if ($plat -eq 'android') {
            $sdkPatches += @('lib\scripts\bottom_sheet_android.patch', 'lib\scripts\scroll_view.patch', 'lib\scripts\navigator.patch')
        } elseif ($plat -eq 'ios') {
            $sdkPatches += @('lib\scripts\bottom_sheet_ios_flutter.patch', 'lib\scripts\scroll_view.patch', 'lib\scripts\navigator.patch')
        }
        foreach ($rel in $sdkPatches) {
            if (-not (Test-PatchApplied $env:FLUTTER_ROOT (Join-Path $script:RepoRoot $rel))) {
                $needsPatch = $true
                $reasons += "Flutter SDK patch missing ($rel)"
                break
            }
        }
    }

    # 3. Check material_ui patches
    if (-not $needsPatch) {
        $matDirs = @(Get-PubHostedPackageDirs 'material_ui-*')
        if ($matDirs.Count -eq 0) {
            $needsPatch = $true
            $reasons += 'material_ui cache missing'
        } else {
            $matProbes = @(
                (Join-Path $script:RepoRoot 'lib\scripts\material\hero_controller.patch'),
                (Join-Path $script:RepoRoot 'lib\scripts\material\scaffold.patch'),
                (Join-Path $script:RepoRoot 'lib\scripts\material\tabs.patch')
            )
            if ($plat -eq 'android') {
                $matProbes += (Join-Path $script:RepoRoot 'lib\scripts\material\bottom_sheet_android.patch')
            } elseif ($plat -eq 'ios') {
                $matProbes += (Join-Path $script:RepoRoot 'lib\scripts\material\bottom_sheet_ios_flutter_material.patch')
            }
            foreach ($d in $matDirs) {
                foreach ($probe in $matProbes) {
                    if (-not (Test-PatchApplied $d.FullName $probe)) {
                        $needsPatch = $true
                        $reasons += "material_ui patch missing ($($d.Name))"
                        break
                    }
                }
                if ($needsPatch) { break }
            }
        }
    }

    # 4. Check cupertino_ui patches
    if (-not $needsPatch) {
        $cupDirs = @(Get-PubHostedPackageDirs 'cupertino_ui-*')
        if ($cupDirs.Count -eq 0) {
            $needsPatch = $true
            $reasons += 'cupertino_ui cache missing'
        } else {
            $cupProbe = Join-Path $script:RepoRoot 'lib\scripts\cupertino\nav_bar.patch'
            foreach ($d in $cupDirs) {
                if (-not (Test-PatchApplied $d.FullName $cupProbe)) {
                    $needsPatch = $true
                    $reasons += "cupertino_ui patch missing ($($d.Name))"
                    break
                }
            }
        }
    }

    if (-not $needsPatch) {
        Write-Host "[Patch] Verified ($plat)" -ForegroundColor DarkGray
        return
    }

    $patchScript = Join-Path $script:RepoRoot 'lib\scripts\patch.ps1'
    if (-not (Test-Path -LiteralPath $patchScript)) {
        Write-Host "[Patch] WARNING: patch script not found: $patchScript" -ForegroundColor Yellow
        return
    }

    Write-Host "[Patch] Auto-applying $plat patches ($($reasons -join ', '))..." -ForegroundColor Yellow
    $prevEap = $ErrorActionPreference
    $patchExit = 1
    Push-Location $script:RepoRoot
    try {
        $ErrorActionPreference = 'Continue'
        & $patchScript $plat
        $patchExit = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
        Pop-Location
    }

    if ($patchExit -ne 0) {
        Write-Host "[Patch] ERROR: lib\scripts\patch.ps1 $plat failed with exit code $patchExit" -ForegroundColor Red
        exit $patchExit
    }

    Clear-DartIncrementalCache
    Write-Host "[Patch] Ready ($plat)" -ForegroundColor Green
}
