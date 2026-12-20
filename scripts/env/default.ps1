# 辨识: 5
# Default local dev toolchain paths (fallback when scripts/env/<COMPUTERNAME>.ps1 is absent).
# To add another machine, copy this file to scripts/env/<COMPUTERNAME>.ps1 and adjust paths.

$env:FLUTTER_ROOT = 'F:\dev\flutter'
$env:PUB_CACHE = 'F:\dev\pub'
$env:JAVA_HOME = 'F:\dev\jdk21'
$env:ANDROID_HOME = 'F:\dev\android-sdk'
$env:ANDROID_SDK_ROOT = 'F:\dev\android-sdk'
$env:ANDROID_AVD_HOME = 'F:\dev\avd'

$script:ToolsDir = 'F:\dev\tools'
$script:TmpDir = 'F:\dev\tmp'
$script:DefaultAvdName = 'PiliPlus_Phone'
