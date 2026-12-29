# ZERON AI VIDEO STUDIO

Professional Editing. Powered by Intelligence.
رؤيتك. إنتاج بالذكاء الاصطناعي.

Flutter app (Android + iOS), dark theme with a violet accent, Arabic first (RTL) and English (LTR).
This repository contains **Phase 1: the foundation** and **Phase 2: on-device media engine + editing workspace**. It is local-first: nothing needs a network at runtime.

## What Phase 1 includes

| Area | What is real |
| --- | --- |
| Onboarding | 3 pages, shown once, the choice is persisted |
| Home dashboard | Recent projects, new project, import media (asks which project), library, settings |
| New project | Name, aspect ratio (9:16, 16:9, 1:1, 4:5, 21:9, custom), fps, resolution preset; validated; writes `project.json` |
| Project overview | Project facts, media list with real metadata, rename, remove media, import media |
| Media import | Real pickers for video / image / audio, runtime permission handling, copy or reference mode, metadata, thumbnails, SHA-256 checksum, progress, per-file failures, visible errors |
| Project library | Search, open, rename, duplicate, delete, damaged-project handling |
| Settings | Language (Arabic / English), accent (violet / blue / cyan), storage usage, permission status, privacy note, delete all data |
| Engines | Abstract interfaces only for later phases (no fake implementations, no placeholder screens) |

Later-phase routes (timeline, AI director, AI tools, effects, audio, subtitles, color grading, export) are declared in `AppRoutes` but **not registered** in the router.

## What Phase 2 adds

| Area | What is real |
| --- | --- |
| Media engine (`lib/engines/`) | Real FFmpeg/ffprobe on device: probe, frame and filmstrip extraction, waveform peaks (isolate), cancellable trim/transcode with real progress, low-res proxies. `FFmpegKitRunner` on Android/iOS (`ffmpeg_kit_flutter_new_min_gpl`), `ProcessFfmpegRunner` on desktop |
| Timeline engine (`lib/timeline/`) | Pure-Dart multi-track resolver, commands with undo/redo history, snapping, durations, ripple/split/move/trim operations |
| Editing workspace (`lib/features/editor/`) | Reached from Project Overview. Real video preview at the playhead (play/pause, frame step, seek, time readout, mute, fullscreen) through `video_player`; image and text clips composited over it; multi-track custom-painted timeline with ruler, draggable playhead, zoom, track headers (type icon, mute/solo/lock), clip blocks with thumbnail strip and waveform, drag to move, handle drag to trim, tap/long-press to select, pinch to zoom |
| Edits | Add project media, add audio/image/text tracks, add text clip, split, delete, duplicate, clip settings (speed, volume, opacity, text, enabled), duplicate/move/remove track, undo/redo buttons |
| Autosave | Every edit is debounced and saved through the project repository; reopening restores the exact timeline |
| Proxy preview | Sources above 1280 px or 6000 kbps get a cached 960 px proxy (`projects/<id>/proxies/`), played in the preview, with a "Proxy preview" badge; originals play when no proxy is needed |
| Preview compositing (live) | Base video clip (single decoder), image clips (transform/crop/opacity), text and subtitle clips. Not live: video on secondary/PiP tracks, audio-track playback, effects, colour/keyframes — these are export-time work |
| Localization | All new strings in English and Arabic ARB files; RTL chrome with the timeline axis pinned left-to-right |

FFmpeg binding: `ffmpeg_kit_flutter_new_min_gpl: ^4.0.2` (maintained fork of the retired ffmpeg-kit; Android AAR `com.antonkarpenko:ffmpeg-kit-min-gpl:3.0.1`, iOS SPM xcframeworks `sk3llo/ffmpeg_kit_flutter` release `9.1.1-min-gpl`). Native builds could not be run in the sandbox (no Android SDK or Xcode); the desktop and test runs use the real `ffmpeg`/`ffprobe` executables.

## Run

Requirements: Flutter 3.50+ (Dart 3.14+), Android SDK or Xcode.

```bash
flutter pub get
flutter gen-l10n          # only after editing lib/l10n/*.arb (also runs on pub get)
flutter run               # on a connected Android or iOS device / emulator
```

Checks:

```bash
flutter analyze
flutter test
```

The test suite uses fakes for platform plugins and small real media files in `test/fixtures/`
(encoded with ffmpeg). No device is needed.

## Project structure

```
lib/
  main.dart, bootstrap.dart, app.dart     composition root, providers, MaterialApp.router
  core/
    routing/      AppRoutes (all paths), app_router.dart (Phase 1 routes only)
    storage/      StorageManager: root, project folders, usage, deletion, path safety
    theme/        colors, accents, spacing/radius/motion tokens, dark ThemeData
    utils/        id generator, formatters, atomic file write
    widgets/      Zeron logo, ContentFrame, buttons, chips, cards, message panels
  features/
    splash/ onboarding/ settings/          screens + settings store
    projects/
      domain/     Project, settings, export settings, MediaSource, timeline models,
                  ProjectCodec (schemaVersion + migrations), validation
      data/       ProjectRepository (JSON files), ProjectAutosaver (debounced, serialized)
      application/ ProjectListController, ProjectDetailController
      presentation/ screens + widgets
    media/
      domain/     picked file, supported types
      data/       MediaPicker, MediaPermissionGate (file_picker, permission_handler)
      probe/      MediaProber: IsoBmffProbe (MP4/MOV/M4A), ImageHeaderProbe,
                  CompositeMediaProber, VideoPlayerProber (fallback)
      thumbnails/ ThumbnailGenerator (video frame, image resize in an isolate)
      application/ MediaImportEngine
  engines/        abstract contracts for later phases
  l10n/           app_en.arb, app_ar.arb, generated/
```

