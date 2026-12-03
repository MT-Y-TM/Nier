param(
  [string]$Version = "1.19.34"
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$dest = Join-Path $root "windows\runner\resources\core"
New-Item -ItemType Directory -Force $dest | Out-Null
$url = "https://github.com/MetaCubeX/mihomo/releases/download/v$Version/mihomo-windows-amd64-v$Version.zip"
$zip = Join-Path $env:TEMP "mihomo-windows-$Version.zip"
$extract = Join-Path $env:TEMP "mihomo-windows-$Version"
try {
  Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
} catch {
  Write-Host "GitHub 直连失败，尝试镜像..."
  Invoke-WebRequest -Uri "https://ghfast.top/$url" -OutFile $zip -UseBasicParsing
}
if (Test-Path $extract) { Remove-Item -Recurse -Force $extract }
Expand-Archive -Path $zip -DestinationPath $extract -Force
$exe = Get-ChildItem $extract -Filter "mihomo-windows-amd64*.exe" | Select-Object -First 1
if (-not $exe) { throw "压缩包中未找到 mihomo Windows 可执行文件" }
Copy-Item $exe.FullName (Join-Path $dest "mihomo.exe") -Force
Write-Host "已更新 $(Join-Path $dest 'mihomo.exe')"
# Geo 数据：Windows 版 mihomo 不会内置 MMDB/GeoSite，需要随绿色版一起提供，
# 否则首次启动 / 校验时会尝试从 GitHub 下载，网络不通就会导致配置失败。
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
  $url = $entry.Value
  try {
    Invoke-WebRequest -Uri $url -OutFile $target -UseBasicParsing
  } catch {
    Write-Host "GitHub 直连失败，尝试镜像下载 $($entry.Key)..."
    Invoke-WebRequest -Uri "https://ghfast.top/$url" -OutFile $target -UseBasicParsing
  }
  if ((Get-Item $target).Length -lt 1024) {
    throw "下载的 Geo 数据过小，可能无效: $target"
  }
  Write-Host "已更新 $target"
}