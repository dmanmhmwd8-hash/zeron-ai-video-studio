# Downloads the llama.cpp Windows CPU release (llama-cli.exe and its DLLs) into
# this folder. Needs network access; run it only on the build machine, never at
# app runtime. Nothing fetched here is committed: see .gitignore in this folder.
#
#   powershell -ExecutionPolicy Bypass -File windows/runner/llama/fetch_llama.ps1
#
# Environment overrides: LLAMA_RELEASE_TAG, LLAMA_RELEASE_URL.
param(
  [string]$ReleaseTag = $(if ($env:LLAMA_RELEASE_TAG) { $env:LLAMA_RELEASE_TAG } else { "b13810" })
)
$ErrorActionPreference = "Stop"
$dest = Split-Path -Parent $MyInvocation.MyCommand.Path
$url = if ($env:LLAMA_RELEASE_URL) { $env:LLAMA_RELEASE_URL } else { "https://github.com/ggml-org/llama.cpp/releases/download/$ReleaseTag/llama-$ReleaseTag-bin-win-cpu-x64.zip" }
$tmp = Join-Path $env:TEMP "llama-win-$ReleaseTag.zip"
Write-Host "Downloading $url"
Invoke-WebRequest -Uri $url -OutFile $tmp
$extract = Join-Path $env:TEMP "llama-win-extract"
if (Test-Path $extract) { Remove-Item $extract -Recurse -Force }
Expand-Archive -Path $tmp -DestinationPath $extract -Force
$copied = 0
foreach ($file in Get-ChildItem -Path $extract -Recurse -File | Where-Object { $_.Name -eq "llama-cli.exe" -or $_.Extension -eq ".dll" }) {
  Copy-Item $file.FullName (Join-Path $dest $file.Name) -Force
  $copied++
}
if (-not (Test-Path (Join-Path $dest "llama-cli.exe"))) { throw "llama-cli.exe not found in the archive" }
Write-Host "Bundled llama-cli.exe and $($copied - 1) DLL(s)"