State: `provider` (ChangeNotifier controllers). Routing: `go_router`. UI imports come from
`package:material_ui/material_ui.dart`; icons come from `material_symbols_icons`.

## Storage layout

Everything lives in the app documents directory, never in the temp or cache directory:

```
<documents>/zeron_studio/
  projects/
    <projectId>/
      project.json
      media/<mediaId>.<ext>          copied files
      thumbnails/<mediaId>.jpg       generated previews
```

- Project ids are validated (`[A-Za-z0-9_-]`, max 80 characters). Every path from a project file is resolved
  inside the project folder; `..`, absolute paths and other escapes are rejected.
- `project.json` is written atomically: write to `project.json.tmp`, flush, rename over the old file.
- Media files are streamed in chunks, never loaded fully into memory. A failed import removes its partial file.
- Reference mode keeps the original file in place and stores `storageMode: "reference"` with
  `path: ""` and `originalPath`. Sources without a local file path (content URIs) are always copied.
- Old thumbnails and copied media of removed items are deleted; a missing reference file is shown as missing,
  not hidden.

## Project JSON (`schemaVersion: 1`)

```jsonc
{
  "schemaVersion": 1,
  "id": "p_...",
  "name": "حملة الصيف",
  "createdAt": "2026-01-01T10:00:00.000Z",   // all timestamps are UTC ISO-8601
  "updatedAt": "2026-01-01T10:05:00.000Z",
  "lastOpenedAt": "2026-01-01T10:05:00.000Z", // or null
  "settings": {
    "aspectRatio": { "width": 16, "height": 9 },
    "fps": 30,
    "resolution": { "width": 1920, "height": 1080, "preset": "p1080" }
  },
  "exportSettings": { "width": 1920, "height": 1080, "fps": 30, "format": "mp4", "videoCodec": "h264", "bitrateKbps": null, "includeAudio": true },
  "mediaSources": [
    {
      "id": "m_...", "name": "clip.mp4", "type": "video", "storageMode": "copy",
      "path": "media/m_....mp4", "originalPath": "/…/clip.mp4",
      "sizeBytes": 2048, "durationMs": 1200, "width": 160, "height": 120, "fps": 25.0,
      "hasAudio": true, "checksum": "<sha256 or null>", "thumbnailPath": "thumbnails/m_....jpg",
      "codec": "avc1", "importedAt": "2026-01-01T10:00:10.000Z", "extra": {}
    }
  ],
  "tracks": [ /* video / audio / text tracks with clips, keyframes, effects */ ],
  "extensions": { /* reserved maps: effects, transitions, keyframes, color, audio, textStyles, subtitleStyles */ }
}
```

- `settings.resolution` uses the short-edge preset (480 / 720 / 1080 / 1440 / 2160); the other edge follows
  the aspect ratio and is rounded to an even number. A preset that fits the ratio exactly stores `"preset": "custom"`.
- Timeline models (`tracks`, clips, effects, transitions, keyframes, color, text and subtitle styles) are
  complete, typed and versioned now so later phases can fill them without a schema break. Phase 1 leaves them empty.
- Every model has `fromJson` / `toJson` with typed errors (`ProjectFormatException` with a JSON path) and
  domain validation (`project_validation.dart`).

### Schema migrations

`ProjectCodec.currentSchemaVersion` is `1`. To change the schema:

1. Bump `currentSchemaVersion`.
2. Add a `ProjectMigration` with `fromVersion = old`, `toVersion = old + 1` and register it in the codec.
3. Decoding upgrades old files step by step before `Project.fromJson` runs.

Files with a newer `schemaVersion` throw `ProjectSchemaVersionException` and are shown as unreadable
(they can still be deleted from the library). Never edit a shipped migration.

## Media import pipeline

`MediaImportEngine.importFiles` runs per file: copy (streamed, atomic temp file) → probe → thumbnail →
checksum → assemble `MediaSource`. Progress is reported per stage; one failed file never cancels the others.

- Probes read only what they need: `IsoBmffProbe` parses the `moov` box (duration, coded size with rotation,
  fps from `stts`, codec, audio track); `ImageHeaderProbe` reads PNG/JPEG/GIF/BMP/WebP headers;
  `VideoPlayerProber` is the fallback for other containers (e.g. MKV, WebM).
- Thumbnails: `fc_native_video_thumbnail` for video and audio artwork, `package:image` resize for images
  (off the UI isolate).
- SHA-256 is computed by streaming, and skipped above `maxChecksumBytes` (2 GiB) with `checksum: null`.
- `hasAudio` for videos is `true` when the container cannot tell.

## Localization

- All visible strings are in `lib/l10n/app_en.arb` and `lib/l10n/app_ar.arb`. Add new keys to both files, then run
  `flutter gen-l10n`.
