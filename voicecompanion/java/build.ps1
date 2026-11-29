# Build classes.dex from vc/MediaBridge.java.
#
# Needs:
#   - a JDK 17+ (javac and java)
#   - android.jar from the Android 11 (API 30) platform
#   - r8.jar, which contains d8 (com.android.tools.r8.D8)
#
# Example:
#   .\build.ps1 -Jdk C:\jdk17 -AndroidJar C:\android-11\android.jar `
#       -R8Jar C:\r8.jar
#
# The result is committed as classes.dex; CI does not rebuild it.
param(
    [Parameter(Mandatory = $true)][string]$Jdk,
    [Parameter(Mandatory = $true)][string]$AndroidJar,
    [Parameter(Mandatory = $true)][string]$R8Jar,
    [string]$Output = (Join-Path $PSScriptRoot "classes.dex")
)

$ErrorActionPreference = "Stop"

$javac = Join-Path $Jdk "bin\javac.exe"
$java = Join-Path $Jdk "bin\java.exe"
$build = Join-Path $env:TEMP "vc-mediabridge"
Remove-Item -Recurse -Force $build -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path (Join-Path $build "classes"), (Join-Path $build "dex") | Out-Null

& $javac -source 8 -target 8 -bootclasspath $AndroidJar -d (Join-Path $build "classes") `
    (Join-Path $PSScriptRoot "vc\MediaBridge.java")
if ($LASTEXITCODE -ne 0) { throw "javac failed" }

$classes = Get-ChildItem (Join-Path $build "classes\vc") -Filter *.class |
    ForEach-Object { $_.FullName }
& $java -cp $R8Jar com.android.tools.r8.D8 --release --min-api 21 --lib $AndroidJar `
    --output (Join-Path $build "dex") @classes
if ($LASTEXITCODE -ne 0) { throw "d8 failed" }

Copy-Item (Join-Path $build "dex\classes.dex") $Output -Force
Write-Host "Wrote $Output"
