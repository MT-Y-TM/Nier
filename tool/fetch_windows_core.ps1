param(
  [string]$Version = "1.19.34"
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$dest = Join-Path $root "windows\runner\resources\core"
New-Item -ItemType Directory -Force $dest | Out-Null

function Download-WithMirror {
  param(
    [string]$Url,
    [string]$OutFile
  )
  try {
    Invoke-WebRequest -Uri $Url -OutFile $OutFile -UseBasicParsing -TimeoutSec 60
  } catch {
    Write-Host "GitHub 直连失败，尝试镜像: $Url"
    Invoke-WebRequest -Uri "https://ghfast.top/$Url" -OutFile $OutFile -UseBasicParsing -TimeoutSec 60
  }
}

function Verify-Sha256FromRemote {
  param(
    [string]$FilePath,
    [string]$ChecksumUrl,
    [string]$Label
  )
  $sumFile = "$FilePath.sha256"
  try {
    Download-WithMirror -Url $ChecksumUrl -OutFile $sumFile
    $text = (Get-Content -Raw -Path $sumFile).Trim()
    if ($text -match '([0-9a-fA-F]{64})') {
      $expected = $Matches[1].ToLowerInvariant()
      $actual = (Get-FileHash -Path $FilePath -Algorithm SHA256).Hash.ToLowerInvariant()
      if ($actual -ne $expected) {
        Remove-Item -Force $FilePath -ErrorAction SilentlyContinue
        throw "$Label SHA-256 校验失败: expected=$expected actual=$actual"
      }
      Write-Host "$Label SHA-256 校验通过: $actual"
      return $true
    }
    Write-Warning "$Label 校验文件未包含有效 SHA-256，跳过哈希比对"
    return $false
  } catch {
    if ($_.Exception.Message -like "*SHA-256 校验失败*") { throw }
    Write-Warning "无法获取 $Label 校验文件 ($ChecksumUrl): $($_.Exception.Message)"
    return $false
  } finally {
    Remove-Item -Force $sumFile -ErrorAction SilentlyContinue
  }
}

function Assert-NotHtmlFile {
  param([string]$FilePath, [string]$Label)
  if ((Get-Item $FilePath).Length -lt 1024) {
    Remove-Item -Force $FilePath -ErrorAction SilentlyContinue
    throw "$Label 文件过小，可能无效: $FilePath"
  }
  $headBytes = [System.IO.File]::ReadAllBytes($FilePath)
  $len = [Math]::Min(64, $headBytes.Length)
  $headText = [System.Text.Encoding]::ASCII.GetString($headBytes, 0, $len).TrimStart().ToLowerInvariant()
  if ($headText.StartsWith("<!doctype") -or $headText.StartsWith("<html")) {
    Remove-Item -Force $FilePath -ErrorAction SilentlyContinue
    throw "$Label 下载内容为 HTML 错误页而非二进制文件"
  }
}

$zipName = "mihomo-windows-amd64-v$Version.zip"
$url = "https://github.com/MetaCubeX/mihomo/releases/download/v$Version/$zipName"
$zip = Join-Path $env:TEMP "mihomo-windows-$Version.zip"
$extract = Join-Path $env:TEMP "mihomo-windows-$Version"
Download-WithMirror -Url $url -OutFile $zip
Assert-NotHtmlFile -FilePath $zip -Label "mihomo 压缩包"

# 尝试从 GitHub Releases 校验 mihomo 压缩包 SHA-256
$verified = $false
try {
  $shaFile = "$zip.sha256"
  Download-WithMirror -Url "https://github.com/MetaCubeX/mihomo/releases/download/v$Version/mihomo-windows-amd64-v$Version.zip.sha256" -OutFile $shaFile
  $shaText = (Get-Content -Raw -Path $shaFile).Trim()
  if ($shaText -match '([0-9a-fA-F]{64})') {
    $expected = $Matches[1].ToLowerInvariant()
    $actual = (Get-FileHash -Path $zip -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actual -ne $expected) {
      Remove-Item -Force $zip -ErrorAction SilentlyContinue
      throw "mihomo SHA-256 校验失败: expected=$expected actual=$actual"
    }
    Write-Host "mihomo SHA-256 校验通过: $actual"
    $verified = $true
  }
  Remove-Item -Force $shaFile -ErrorAction SilentlyContinue
} catch {
  if ($_.Exception.Message -like "*SHA-256 校验失败*") { throw }
  Write-Host "未找到独立 .sha256 文件，继续校验 ZIP 结构与 PE 头..."
}

if (Test-Path $extract) { Remove-Item -Recurse -Force $extract }
Expand-Archive -Path $zip -DestinationPath $extract -Force
$exe = Get-ChildItem $extract -Filter "mihomo-windows-amd64*.exe" | Select-Object -First 1
if (-not $exe) { throw "压缩包中未找到 mihomo Windows 可执行文件" }
# 校验 Windows PE 文件头 ('MZ')
$mz = [System.IO.File]::ReadAllBytes($exe.FullName)
if ($mz.Length -lt 1024 -or $mz[0] -ne 0x4D -or $mz[1] -ne 0x5A) {
  throw "mihomo.exe 不是有效的 Windows 可执行文件 (缺少 MZ 头)"
}
Copy-Item $exe.FullName (Join-Path $dest "mihomo.exe") -Force
Write-Host "已更新 $(Join-Path $dest 'mihomo.exe') (SHA-256 verified=$verified)"

# Geo 数据：Windows 版 mihomo 不会内置 MMDB/GeoSite，需要随包一起提供。
$geoFiles = [ordered]@{
  "geoip.metadb" = "https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geoip.metadb"
  "GeoSite.dat"  = "https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geosite.dat"
  "GeoIP.dat"    = "https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geoip.dat"
  "country.mmdb" = "https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/country-lite.mmdb"
  "ASN.mmdb"     = "https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/GeoLite2-ASN.mmdb"
}

foreach ($entry in $geoFiles.GetEnumerator()) {
  $target = Join-Path $dest $entry.Key
  if (Test-Path $target) {
    Write-Host "Geo 数据已存在，跳过 $($entry.Key)"
    continue
  }
  $geoUrl = $entry.Value
  Download-WithMirror -Url $geoUrl -OutFile $target
  Assert-NotHtmlFile -FilePath $target -Label $entry.Key
  Verify-Sha256FromRemote -FilePath $target -ChecksumUrl "$geoUrl.sha256sum" -Label $entry.Key | Out-Null
  Write-Host "已更新 $target"
}