- Arabic is the first locale; text direction follows the locale. The chosen language is saved in
  SharedPreferences and applied immediately.
- Fonts: IBM Plex Sans Arabic (SIL OFL, `assets/fonts/OFL.txt`) is bundled so Arabic renders the same on
  every device and offline.

## Permissions

- Requested only when the user imports media, never at launch.
- Android (`AndroidManifest.xml`): `READ_MEDIA_VIDEO`, `READ_MEDIA_IMAGES`, `READ_MEDIA_AUDIO`,
  `READ_MEDIA_VISUAL_USER_SELECTED` (Android 14+ partial access), `READ_EXTERNAL_STORAGE` capped at SDK 32.
- iOS (`Info.plist`): `NSPhotoLibraryUsageDescription`, `NSAppleMusicUsageDescription`; the app opens
  documents in place and shares its folder through the Files app.
- Denied or permanently denied access shows a clear message with an "Open settings" action.
- The picker itself uses the system document picker, so user-selected files work without granting library access.

## Later phases and where they plug in

Contracts in `lib/engines/`:

| Engine | Later phase |
| --- | --- |
| `MediaAnalyzer` | deeper analysis (scenes, silence, beats) |
| `TimelineEngine` | timeline editing, trims, splits, ripple edits |
| `VideoProcessingEngine` | transcoding, cropping, speed, compositing |
| `AudioEngine` | mixing, ducking, music, voice |
| `SubtitleEngine` | transcription, subtitle editing, burn-in |
| `EffectsEngine` | filters, transitions, overlays |
| `RenderingEngine` | preview renderer and frame pipeline |
| `ExportEngine` | final export jobs and presets |
| `AiDirector`, `AiCommandInterpreter` | AI editing plans and natural-language commands |

To add a phase: implement the needed engine(s), create its screen under `features/<phase>/`, add its
strings to both ARB files, register its path from `AppRoutes` in `app_router.dart`, and link it from the
project overview. The project JSON already has fields for these features.

## Known limits of Phase 1

- No Android keystore release signing or iOS distribution profile is configured yet
  (`android/app/build.gradle.kts` still uses the debug signing config).
- Built and tested on the Flutter test runner only; no APK/IPA or on-device run was verified here.
- HEIC/HEIF images are not imported.
- Reference mode is not used for sources without a local file path (they are copied and a notice is shown).
- Probe data is best effort: some containers (MKV, WebM, AVI) rely on the platform player and may return
  `null` fields.

## Phase 3 — edit tools and the export engine

Everything in Phase 3 runs offline on the device. There are no network calls, no cloud render and no
telemetry. The export uses the local FFmpeg bridge (`ProcessFfmpegRunner` on desktop, `FFmpegKitRunner`
on Android and iOS) through the existing `FfmpegRunner` interface.

### Edit tools support matrix

| Tool | Live preview | Export | Notes |
|---|---|---|---|
| Trim (handles + precise sheet with numeric in/out and frame step) | Yes | Yes | Source mapping keeps `startInSourceMs` and speed. |
| Split at playhead / split all tracks / ripple delete / lift delete | Yes | Yes | All are undoable timeline commands. |
| Speed 0.25x–4x with pitch preserve or change | Player rate in preview | Yes | Export uses `atempo` for preserve and `asetrate` + `atempo` for change. The timeline length is recalculated. |
| Transform (position, uniform scale, rotation, flip) | Yes | Yes | Draggable box in the preview moves the selected clip. Crop shows in preview and export. |
| Crop presets 9:16, 1:1, 4:5, 16:9 | Yes | Yes | |
| Colour: exposure, contrast, saturation, temperature, tint | Yes (colour matrix) | Yes (`eq`, `colorbalance`) | Export maps exposure to `eq` brightness/gamma. |
| Colour: sharpness, vignette | Badge only ("Simplified preview") | Yes (`unsharp`, `vignette`) | The preview shows the badge when these are set. |
| Colour: highlights, shadows, vibrance, fade, LUT | Not previewed | Not rendered | Stored in the model, reserved for a later phase. A warning is written into the render plan. |
| Transitions: cross-dissolve, fade to black, slide, wipe, zoom | Badge ("Transition — shown in export") | Yes (`xfade`) | Duration is clamped to both clips, minimum 100 ms. Clips never move: the transition plays over the first part of the incoming clip. |
| Keyframes on transform, opacity, volume, colour (linear, ease in/out, step) | Transform, opacity, volume and the preview colour part are evaluated live | Yes | The preview is smooth; the export is stepped per keyframe segment (see limits). |
| Colour presets (warm, cool, vivid, black and white, cinematic, faded) | Yes / badge | Yes | They are plain `ColorAdjustments` values, no LUT files. |

### Export support matrix (verified by running FFmpeg 7.0.2 locally through `ProcessFfmpegRunner`)

| Container / codecs | Status | Verified |
|---|---|---|
| MP4 · H.264 + AAC | Supported | Real export test: 640x360 @ 30 fps, two clips, cross-dissolve, image layer, text burn-in, colour, keyframes, speed audio; output checked with ffprobe (duration, resolution, audio stream). |
| MP4 · HEVC + AAC (`-tag:v hvc1`) | Supported | Real export test, 480x270 @ 24 fps, output probed. |
| WebM · VP9 + Opus | Supported | Real export test, 320x180 @ 24 fps, output probed. |
| MP4/MOV/MKV with AV1, H.264 in WebM, Opus in MP4, anything else | Rejected | `unsupported_export` before FFmpeg starts. |

