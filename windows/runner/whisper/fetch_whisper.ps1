# Downloads the whisper.cpp Windows release (whisper-cli.exe and its DLLs) into
# this folder. With -WithModel it also downloads the ggml model there.
# Needs network access; run it only on the build machine, never at app runtime.
# Nothing fetched here is committed: see .gitignore in this folder.
#
#   powershell -ExecutionPolicy Bypass -File windows/runner/whisper/fetch_whisper.ps1
#   powershell -ExecutionPolicy Bypass -File windows/runner/whisper/fetch_whisper.ps1 -WithModel
#
# Environment overrides: WHISPER_RELEASE_TAG, WHISPER_WITH_MODEL=1, WHISPER_MODEL_FILE.
param(
  [string]$ReleaseTag = $(if ($env:WHISPER_RELEASE_TAG) { $env:WHISPER_RELEASE_TAG } else { "b5907" }),
  [string]$ModelFile = $(if ($env:WHISPER_MODEL_FILE) { $env:WHISPER_MODEL_FILE } else { "ggml-large-v3-turbo-q5_0.bin" }),
  [switch]$WithModel
)
$ErrorActionPreference = "Stop"
$dest = Split-Path -Parent $MyInvocation.MyCommand.Path
$url = "https://github.com/ggml-org/whisper.cpp/releases/download/$ReleaseTag/whisper-bin-x64.zip"
$tmp = Join-Path $env:TEMP "whisper-win-$ReleaseTag.zip"
Write-Host "Downloading $url"
Invoke-WebRequest -Uri $url -OutFile $tmp
$extract = Join-Path $env:TEMP "whisper-win-extract"
if (Test-Path $extract) { Remove-Item $extract -Recurse -Force }
Expand-Archive -Path $tmp -DestinationPath $extract -Force
$release = Join-Path $extract "Release"
if (-not (Test-Path $release)) { throw "Release folder not found in the whisper.cpp archive" }
$copied = 0
foreach ($file in Get-ChildItem -Path $release -File | Where-Object { $_.Name -eq "whisper-cli.exe" -or $_.Extension -eq ".dll" }) {
  Copy-Item $file.FullName (Join-Path $dest $file.Name) -Force
  $copied++
}
if (-not (Test-Path (Join-Path $dest "whisper-cli.exe"))) { throw "whisper-cli.exe not found in the archive" }
Write-Host "Bundled whisper-cli.exe and $($copied - 1) DLL(s)"
if ($WithModel -or $env:WHISPER_WITH_MODEL -eq "1") {
  $modelUrl = if ($env:WHISPER_MODEL_URL) { $env:WHISPER_MODEL_URL } else { "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/$ModelFile" }
  $modelPath = Join-Path $dest $ModelFile
  Write-Host "Downloading $modelUrl"
  Invoke-WebRequest -Uri $modelUrl -OutFile $modelPath
  Write-Host "Saved $ModelFile ($([math]::Round((Get-Item $modelPath).Length / 1MB, 1)) MB)"
}
