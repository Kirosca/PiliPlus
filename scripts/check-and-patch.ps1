param(
    [ValidateSet('', 'android', 'windows', 'ios', 'macos', 'linux')]
    [string]$Platform = '',
    [string]$Env = '',
    [switch]$CheckOnly,
    [switch]$SkipPatch
)

$ErrorActionPreference = 'Stop'

$envDir = Join-Path $PSScriptRoot 'env'
$hostProfile = Join-Path $envDir "$($env:COMPUTERNAME).ps1"
$defaultProfile = Join-Path $envDir 'default.ps1'

Write-Host '=== PiliPlus 开发环境检查与初始化 ===' -ForegroundColor Cyan

# 未传平台参数时弹出中文菜单
if ($Platform -eq '') {
    if ($CheckOnly -or $SkipPatch) {
        $Platform = 'windows'
    } else {
        Write-Host ''
        Write-Host '请选择要执行的操作：' -ForegroundColor Yellow
        Write-Host '  [1] Android（真机 / 模拟器）'
        Write-Host '  [2] Windows（桌面版）'
        Write-Host '  [3] 仅检查环境（不做任何改动）'
        $choice = (Read-Host '请输入 1/2/3（直接回车默认 1）').Trim()
        switch ($choice) {
            '2' { $Platform = 'windows' }
            '3' { $Platform = 'windows'; $CheckOnly = $true }
            default { $Platform = 'android' }
        }
        Write-Host ''
    }
}

# 1. 检查本机环境配置（gitignore，不入库）
if ($Env -eq '' -and -not (Test-Path $hostProfile)) {
    Write-Host "[提示] 未找到本机配置文件：$hostProfile" -ForegroundColor Yellow
    Write-Host '       当前回退使用 default.ps1，建议复制一份本机专用配置：' -ForegroundColor Yellow
    Write-Host "       Copy-Item '$defaultProfile' '$hostProfile'" -ForegroundColor Gray
    Write-Host "       然后把 $hostProfile 里的路径改成这台电脑的实际路径。" -ForegroundColor Gray
}

. (Join-Path $PSScriptRoot '_load-env.ps1') -EnvName $Env

$issues = @()
$fixed = @()

function Parse-VersionTuple([string]$ver) {
    if ($ver -match '(\d+)\.(\d+)\.(\d+)') {
        return [version]"$($Matches[1]).$($Matches[2]).$($Matches[3])"
    }
    return $null
}

# 2. 按 pubspec.yaml 检查 Flutter / Dart 版本
$pubspecPath = Join-Path $script:RepoRoot 'pubspec.yaml'
$reqFlutter = ''
$reqDart = ''
if (Test-Path $pubspecPath) {
    $inEnv = $false
    foreach ($line in (Get-Content $pubspecPath)) {
        if ($line -match '^environment:\s*$') { $inEnv = $true; continue }
        if ($inEnv -and $line -match '^\S') { break }
        if ($inEnv -and $line -match '^\s+flutter:\s*[''"]?([^''"\s]+)[''"]?') { $reqFlutter = $Matches[1] }
        if ($inEnv -and $line -match '^\s+sdk:\s*[''"]?>=([^''"\s]+)[''"]?') { $reqDart = $Matches[1] }
    }
}

$curFlutter = ''
$curDart = ''
if ($env:FLUTTER_ROOT) {
    $verJsonPath = Join-Path $env:FLUTTER_ROOT 'bin\cache\flutter.version.json'
    if (Test-Path $verJsonPath) {
        try {
            $verObj = Get-Content $verJsonPath -Raw | ConvertFrom-Json
            $curFlutter = [string]$verObj.frameworkVersion
            $curDart = [string]$verObj.dartSdkVersion
            if ($curDart -match '^(\d+\.\d+\.\d+)') { $curDart = $Matches[1] }
        } catch {}
    }
}
if (-not $curFlutter -and (Test-Path $script:FlutterBin)) {
    try {
        $rawVer = (& $script:FlutterBin --version --machine 2>$null) -join "`n"
        $verObj = $rawVer | ConvertFrom-Json
        $curFlutter = [string]$verObj.frameworkVersion
        $curDart = [string]$verObj.dartSdkVersion
    } catch {}
}