Settings: long edge 480, 720, 1080, 1440, 2160 (even dimensions from the project aspect ratio);
fps 24, 25, 30, 50, 60; quality draft/standard/high/maximum (CRF + speed preset); video bitrate auto or
explicit; include audio on/off. Only the combinations above were really encoded. No phone or emulator
was available here, so native `FFmpegKitRunner` on Android/iOS is not verified.

### Export pipeline

- Filter graph is built by `lib/render/filter_graph.dart` from the plan in `lib/render/render_plan.dart`.
- Every visual clip becomes a canvas-sized RGBA stream: `trim,setpts,fps,format=rgba,scale
  (force_original_aspect_ratio=decrease),[hflip/vflip],scale (transform),rotate,colour chain`, then is
  overlaid on a transparent canvas with `overlay=x='(W-w)/2+PX*W':y='(H-h)/2+PY*H'` and converted to
  `yuva420p`. Layers are overlaid bottom to top with `enable='between(t,start,end)'`.
- Clips joined by a transition are chained with `tpad=stop_mode=clone:stop_duration=D` and
  `xfade=transition=NAME:duration=D:offset=…` (fade, fadeblack, slideleft, wipeleft, zoomin).
- Audio: `atrim,asetpts`, speed (`atempo` chain, or `asetrate` + `atempo` to change pitch), `volume`,
  `adelay=start:all=1`, mixed with `amix=inputs=N:normalize=0:duration=longest`, then `apad,atrim` to the
  timeline duration. Mute, solo and clip volume are respected. Ducking fields exist in the model only.
- Progress comes only from FFmpeg (`out_time_us` from `-progress pipe:1`). A job shows an
  indeterminate state until the first FFmpeg timestamp.
- Jobs live in `ExportJobManager` outside the widget tree and are saved to
  `<app documents>/zeron_studio/cache/export_jobs.json`. Output files go to
  `<app documents>/zeron_studio/exports/`, written to a `.part` file and renamed on success.
  When the app is closed the FFmpeg process stops; on the next start that job is shown as
  "Interrupted". There is no background execution after the app is killed.
- Share copies the file path to the clipboard and asks the user to share the file from the files app.
  Play opens the exported file in an in-app `video_player` dialog.

### Phase 3 limits

- The local FFmpeg build has no `drawtext` and no system fonts. Text and subtitle burn-in is done by
  rasterizing the text layer to a transparent PNG with Flutter's `TextPainter` (Arabic shaping comes
  from the app font `IBMPlexSansArabic`) and overlaying it as an image input.
- Keyframes in the export are evaluated per constant segment between keyframe times (stepped), while
  the preview evaluates them smoothly at the playhead.
- Only the base video track is decoded live in the preview; video clips on upper tracks, transitions
  and the export-only colour adjustments show a badge and are rendered by the export only.
- The preview colour approximation is a colour matrix; numbers can differ slightly from the FFmpeg
  `eq` / `colorbalance` result.
- Video clips on the timeline use the media file directly; proxies are not used by the export.

## Phase 4: Windows desktop target

Branch: `windows-desktop`. The mobile (Android/iOS) work stays on `mobile-android-ios`
at `c31653d`. Phases 1-3 are unchanged, and the mobile `FFmpegKitRunner` stays behind
its platform check in `lib/bootstrap.dart`.

### Windows platform and desktop UI

- `windows/` runner: window title `ZERON AI Video Studio`, start size 1440x900, minimum
  window size 1024x640 (`WM_GETMINMAXINFO`).
- `zeron/window` method channel (runner and `lib/core/platform/window_channel.dart`):
  `setTitle` sets the title from the project name; `dropFiles` sends files dropped on the
  window; `chooseSavePath` opens the native Save dialog (`GetSaveFileNameW`).
- Desktop UI turns on with `isDesktopUi` (Windows only; tests can set `desktopUiOverride`),
  so Linux widget tests and mobile keep the touch layout.
- Menu bar (`DesktopMenuBar`): File (add media, export), Edit (undo, redo, split, split all,
  duplicate, delete, lift delete, clip tools), View (play/pause, zoom in/out/reset, full
  screen). Material menus give hover and focus highlight.
- Right-click on the timeline opens a context menu for split, split all, duplicate, delete,
  lift delete and clip tools. Keys marked with `_` show their shortcut in the menu.
- Keyboard shortcuts: Ctrl+Z undo, Ctrl+Shift+Z / Ctrl+Y redo, Ctrl+K or Ctrl+B split,
  Ctrl+Shift+K split all, Ctrl+D duplicate, Delete ripple delete, Shift+Delete lift delete,
  Space play/pause, Ctrl+= / Ctrl+- / Ctrl+0 zoom, Ctrl+E export, Ctrl+T clip tools, F11 full
  screen.
- Resizable panels: drag the divider (`editorPanelResizer`) between the preview and the
  timeline; the pointer shows the column resize cursor.
- Native dialogs: import uses `file_picker` (`FilePicker.pickFiles`); export output uses
  the Windows Save dialog. On other desktop hosts it falls back to a folder picker.
