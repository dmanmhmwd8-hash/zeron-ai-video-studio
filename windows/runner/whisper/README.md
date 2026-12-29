# Local Whisper engine for Windows

Offline speech-to-text runs `whisper-cli.exe` as a separate process. The app
looks for the engine in this order:

1. `ZERON_WHISPER_BINARY` (binary) and `ZERON_WHISPER_MODEL` (model) when set.
2. `<app folder>\whisper\whisper-cli.exe` — bundled from this folder by
   `flutter build windows` (see `windows/CMakeLists.txt`).
3. `whisper-cli.exe` next to the app executable.

The model (`ggml-tiny.bin`) is looked up next to the binary
(`<app folder>\whisper\ggml-tiny.bin`), then in the app models folder
(`<documents>\models\ggml-tiny.bin`). If the binary is installed but the model
is not, the subtitle screen shows an explicit **Download model** button; the
download is the only network access in the subtitle feature and nothing is
uploaded.

The binary, the DLLs and the model are **not committed**. Fetch them before
a local release build:

```powershell
# Engine only (the installer stays small; the user downloads the model in the app)
powershell -ExecutionPolicy Bypass -File windows/runner/whisper/fetch_whisper.ps1

# Engine plus the tiny model (~75 MB), ready to use offline
powershell -ExecutionPolicy Bypass -File windows/runner/whisper/fetch_whisper.ps1 -WithModel
```

`-ReleaseTag` / `WHISPER_RELEASE_TAG` selects another whisper.cpp release
(default `b5907`), `-ModelFile` / `WHISPER_MODEL_FILE` another ggml model
(default `ggml-tiny.bin`).

The GitHub Actions workflow `.github/workflows/windows.yml` fetches the engine
(without the model) on `windows-latest` before `flutter build windows --release`.

If neither the engine nor the model is present, the subtitle screen says so
honestly and offers the install step; it never fakes a transcript.
