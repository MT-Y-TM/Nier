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