- Media files dropped on the window are grouped by extension (`mediaTypeForPath`) and
  imported through the normal import path on the media import screen.

### Bundled FFmpeg (offline export)

- `windows/runner/ffmpeg/fetch_ffmpeg.ps1` downloads the FFmpeg release essentials build
  and copies `ffmpeg.exe` and `ffprobe.exe` into `windows/runner/ffmpeg/`.
- The `.exe` files are never committed (`windows/runner/ffmpeg/.gitignore` has `*.exe`).
- `windows/CMakeLists.txt` installs both `.exe` files next to the app executable when they
  exist. CMake is a build-time step; the app does not download anything at runtime.
- `resolveDesktopTool` in `lib/core/platform/desktop_support.dart` looks for
  `<exe dir>/ffmpeg/ffmpeg.exe`, then `<exe dir>/ffmpeg.exe`, then falls back to `ffmpeg` on
  PATH. The desktop runner uses this order for export and probing.

### Installer and CI

- `windows/installer/zeron_setup.iss` is an Inno Setup script. It packages
  `build\windows\x64\runner\Release\*` (app, DLLs, data, bundled FFmpeg) into
  `build\installer\ZERON-AI-Video-Studio-1.0.0-setup.exe` (version from `ZERON_VERSION`).
- `.github/workflows/windows.yml` runs on `windows-latest` on push to `windows-desktop` or
  `main`, on pull requests that touch `windows/**`, and by manual `workflow_dispatch`. Steps:
  Flutter stable, `pub get`, `analyze`, `test`, fetch FFmpeg, `flutter build windows
  --release`, check that `ffmpeg.exe`, `ffprobe.exe` and the app `.exe` are in the release
  folder, install Inno Setup with Chocolatey, compile the installer, upload the portable
  folder and the installer `.exe` as artifacts.

### What is verified and what is not

- Verified on this Linux host: `flutter analyze` is clean; `flutter test` passes (Phases 1-3
  plus `test/phase4_windows_test.dart`). The desktop UI (menu bar, resizer, context menu,
  zoom shortcuts) runs in widget tests with `desktopUiOverride = true`. The desktop tool
  lookup, shortcut map and dropped-file media types have unit tests. The workflow YAML
  parses cleanly.
- Not verified: there is no Windows toolchain on this host (`flutter build windows`,
  MSVC/CMake compile of the runner, `fetch_ffmpeg.ps1`, and the Inno Setup compile were
  not run here). The native runner code (title, minimum size, drop target, Save dialog)
  has not been compiled or run on Windows yet.
- Next step for the installer: push `windows-desktop`, run the `Windows desktop build`
  workflow on `windows-desktop` (or push to it), then download the `zeron-windows-installer`
  artifact. If the runner does not compile, the workflow log shows the C++ error.

## Phase 5: offline AI subtitle engine (Windows desktop)

Everything in this feature runs on the device. The app never uploads media or text.

### What works

- **Local Whisper speech to text** (`lib/features/subtitles/engines/`): `WhisperCppEngine`
  implements the `SpeechToTextEngine` interface and runs a whisper.cpp style binary
  (`whisper-cli.exe`) as a separate process with a ggml model. FFmpeg first extracts the
  chosen media (or a range) to 16 kHz mono 16-bit WAV (`whisperAudioExtractArgs`), then
  the engine runs `-m <model> -f <wav> -of <prefix> -ojf -l auto|<lang> -ml 1 -sow -np`
  and parses the JSON tokens into words with start/end times (`parseWhisperJson`).
  whisper.cpp control tokens (`[_BEG_]`, `[_LANG_en]`, `[_TT_528]`, ...) are dropped.
  Another local engine can replace it by implementing `SpeechToTextEngine`.
- **Engine and model install**: the engine is looked up as `<exe dir>/whisper/whisper-cli.exe`
  then `<exe dir>/whisper-cli.exe`, with `ZERON_WHISPER_BINARY` / `ZERON_WHISPER_MODEL`
  overrides (`resolveWhisperPaths`). The model is looked up next to the binary
  (`<exe dir>/whisper/ggml-tiny.bin`) or in `<app documents>/models/ggml-tiny.bin`.
  When the binary is missing the subtitle screen says "Whisper is not installed" and
  disables Transcribe. When only the model is missing it says so and offers an explicit
  **Download model** button (`ggml-tiny.bin` from Hugging Face, the only network access in
  this feature, nothing uploaded). The Windows fetch script is
  `windows/runner/whisper/fetch_whisper.ps1` (engine only, or `-WithModel`);
  `windows/CMakeLists.txt` bundles `windows/runner/whisper/` as `<app>/whisper/`, and
  `.github/workflows/windows.yml` fetches the engine (without the model) in CI. The binary,
  DLLs and model are never committed (`windows/runner/whisper/.gitignore`).
- **Word-level timing**: `SubtitleCue.words` (`SubtitleWord{text,startMs,endMs}`) is stored
  with each cue in the project file (`clip.extensions['words']`) and survives JSON
  round-trip. `groupWordsIntoCues` splits recognised words into cues on pauses,
  sentence punctuation, word count and duration.
