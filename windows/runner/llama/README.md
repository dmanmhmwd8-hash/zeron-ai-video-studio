# Local Llama engine for Windows

Offline LLM inference runs `llama-cli.exe` as a separate process. The app
looks for the engine in this order:

1. `ZERON_LLAMA_BINARY` when set.
2. `<app folder>\\llama\\llama-cli.exe` — bundled from this folder by
   `flutter build windows` (see `windows/CMakeLists.txt`).
3. `llama-cli.exe` next to the app executable.

The GGUF model file is never downloaded automatically. The owner must
explicitly request a download (with consent) before inference can run. The
default model is a quantized Qwen3.5 4B GGUF (~3 GB); the download shows
its size and a progress bar and can be cancelled.

The binary, the DLLs and the model are **not committed**. Fetch the engine
on the build machine before a local release build:

```powershell
powershell -ExecutionPolicy Bypass -File windows/runner/llama/fetch_llama.ps1
```

`-ReleaseTag` / `LLAMA_RELEASE_TAG` / `LLAMA_RELEASE_URL` select another
llama.cpp release (default `b13810`).

The GitHub Actions workflow `.github/workflows/windows.yml` fetches the engine
on `windows-latest` before `flutter build windows --release`.

If the engine is not present, the AI director screen says so honestly and
falls back to the rule-based director; it never fakes an edit plan.