if ($curFlutter) {
    $flutterOk = $true
    if ($reqFlutter -and $curFlutter -ne $reqFlutter) {
        $flutterOk = $false
        $issues += "Flutter 版本不匹配：当前 $curFlutter，项目要求 $reqFlutter。请执行：git -C '$($env:FLUTTER_ROOT)' fetch --tags; git -C '$($env:FLUTTER_ROOT)' checkout $reqFlutter"
    }
    if ($reqDart -and $curDart) {
        $vCur = Parse-VersionTuple $curDart
        $vReq = Parse-VersionTuple $reqDart
        if ($vCur -and $vReq -and $vCur -lt $vReq) {
            $flutterOk = $false
            $issues += "Dart SDK 版本过低：当前 $curDart，项目要求 >=$reqDart"
        }
    }
    if ($flutterOk) {
        Write-Host "[正常] Flutter $curFlutter / Dart $curDart" -ForegroundColor Green
    } else {
        Write-Host "[异常] Flutter $curFlutter / Dart $curDart（要求 Flutter $reqFlutter / Dart >=$reqDart）" -ForegroundColor Red
    }
} else {
    $issues += "找不到 Flutter：$script:FlutterBin，请检查本机环境配置里的 FLUTTER_ROOT。"
    Write-Host "[异常] 找不到 Flutter：$script:FlutterBin" -ForegroundColor Red
}

# 3. 按 android/app/build.gradle.kts 检查 JDK 版本
$reqJavaMajor = 0
$gradlePath = Join-Path $script:RepoRoot 'android\app\build.gradle.kts'
if (Test-Path $gradlePath) {
    $gradleText = Get-Content $gradlePath -Raw
    if ($gradleText -match 'JavaVersion\.VERSION_(\d+)') {
        $reqJavaMajor = [int]$Matches[1]
    }
}

$javaExe = if ($env:JAVA_HOME) { Join-Path $env:JAVA_HOME 'bin\java.exe' } else { '' }
$curJavaMajor = 0
$javaOk = $false
if ($javaExe -and (Test-Path $javaExe)) {
    $jOut = (& cmd.exe /c "`"$javaExe`" -version 2>&1") -join ' '
    if ($jOut -match 'version "(\d+)') {
        $curJavaMajor = [int]$Matches[1]
    }
    if ($reqJavaMajor -eq 0 -or $curJavaMajor -ge $reqJavaMajor) {
        $javaOk = $true
        Write-Host "[正常] JDK $curJavaMajor（$($env:JAVA_HOME)）" -ForegroundColor Green
    } else {
        Write-Host "[异常] JDK $curJavaMajor（$($env:JAVA_HOME)），Android 编译要求 JDK $reqJavaMajor" -ForegroundColor Red
        $issues += "请安装 JDK $reqJavaMajor 并更新 scripts/env/<电脑名>.ps1 里的 `$env:JAVA_HOME"
    }
} else {
    Write-Host "[异常] JAVA_HOME 无效或不存在：'$($env:JAVA_HOME)'" -ForegroundColor Red
    $issues += "请安装 JDK $reqJavaMajor 并在 scripts/env/<电脑名>.ps1 里配置 `$env:JAVA_HOME"
}