- **Subtitle track editing** (`/projects/:id/subtitles`, opened from the editor AppBar):
  add, edit text, re-time (start/end fields snap to word boundaries within 300 ms),
  delete, split at the playhead (snaps to the nearest word boundary, or a word gap when
  there are no word timings), merge with the next cue, overlap and range validation, undo
  and redo (`TimelineHistory` commands), autosave. The editor preview and the subtitle
  screen preview show live text over the video with outline, shadow, background box,
  alignment, position and karaoke per-word highlight. Arabic text is laid out RTL in both
  the cue field and the preview (`containsRtlText`, `textDirectionFor`, `textAlignFor`).
- **Import / export**: SRT and VTT read and write (`SubtitleCodec`), tolerant VTT parsing
  (ids, settings, NOTE blocks, tags stripped), clear `invalid_subtitle_file` errors. Burn-in
  export through FFmpeg: the export engine writes a `.ass` file (`buildProjectAss`) into
  its scratch folder and appends `subtitles=filename='<escaped path>'` to the video filter
  chain (`buildExportArgs(..., subtitleAssPath:)`), skipping the subtitle PNG layer.
  Without cues (or with burn-in switched off) no `.ass` is generated and subtitle clips
  stay PNG overlays.
- **Styles**: font, size, colour, outline colour/width, shadow, shadow colour, background
  box with padding and colour, position (bottom/center/top), alignment (left/center/right),
  karaoke toggle and karaoke highlight colour, plus 3 real presets: `default` (Standard),
  `boxed` (Boxed), `karaoke` (Karaoke, highlight `#FFFFD400`). Style changes apply to the
  selected style and the screen can assign a style to a cue. Burn-in maps box mode to ASS
  `BorderStyle 3` with the box colour as outline colour, karaoke to primary = highlight /
  secondary = base colour, and karaoke cues to `{\kNN}` chunks from the word timings
  (`karaokeTimingForCue`, `karaokeAssText`). The preview overlay does the same highlight.
- **Translation**: `TranslationEngine` + `LocalTranslationEngine`. There is no local
  translation model, so the subtitle screen shows the option as unavailable
  ("no local translation model is installed; the app does not send text to the internet")
  and `translate` throws `translation_unavailable`. No cloud service is called.
- **Tests**: `test/phase5_subtitles_test.dart` (29 unit tests: SRT/VTT round-trip and
  invalid files, karaoke timing, ASS generation, style mapping, burn-in command building
  and path escaping, subtitle commands with undo/redo, word snapping, split/merge,
  overlap, preset/style commands, JSON round-trip with words and new style fields, FFmpeg
  and Whisper argument builders, Whisper JSON parsing incl. real control tokens, word
  grouping, transcription service, translation unavailable, model downloader against a
  local HTTP server), `test/phase5_subtitle_widgets_test.dart` (5 widget tests: add cue,
  Arabic RTL in field and preview, presets and burn-in switch saved, split/merge/undo/redo
  from the UI, missing-Whisper state disables Transcribe, transcribe with a fake engine
  inserts cues), `test/phase5_burnin_test.dart` (real FFmpeg),
  `test/phase5_real_whisper_test.dart` (real Whisper, skipped unless env paths are set).

### Verified for real

- `flutter analyze` is clean and `flutter test` passes: 363 tests pass, 2 skipped (the
  real-Whisper group is skipped when `WHISPER_BIN`/`WHISPER_MODEL`/`WHISPER_WAV` are unset).
- Real FFmpeg 7.0.2 on this host (`test/phase5_burnin_test.dart`): audio extracted to a
  16 kHz mono 16-bit WAV through `whisperAudioExtractArgs` (RIFF/WAVE header checked);
  a 3 s 640x360 test video exported through `FfmpegExportEngine` with a generated `.ass`
  containing karaoke `{\k..}` tags; decoded raw RGB frames differ from the control export
  at 0.4 s and 1.4 s (text present) and the highlighted pixels move between the two times,
  while the control frames are identical.
- Real whisper.cpp on this host (Linux x64 build `whisper-bin-ubuntu-x64.tar.gz`, release
  tag `b5907`, model `ggml-tiny.bin` from Hugging Face, `samples/jfk.wav`, all downloaded to
  `/tmp`, not in the repo): `WhisperCppEngine` returned "ready", transcribed the sample into
  word-level timings (no control tokens, monotonic, 10 s span) and `groupWordsIntoCues`
  produced cues. The full pipeline (real FFmpeg copies the sample into an `.m4a`, then
  `SubtitleTranscriptionService` extracts 16 kHz mono WAV and Whisper transcribes it, cues
  shifted by the timeline offset) also passed: `WHISPER_BIN=... WHISPER_MODEL=...`
  `WHISPER_WAV=... flutter test test/phase5_real_whisper_test.dart` -> 2 tests pass.
- The Windows release zip for tag `b5907` was downloaded and inspected: it contains
  `Release/whisper-cli.exe` and the `ggml*.dll`, `whisper.dll`, `llama.dll`, etc., which is
  what `fetch_whisper.ps1` copies.
- The workflow YAML parses cleanly.

### Not verified

- Windows-specific parts were not run on Windows: `fetch_whisper.ps1` was not executed,
  the Windows `whisper-cli.exe` was not run, and the CMake/installer bundling of the
  `whisper/` folder was not compiled here (no Windows toolchain on this host).
