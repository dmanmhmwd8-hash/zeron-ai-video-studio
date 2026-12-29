# Push to GitHub and build the Windows installer

This file is for the owner. It lists the exact commands to push the project and
to get the Windows installer. Never commit a token. Keep the token in the
`GITHUB_TOKEN` environment variable only.

The repository is `https://github.com/dmanmhmwd8-hash/zeron-ai-video-studio`.
The token needs **Contents** and **Workflows** permission on this repository.

## 1. Check the token and the tracked files

```bash
cd /path/to/zeron-ai-video-studio
test -n "$GITHUB_TOKEN" && echo "token present" || echo "token missing"

# Must print nothing:
git ls-files | grep -Ei '(^|/)(\.env|.*\.env|key\.properties|.*\.jks|.*\.keystore|google-services\.json|GoogleService-Info\.plist|.*\.pem|.*\.p12|.*\.mobileprovision|secrets\..*)$'

# Must print nothing (ffmpeg.exe, whisper-cli.exe, DLLs, ggml models are never tracked):
git ls-files | grep -Ei '\.(exe|dll|zip|bin|gguf|so|dylib|msi)$'
```

## 2. Push `windows-desktop` and `main`

The token goes into an HTTP header, not into the remote URL and not into
`.git/config`. The `extraheader` applies to this one command only.

```bash
AUTH="AUTHORIZATION: basic $(printf 'x-access-token:%s' "$GITHUB_TOKEN" | base64 -w0)"

# Feature branch:
git -c http.extraheader="$AUTH" push origin windows-desktop:windows-desktop

# main (creates it from windows-desktop the first time; later pushes update it):
git -c http.extraheader="$AUTH" push origin windows-desktop:main

unset AUTH
```

Set `main` as the default branch once (or in the repository Settings → General →
Default branch):

```bash
curl -sS -X PATCH \
  -H "Authorization: Bearer $GITHUB_TOKEN" \
  -H "Accept: application/vnd.github+json" \
  https://api.github.com/repos/dmanmhmwd8-hash/zeron-ai-video-studio \
  -d '{"default_branch":"main"}'
```

Check what landed on GitHub:

```bash
GIT_TERMINAL_PROMPT=0 git ls-remote --heads origin
```

If a token was typed into a shell by mistake, clear the shell history after
(`history -c` or close the terminal).

## 3. Start or watch the Windows workflow

`.github/workflows/windows.yml` runs on `windows-latest`. It starts by itself on
every push to `windows-desktop` or `main`. It can also be started by hand:

- In the browser: **Actions → Windows desktop build → Run workflow → branch
  `windows-desktop` → Run workflow**.
- With the API:

```bash
curl -sS -X POST \
  -H "Authorization: Bearer $GITHUB_TOKEN" \
  -H "Accept: application/vnd.github+json" \
  https://api.github.com/repos/dmanmhmwd8-hash/zeron-ai-video-studio/actions/workflows/windows.yml/dispatches \
  -d '{"ref":"windows-desktop"}'
```

Watch the newest run:

```bash
curl -sS -H "Authorization: Bearer $GITHUB_TOKEN" \
  "https://api.github.com/repos/dmanmhmwd8-hash/zeron-ai-video-studio/actions/workflows/windows.yml/runs?per_page=1"
```

The workflow does these steps: `flutter pub get`, `flutter analyze`,
`flutter test`, downloads `ffmpeg.exe` / `ffprobe.exe`
(`windows/runner/ffmpeg/fetch_ffmpeg.ps1`), downloads `whisper-cli.exe` and its
DLLs (`windows/runner/whisper/fetch_whisper.ps1`), `flutter build windows
--release`, checks the bundled tools, installs Inno Setup, builds
`windows\installer\zeron_setup.iss`, and uploads two artifacts.

## 4. Download the installer

Open the green run at
`https://github.com/dmanmhmwd8-hash/zeron-ai-video-studio/actions/workflows/windows.yml`
(or the run URL reported with the result). On the run page scroll to
**Artifacts** and download:

- `zeron-windows-installer` — contains
  `ZERON-AI-Video-Studio-1.0.0-setup.exe`, the installer (Inno Setup).
- `zeron-windows-portable` — the complete portable folder
  (`zeron_ai_video_studio.exe`, `ffmpeg.exe`, `ffprobe.exe`, `whisper\`, DLLs,
  `data\`). Unzip and run `zeron_ai_video_studio.exe`.

With the API:

```bash
RUN_ID=<run id>
curl -sSL -H "Authorization: Bearer $GITHUB_TOKEN" \
  -o artifacts.zip \
  "https://api.github.com/repos/dmanmhmwd8-hash/zeron-ai-video-studio/actions/runs/$RUN_ID/artifacts/$(curl -sS -H "Authorization: Bearer $GITHUB_TOKEN" "https://api.github.com/repos/dmanmhmwd8-hash/zeron-ai-video-studio/actions/runs/$RUN_ID/artifacts" | python3 -c "import json,sys; print([a['id'] for a in json.load(sys.stdin)['artifacts'] if a['name']=='zeron-windows-installer'][0])")"
```

The installer needs Windows x64. Unsigned builds show the SmartScreen warning
("Windows protected your PC" → More info → Run anyway) until the owner signs
the installer with a code-signing certificate.
