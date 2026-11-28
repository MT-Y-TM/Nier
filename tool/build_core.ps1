# Build the embedded mihomo Go core as an Android shared library.
# Output: android/app/src/main/jniLibs/<abi>/libniercore.so
#
# Usage:
#   .\tool\build_core.ps1
#   .\tool\build_core.ps1 -Abi arm64,armv7,amd64
#
# Requirements: Go 1.24+ (default H:\tools\go or go on PATH), Android NDK 28.2.
param(
    [string[]]$Abi = @("arm64"),
    [string]$NdkVersion = "28.2.13676358",
    [string]$AndroidSdk = "H:\Android_SDK",
    [string]$GoRoot = "H:\tools\go",
    [switch]$NoStrip
)

$ErrorActionPreference = "Stop"

$ProjectRoot = Split-Path -Parent $PSScriptRoot
$GoSource = Join-Path $ProjectRoot "android\app\src\main\golang"
$JniLibs = Join-Path $ProjectRoot "android\app\src\main\jniLibs"
$NdkBin = Join-Path $AndroidSdk "ndk\$NdkVersion\toolchains\llvm\prebuilt\windows-x86_64\bin"

if (-not (Test-Path $NdkBin)) {
    throw "NDK toolchain not found: $NdkBin"
}

if (Test-Path (Join-Path $GoRoot "bin\go.exe")) {
    $env:GOROOT = $GoRoot
    $env:PATH = "$GoRoot\bin;$env:PATH"
}
if (-not $env:GOPROXY) { $env:GOPROXY = "https://goproxy.cn,direct" }
if (-not $env:GOSUMDB) { $env:GOSUMDB = "off" }
$env:GOOS = "android"
$env:CGO_ENABLED = "1"

$AbiMap = @{
    "arm64-v8a"   = @{ GoArch = "arm64"; Triple = "aarch64-linux-android21" }
    "arm64"       = @{ GoArch = "arm64"; Triple = "aarch64-linux-android21" }
    "armeabi-v7a" = @{ GoArch = "arm"; Triple = "armv7a-linux-androideabi21" }
    "armv7"       = @{ GoArch = "arm"; Triple = "armv7a-linux-androideabi21" }
    "x86_64"      = @{ GoArch = "amd64"; Triple = "x86_64-linux-android21" }
    "amd64"       = @{ GoArch = "amd64"; Triple = "x86_64-linux-android21" }
    "x86"         = @{ GoArch = "386"; Triple = "i686-linux-android21" }
}

# jniLibs 目录名必须是 Android ABI 名称
$JniDirMap = @{
    "arm64"       = "arm64-v8a"
    "armv7"       = "armeabi-v7a"
    "amd64"       = "x86_64"
    "x86"         = "x86"
}

$Tags = "foss with_gvisor cmfa"
if ($NoStrip) { $LdFlags = "" } else { $LdFlags = "-s -w" }

foreach ($a in $Abi) {
    if (-not $AbiMap.ContainsKey($a)) {
        throw "Unsupported abi: $a"
    }
    $info = $AbiMap[$a]
    $env:GOARCH = $info.GoArch
    $env:CC = Join-Path $NdkBin "$($info.Triple)-clang.cmd"
    $env:CXX = Join-Path $NdkBin "$($info.Triple)-clang++.cmd"

    $jniName = if ($JniDirMap.ContainsKey($a)) { $JniDirMap[$a] } else { $a }
    $outDir = Join-Path $JniLibs $jniName
    New-Item -ItemType Directory -Force -Path $outDir | Out-Null
    $out = Join-Path $outDir "libniercore.so"

    Write-Host ">>> building mihomo core for $a (GOARCH=$($info.GoArch))"
    Push-Location $GoSource
    try {
        if ($LdFlags) {
            & go build -buildmode=c-shared -tags $Tags -ldflags $LdFlags -trimpath -o $out .
        }
        else {
            & go build -buildmode=c-shared -tags $Tags -trimpath -o $out .
        }
        if ($LASTEXITCODE -ne 0) {
            throw "go build failed for $a (exit $LASTEXITCODE)"
        }
    }
    finally {
        Pop-Location
    }

    if (-not (Test-Path $out)) {
        throw "output not found: $out"
    }
    $size = [math]::Round((Get-Item $out).Length / 1MB, 1)
    Write-Host ">>> built $out ($size MB)"
}