- The in-app **Download model** button was not clicked against the real network in a
  widget test; `downloadWhisperModel` is tested against a local HTTP server, and the same
  `ggml-tiny.bin` URL was downloaded for the real Whisper test.
- Real speech recognition was run with the Linux build of whisper.cpp, not the Windows
  build; the JSON format comes from the same whisper.cpp source (tag `b5907`).

### What the owner needs to do

- For a Windows build with speech to text: run
  `powershell -ExecutionPolicy Bypass -File windows/runner/whisper/fetch_whisper.ps1`
  before `flutter build windows --release` (CI does this automatically), or ship without
  the engine and let the user place `whisper-cli.exe` in `<app>/whisper/` and download the
  model with the in-app button. Add `-WithModel` to include `ggml-tiny.bin` (~75 MB) in the
  app folder.
- Translation stays shown as unavailable until a local translation model and runner exist;
  nothing else is needed for it to stay off.

## Phase 6: audio studio, visual effects engine and generative tools (Windows desktop)

### What works

- **Audio studio** (`/projects/:id/audio`, opened from the editor bar; `AudioStudioScreen`):
  - Per-clip (`clip.extensions['audio']`) and per-track (`track.extensions['audio']`)
    processing: noise reduction (`highpass` + `afftdn` + `agate`), a 3-5 band parametric
    equalizer (`bass` / `equalizer` / `treble`, 4 default bands, drawn as a live frequency
    response curve), a compressor (`acompressor`) with an optional limiter (`alimiter`).
    Clip sections that are active override the track section (`AudioProcessSettings.merge`).
  - **Measured before/after**: `AudioMeasureService.compareNoiseReduction` renders the clip
    through the real chain and compares FFmpeg `astats` numbers (RMS, noise floor, peak) of
    the input and the processed WAV. Nothing is approximated: the numbers shown in the UI
    are the FFmpeg measurements. The gate threshold decides how much gap noise is removed
    (FFmpeg `agate` works on a linear level, converted from dB).
  - **Ducking**: tracks can be marked `Speech` or `Music`. With ducking on, speech layers
    feed a sidechain bus (`asplit` + `amix`) and each music layer runs
    `sidechaincompress` (amount dB maps to ratio `1 + |dB| * 0.75`, threshold/attack/release
    in the project audio settings). Ducking without speech or without music adds an export
    warning and changes no level.
  - **Loudness**: export master chain `volume` (master volume) then
    `loudnorm=I=<target>:TP=-1.5:LRA=11`.
  - **Voiceover**: records the machine microphone straight to a mono 48 kHz 16-bit WAV
    through FFmpeg (`dshow` on Windows, `avfoundation` on macOS, `pulse` on Linux) after a
    3 second countdown, shows the input level, repairs the WAV header on stop, and imports
    the file at the playhead as a media source and a clip on a `Voiceover` audio track.
- **Effects studio** (`/projects/:id/effects`; `EffectsStudioScreen`): 9 real FFmpeg effects
  (blur `gblur`, sharpen `unsharp`, vignette `vignette`, film grain `noise`, glitch
  `rgbashift` + `noise`, chromatic aberration `rgbashift`, light leak `colorbalance` + `eq`,
  mask `geq` circle/rectangle with feather, speed ramp `setpts`) and 9 presets (cinematic,
  dreamy, VHS, noir, punch, slow motion, ramp in, ramp out, portrait mask). Effects are
  stored on the clip inside the project, survive JSON save, and are undoable.
  - **Preview**: blur, vignette and light leak are approximated live in the player
    (`applyPreviewEffects`); the mask shows a hard circle/rectangle (no feather in the
    preview). Sharpen, film grain, glitch, chromatic aberration, mask edges and speed ramps
    are marked as simplified / export-only and the player and effect list show the
    "simplified in preview" badge. The export always runs the exact FFmpeg filter.
  - **Speed ramp**: the first enabled speed ramp replaces the clip speed on the source
    (`setpts` expression, linear speed from start to end); the clip keeps its timeline slot.
- **Generative tools** (`/projects/:id/ai-tools`; `GenerativeStudioScreen`):
  - `GenerativeProvider` contract (`lib/features/generative/domain/generative_models.dart`)
    with capabilities `textToColorBackground`, `autoReframe`, `beatSyncMarkers`,
    `thumbnailPicker`.
  - `LocalGenerativeProvider` (id `local`, always available, never uploads anything):
    - prompt -> deterministic two-colour PNG gradient (`gradients` filter, FNV-1a palette)
      inserted at 0 s on a `Generated` overlay track;
    - auto reframe -> the cover scale for a source in the project frame, applied as the
      clip transform;
    - beat markers -> mono 16-bit PCM at 11.025 kHz, 20 ms RMS energy flux, threshold
      `mean + 1.2 * std`, 250 ms guard, up to 64 markers; "Split clips at beats" splits all
      tracks at the markers (undoable);
    - thumbnail picker -> 8 grey 64x36 frames, Laplacian variance picks the sharpest one.
  - Cloud adapters (`CloudGenerativeProvider`, `cloudProvidersFromEnvironment`): built from
    `ZERON_CLOUD_GENERATIVE_ENDPOINT` and `ZERON_CLOUD_GENERATIVE_KEY`. Without both, the
    adapter is listed as disconnected, `status().available` is false, `generate` throws
    `provider_disabled` and no HTTP client is created. Even when connected it rejects any
    request with `mediaPath` (`cloud_media_blocked`) and only sends `{capability, prompt}`
    as JSON.
