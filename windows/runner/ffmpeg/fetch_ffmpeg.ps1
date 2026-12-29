# Downloads the FFmpeg release essentials build and copies ffmpeg.exe and
# ffprobe.exe into this folder. Needs network access; run it only on the build
# machine, never at app runtime.
$ErrorActionPreference = "Stop"
$dest = Split-Path -Parent $MyInvocation.MyCommand.Path
$version = if ($env:FFMPEG_VERSION) { $env:FFMPEG_VERSION } else { "7.1" }
$url = "https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-essentials.zip"
if ($env:FFMPEG_URL) { $url = $env:FFMPEG_URL }
$tmp = Join-Path $env:TEMP "ffmpeg-win.zip"
Write-Host "Downloading $url"
Invoke-WebRequest -Uri $url -OutFile $tmp
$extract = Join-Path $env:TEMP "ffmpeg-win-extract"
if (Test-Path $extract) { Remove-Item $extract -Recurse -Force }
Expand-Archive -Path $tmp -DestinationPath $extract -Force
foreach ($tool in @("ffmpeg.exe", "ffprobe.exe")) {
  $found = Get-ChildItem -Path $extract -Recurse -Filter $tool | Select-Object -First 1
  if (-not $found) { throw "$tool not found in the archive" }
  Copy-Item $found.FullName (Join-Path $dest $tool) -Force
  Write-Host "Bundled $tool ($([math]::Round($found.Length / 1MB, 1)) MB)"
}
