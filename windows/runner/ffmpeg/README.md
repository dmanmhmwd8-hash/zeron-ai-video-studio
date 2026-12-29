# Bundled FFmpeg for Windows

`flutter build windows` copies `ffmpeg.exe` and `ffprobe.exe` from this folder next
to the app executable. The app uses them for offline export and media probing
(`resolveDesktopTool` looks here first, then next to the app, then PATH).

The binaries are not committed. Fetch them before a local release build:

```powershell
powershell -ExecutionPolicy Bypass -File windows/runner/ffmpeg/fetch_ffmpeg.ps1
```

The GitHub Actions workflow `.github/workflows/windows.yml` runs the same script
on `windows-latest` before `flutter build windows --release`.