- **Autosaver hardening**: `ProjectAutosaver` now serialises overlapping save runs (a
  debounce timer firing while a flush is writing no longer starts a second concurrent
  write of the same `project.json`), and the studio screens flush the pending save before
  disposing their controller.

### Verified for real

- `flutter analyze` is clean and `flutter test` passes: **408 tests pass, 2 skipped** (the
  two real-Whisper tests stay skipped without `WHISPER_BIN`/`WHISPER_MODEL`/`WHISPER_WAV`).
  Phase 6 adds `test/phase6_studio_test.dart` (30 tests), `test/phase6_real_ffmpeg_test.dart`
  (7 tests, real FFmpeg 7.0.2) and `test/phase6_widgets_test.dart` (8 widget tests,
  including Arabic RTL for the three screens).
- Real FFmpeg 7.0.2 on this host (`test/phase6_real_ffmpeg_test.dart`):
  - Noise reduction on a tone-burst + white-noise clip: `astats` noise floor -25.2 dB ->
    -48.3 dB (gate at -24 dB, ratio 6), processed WAV differs from the input.
  - EQ: +10 dB low shelf at 120 Hz lifts a 100 Hz tone from -24.1 to -17.5 dB RMS;
    -10 dB peak at 2 kHz lowers a 2 kHz tone from -24.1 to -34.1 dB RMS.
  - Compressor: 20:1 above -30 dB drops a 0.8 amplitude sine from -8.0 to -30.9 dB RMS;
    `alimiter` at -8 dB caps the peak at -8.0 dB (was -4.9 dB).
  - `loudnorm` at -14 LUFS: a quiet clip measured -45.8 LUFS before and -14.0 LUFS after
    (`ebur128`).
  - Ducking export (`FfmpegExportEngine`, speech bursts + music track): music RMS in the
    speech gap is -26.0 dB without ducking and -35.6 dB with ducking; roles without ducking
    and ducking without roles leave the gap at -26.0 dB.
  - Every one of the 9 effects was exported through `FfmpegExportEngine` on a
    `testsrc2` clip and compared with a control export frame at 0.5 s (raw RGB diff):
    blur 49939, sharpen 10852, vignette 51556, film grain 27363, glitch 55053, chromatic
    aberration 22825, light leak 36706, circle mask 40117 (corners cut) and speed ramp
    57600 differing pixels. Speed ramp export completes and shows a different source time.
  - Local generative provider: a real 320x180 PNG gradient with the PNG signature; beat
    detection on a real 0.5 s click track returned markers at 499, 998, 1497, 1995, 2494,
    2993, 3492 ms; the thumbnail picker picked 1875 ms (score 1744) on a blurry-then-sharp
    video; auto reframe returned a cover scale > 2 for 1280x720 -> 720x1280.

### Not verified

- **Real microphone capture** was not run here (no audio input device on this host). FFmpeg
  argument builders, WAV repair and the full record -> import flow were tested with a fake
  recorder only; a real Windows `dshow` capture needs a check on the owner's machine.
- No Windows build or installer was compiled in this phase (same as Phase 5). The Windows
  microphone device name is whatever FFmpeg's `dshow` accepts (set `ZERON_MIC_DEVICE` to
  override the `default` device).
- The cloud adapter's connected success path (HTTP 200 parsing, timeout) is covered by
  code, not by a live network call; the disabled path is tested to create no HTTP client.
- The live preview approximations (blur, vignette, light leak, hard mask) are covered by a
  widget test that the right widgets appear; they were not visually reviewed frame by
  frame on a real screen. Arabic RTL was verified in widget tests, not by eye.
- The noise-reduction measurement compares whole-file `astats` values; on a clip with no
  quiet gaps the gate cannot lower the noise floor and the UI shows the real numbers
  (which may show little change).

### What the owner needs to do

- **Cloud generative provider (optional, off by default)**: to enable it, set
  `ZERON_CLOUD_GENERATIVE_ENDPOINT` and `ZERON_CLOUD_GENERATIVE_KEY` in the environment of
  the app (project Secrets during development). Until then the adapter stays listed as
  "Not connected" and makes no network call. The endpoint must accept
  `POST {"capability": "<name>", "prompt": "<text>"}` with `Authorization: Bearer <key>`
  and return JSON with optional `summary` and `colors`. Only prompt text is ever sent;
  media files are refused (`cloud_media_blocked`).
- **Windows microphone**: if `audio=default` is not accepted by the bundled FFmpeg on the
  target machine, set `ZERON_MIC_DEVICE` to the exact DirectShow device name (for example
  `Microphone (Realtek(R) Audio)`). A real recording test on Windows is still needed.
- **Noise gate default**: the default gate threshold is -45 dB; for a given recording the
  owner should raise it (slider up to 0 dB) until the measured noise floor in the
  "measure before/after" panel drops. The denoiser and gate are FFmpeg's, not a custom
  noise model.
- **Preview expectations**: sharpen, film grain, glitch, chromatic aberration, mask
  feather and speed ramps are export-exact but simplified or absent in the player and show
  the badge; if exact live preview for any of them is required, it is a later task.