# 4. 对齐 Flutter 全局 jdk-dir 与 JAVA_HOME（jdk-dir 优先级高于 JAVA_HOME）
if ($curFlutter -and $env:JAVA_HOME -and (Test-Path $javaExe)) {
    $cfgLines = @(& $script:FlutterBin config --list 2>$null)
    $jdkDirLine = $cfgLines | Where-Object { $_ -match '^\s*jdk-dir:\s*(.+)$' } | Select-Object -First 1
    $cfgJdkDir = if ($jdkDirLine -and $jdkDirLine -match '^\s*jdk-dir:\s*(.+)$') { $Matches[1].Trim() } else { '' }
    $normCfg = $cfgJdkDir.TrimEnd('\', '/').ToLower()
    $normHome = $env:JAVA_HOME.TrimEnd('\', '/').ToLower()

    if ($normCfg -eq $normHome) {
        Write-Host "[正常] flutter 全局 jdk-dir 与 JAVA_HOME 一致（$cfgJdkDir）" -ForegroundColor Green
    } elseif ($javaOk -and -not $CheckOnly) {
        Write-Host "[修复] 正在对齐 flutter jdk-dir：'$cfgJdkDir' -> '$($env:JAVA_HOME)'" -ForegroundColor Yellow
        & $script:FlutterBin config --jdk-dir="$($env:JAVA_HOME)"
        if ($LASTEXITCODE -eq 0) {
            $fixed += "已将 flutter 全局 jdk-dir 改为 $($env:JAVA_HOME)"
        } else {
            $issues += "执行失败：flutter config --jdk-dir='$($env:JAVA_HOME)'"
        }
    } else {
        $msg = "flutter 全局 jdk-dir（'$cfgJdkDir'）与 JAVA_HOME（'$($env:JAVA_HOME)'）不一致。请执行：flutter config --jdk-dir=`"$($env:JAVA_HOME)`""
        Write-Host "[提示] $msg" -ForegroundColor Yellow
        if ($CheckOnly) {
            $issues += $msg
        }
    }
}

# 5. 检查 Android SDK 路径与 compileSdk 平台包
$reqCompileSdk = ''
if (Test-Path $gradlePath) {
    $gradleText = Get-Content $gradlePath -Raw
    if ($gradleText -match 'compileSdk\s*=\s*(\d+)') {
        $reqCompileSdk = $Matches[1]
    }
}
if ($env:ANDROID_HOME -and (Test-Path $env:ANDROID_HOME)) {
    Write-Host "[正常] ANDROID_HOME（$($env:ANDROID_HOME)）" -ForegroundColor Green
    if ($reqCompileSdk) {
        $platExact = Join-Path $env:ANDROID_HOME "platforms\android-$reqCompileSdk"
        $platDotZero = Join-Path $env:ANDROID_HOME "platforms\android-$reqCompileSdk.0"
        if ((Test-Path (Join-Path $platExact 'android.jar')) -or (Test-Path (Join-Path $platDotZero 'android.jar'))) {
            Write-Host "[正常] Android Platform API $reqCompileSdk 已安装" -ForegroundColor Green
        } else {
            $platMsg = "缺少 Android Platform API $reqCompileSdk（$platExact），编译 Android 需要安装 platforms;android-$reqCompileSdk"
            if ($Platform.ToLower() -eq 'android') {
                Write-Host "[异常] $platMsg" -ForegroundColor Red
                $issues += $platMsg
            } else {
                Write-Host "[提示] $platMsg" -ForegroundColor Yellow
            }
        }
    }
} else {
    $sdkMsg = "ANDROID_HOME 未配置或路径不存在：'$($env:ANDROID_HOME)'（仅编译 Android 需要）"
    if ($Platform.ToLower() -eq 'android') {
        Write-Host "[异常] $sdkMsg" -ForegroundColor Red
        $issues += $sdkMsg
    } else {
        Write-Host "[提示] $sdkMsg" -ForegroundColor Yellow
    }
}

# 6. 检查 / 应用框架与依赖补丁
$patchScript = Join-Path $script:RepoRoot 'lib\scripts\patch.ps1'
$sharePatch = Join-Path $script:RepoRoot 'lib\scripts\piliplus_share\fade_image_layout.patch'
$pubCacheDir = if ($env:PUB_CACHE) { $env:PUB_CACHE } else { "$env:LOCALAPPDATA\Pub\Cache" }

function Test-PatchApplied([string]$TargetDir, [string]$PatchFile) {
    if (-not (Test-Path $TargetDir) -or -not (Test-Path $PatchFile)) { return $false }
    $prevEap = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        & git -C $TargetDir apply --reverse --check --ignore-whitespace $PatchFile *> $null
        return ($LASTEXITCODE -eq 0)
    } finally {
        $ErrorActionPreference = $prevEap
    }
}

$patchMenuHint = switch ($Platform.ToLower()) {
    'android' { '.\scripts\dev-入口.ps1 选 [5]' }
    'windows' { '.\scripts\dev-入口.ps1 选 [6]' }
    default   { ".\lib\scripts\patch.ps1 $Platform" }
}

if ($CheckOnly -or $SkipPatch) {
    $missingPatches = @()

    # 6a. 检查 Flutter SDK 补丁（通用 + 平台专属）
    if ($env:FLUTTER_ROOT -and (Test-Path $env:FLUTTER_ROOT)) {
        $flutterCommonProbe = Join-Path $script:RepoRoot 'lib\scripts\scrollable.patch'
        $flutterCommonOk = Test-PatchApplied $env:FLUTTER_ROOT $flutterCommonProbe
        $flutterPlatformOk = $true
        $flutterPlatformPatches = switch ($Platform.ToLower()) {
            'android' { @('lib\scripts\bottom_sheet_android.patch', 'lib\scripts\scroll_view.patch', 'lib\scripts\navigator.patch') }
            'ios'     { @('lib\scripts\bottom_sheet_ios_flutter.patch', 'lib\scripts\scroll_view.patch', 'lib\scripts\navigator.patch') }
            default   { @() }
        }
        foreach ($rel in $flutterPlatformPatches) {
            if (-not (Test-PatchApplied $env:FLUTTER_ROOT (Join-Path $script:RepoRoot $rel))) {
                $flutterPlatformOk = $false
            }
        }
        if ($flutterCommonOk -and $flutterPlatformOk) {
            Write-Host "[正常] Flutter SDK 补丁已应用（$Platform）" -ForegroundColor Green
        } elseif (-not $flutterCommonOk) {
            Write-Host "[提示] Flutter SDK 通用补丁未应用" -ForegroundColor Yellow
            $missingPatches += 'Flutter SDK 通用补丁'
        } else {
            Write-Host "[提示] Flutter SDK 缺少 $Platform 专属补丁（当前可能处于其他平台补丁态）" -ForegroundColor Yellow
            $missingPatches += "Flutter SDK $Platform 专属补丁"
        }
    }

    # 6b. 检查 material_ui 补丁（扫描所有 hosted 源目录）
    $hostedRoot = Join-Path $pubCacheDir 'hosted'
    $matDirs = @()
    if (Test-Path $hostedRoot) {
        $matDirs = @(Get-ChildItem $hostedRoot -Directory -ErrorAction SilentlyContinue | ForEach-Object {
            Get-ChildItem $_.FullName -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'material_ui-*' }
        })
    }
    if ($matDirs.Count -gt 0) {
        $matCommonProbe = Join-Path $script:RepoRoot 'lib\scripts\material\hero_controller.patch'
        $matPlatformProbe = switch ($Platform.ToLower()) {
            'android' { Join-Path $script:RepoRoot 'lib\scripts\material\bottom_sheet_android.patch' }
            'ios'     { Join-Path $script:RepoRoot 'lib\scripts\material\bottom_sheet_ios_flutter_material.patch' }
            default   { '' }
        }
        $matOk = $true
        foreach ($d in $matDirs) {
            if (-not (Test-PatchApplied $d.FullName $matCommonProbe)) { $matOk = $false }
            if ($matPlatformProbe -and -not (Test-PatchApplied $d.FullName $matPlatformProbe)) { $matOk = $false }
        }
        if ($matOk) {
            Write-Host "[正常] material_ui 补丁已应用（$Platform）" -ForegroundColor Green
        } else {
            Write-Host "[提示] material_ui 补丁未应用或不匹配 $Platform 平台" -ForegroundColor Yellow
            $missingPatches += "material_ui 补丁（$Platform）"
        }
    } else {
        Write-Host '[信息] 暂未找到 material_ui 缓存（运行 flutter pub get 或补丁初始化后生成）' -ForegroundColor Gray
    }

    # 6c. 检查 piliplus_share 补丁
    $sharePatched = $null
    if (Test-Path $sharePatch) {
        $shareDirs = @(Get-ChildItem (Join-Path $pubCacheDir 'git') -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like 'piliplus_share-*' })
        if ($shareDirs.Count -gt 0) {
            $sharePatched = $true
            foreach ($d in $shareDirs) {
                if (-not (Test-PatchApplied $d.FullName $sharePatch)) { $sharePatched = $false }
            }
        }
    }
    if ($sharePatched -eq $true) {
        Write-Host '[正常] piliplus_share 补丁已应用' -ForegroundColor Green
    } elseif ($sharePatched -eq $false) {
        Write-Host '[提示] piliplus_share 补丁未应用' -ForegroundColor Yellow
        $missingPatches += 'piliplus_share 补丁'
    } else {
        Write-Host '[信息] 暂未找到 piliplus_share 缓存（运行 flutter pub get 或补丁初始化后生成）' -ForegroundColor Gray
    }

    if ($missingPatches.Count -gt 0) {
        $missingText = $missingPatches -join '、'
        Write-Host "[提示] 缺失补丁：$missingText。请运行：$patchMenuHint 或 .\lib\scripts\patch.ps1 $Platform" -ForegroundColor Yellow
        $issues += "缺失补丁（$missingText），请运行：.\scripts\check-and-patch.ps1 -Platform $Platform"
    }
} else {
    if (Test-Path $patchScript) {
        Write-Host "[执行] 正在通过 lib\scripts\patch.ps1 $Platform 应用补丁..." -ForegroundColor Cyan
        $prevEap = $ErrorActionPreference
        $patchExit = 1
        try {
            $ErrorActionPreference = 'Continue'
            Set-Location $script:RepoRoot
            & $patchScript $Platform
            $patchExit = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $prevEap
            Set-Location $script:RepoRoot
        }
        if ($patchExit -eq 0) {
            $fixed += "已应用 $Platform 平台补丁"
            Write-Host "[正常] 补丁应用完成（$Platform）" -ForegroundColor Green
        } else {
            $issues += "lib\scripts\patch.ps1 $Platform 退出码：$patchExit"
            Write-Host "[异常] patch.ps1 退出码：$patchExit" -ForegroundColor Red
        }
    } else {
        $issues += "找不到补丁脚本：$patchScript"
    }
}

# 7. 检测代理 Fake-IP 接管阿里云 Maven
try {
    $dns = Resolve-DnsName 'maven.aliyun.com' -QuickTimeout -ErrorAction SilentlyContinue |
        Where-Object { $_.Type -eq 'A' } | Select-Object -First 1
    if ($dns -and $dns.IPAddress -like '198.18.*') {
        Write-Host "[提示] maven.aliyun.com 被解析到 $($dns.IPAddress)（TUN/Fake-IP 代理）。" -ForegroundColor Yellow
        Write-Host '       建议在代理软件里把 maven.aliyun.com 设为 DIRECT（直连）以加速 Gradle 下载。' -ForegroundColor Yellow
    }
} catch {}

Write-Host ''
if ($fixed.Count -gt 0) {
    Write-Host '已自动处理：' -ForegroundColor Cyan
    foreach ($f in $fixed) { Write-Host "  - $f" -ForegroundColor Green }
}
if ($issues.Count -gt 0) {
    Write-Host '需要手动处理：' -ForegroundColor Yellow
    foreach ($i in $issues) { Write-Host "  - $i" -ForegroundColor Yellow }
    exit 1
}

Write-Host '全部检查通过！' -ForegroundColor Green
exit 0