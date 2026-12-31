# ZERON AI Video Studio - STATUS

## Phase 9 gap closure: real FFmpeg scene detection and real 9:16 shorts export

### What runs in CI now
- `test/phase9_scenes_test.dart` builds real test media with the bundled FFmpeg (espeak-ng speech + three visually distinct shots), runs the real scene detector, and runs the real shorts exporter.
- The test fails if espeak-ng is missing. It never skips.

### Measured (local run on Linux, FFmpeg 6.1.1)
- Scene cuts detected: `[2000, 4000]` ms, scores `[15.63, 15.63]`; expected cuts `[2000, 4000]`, tolerance 250 ms, measured delta 0 ms.
- Scenes: 3 (`0-2000`, `2000-4000`, `4100-6020` ms).
- Shorts export: 31775 bytes, 1080x1920, 1 audio stream, 1533 ms, reason `scene 2, score 15.63, best shot 3000 ms`; `ffmpeg -v error` decode exit 0, empty stderr.
- Deterministic unit tests for cancel/cleanup remain in `test/phase9_cancel_test.dart` and `test/phase9_scenes_ui_test.dart`.

### Still not tested
- MediaPipe/SAM subject tracking (deferred to Phase 11).

### Entry point
- Route: /projects/:id/scenes (AppRoutes.scenesFor); editor AppBar button key `editorOpenScenes`.

## Phase 10: Camera switching by speaker

### Method (offline, no trained diarization model, no third-party license)
- Audio is decoded with FFmpeg to 16 kHz mono PCM. Features per 1024-sample frame (512 hop): RMS energy activity gate, spectral centroid (FFT), zero-crossing rate, high-band energy ratio.
- Active frames are clustered with a deterministic farthest-first k-means (k = user-selected speaker count). A same-voice guard turns the result into one speaker when the maximum centroid distance is below 0.05. A majority filter and short-segment merge clean up turns.
- When a transcript is supplied, transcript cue boundaries snap turn boundaries to the nearest cluster.
- Camera cut list: switch to the camera mapped to the speaker at each turn boundary; minimum shot length merges short shots; optional short crossfade (300 ms; falls back to hard cuts below 50 ms).
- Angle alignment: time alignment, or an audio offset in ms that is applied only after the user ticks the confirm box and only for non-master angles.
- Apply runs `ApplyCameraSwitchCommand` on `TimelineHistory` (undoable, redoable, saved through the repository); original media files are never modified.
- Export: FFmpeg normalizes each angle to 1280x720@30 stereo 48 kHz (libx264/aac) and joins with hard cuts or `xfade`/`acrossfade`. Cancel kills the child FFmpeg process.

### Measured (local run on Linux, generated two-angle clip with a known speaker change at 2000 ms)
- No transcript: turns `spk0@0-1984`, `spk1@1984-4017`; boundary delta 16 ms against 2000 ms, tolerance 300 ms.
- With transcript: turns `spk0@0-2000`, `spk1@2000-4000`.
- Cut list after min-shot merge: `cam0@0-2000`, `cam1@2000-6000`.
- Applied clips with offset -500 ms: `m_cam0@0+2000 (src 0)`, `m_cam1@2000+2000 (src 1500)`; undo restores the previous timeline JSON.
- Hard-cut export: 76413 bytes, 1280x720, 4005 ms, 1 audio stream, `ffmpeg -v error` decode exit 0; sampled frame colors t=1000 ms rgb=(220,0,0), t=3000 ms rgb=(0,0,222); original files SHA-256 unchanged.
- Crossfade export: 74045 bytes, 3710 ms, decode exit 0.
- Cancelled export: ok=false.
- Full local suite: `flutter analyze` 0 issues; `flutter test` 455 passed, 7 skipped.
- CI (windows-latest) runs the same tests and is green on both branches (see below).

### Failure modes (known limits of this method)
- Overlapping speakers: one feature vector per frame cannot separate two voices; turns are assigned to the dominant cluster, so cuts follow the louder voice.
- Same voice / similar voices: the same-voice guard may collapse two speakers into one, or may split one speaker into two when timbre changes.
- Music: steady music passes the energy gate and can pull clusters; cuts can follow the music instead of a speaker.
- Noise: strong broadband noise raises the gate floor and flattens spectral features; turn boundaries get noisy or turns disappear.
- Short turns under the minimum shot length are merged into the neighbouring shot by design.

### Tested
- `test/phase10_camera_switch_test.dart`: detection without and with transcript, cut list, min-shot merge, validation, apply + undo, audio offset, hard-cut export, crossfade export, cancel, originals untouched.
- `test/phase10_camera_switch_ui_test.dart`: Arabic RTL screen widget test (speaker-to-camera mapping and cut controls).
- Both tests run in CI on the generated clip.

### Not tested
- Real multi-camera recordings with real people and real room acoustics.
- Real Arabic transcript from Whisper feeding the cue snapping end to end (the test uses hand-written cues).
- Overlapping speech, music, and heavy noise cases (listed above as expected failure modes, not measured on real files).
- Windows UI by hand: the screen was verified by a widget test and the CI build, not by manual clicking on a Windows machine.
- No editor AppBar button was added for camera switch; the route `/projects/:id/camera-switch` (AppRoutes.cameraSwitchFor) is registered, and the screen is reached by that route only.

## CI Results (code commit c82c14f6de97c29754fe831a3d911d2feaad0d4f)
- main: run 53010323047 (success) https://github.com/dmanmhmwd8-hash/zeron-ai-video-studio/actions/runs/53010323047 ; commit c82c14f6de97c29754fe831a3d911d2feaad0d4f
  - portable zeron-windows-portable: 146459305 bytes
  - installer zeron-windows-installer: 97504202 bytes
- windows-desktop: run 53010254556 (success) https://github.com/dmanmhmwd8-hash/zeron-ai-video-studio/actions/runs/53010254556 ; commit c82c14f6de97c29754fe831a3d911d2feaad0d4f
  - portable zeron-windows-portable: 146459304 bytes
  - installer zeron-windows-installer: 97512334 bytes
- The `main` branch tree was force-synchronized to this commit because its previous head (7720357) was broken (placeholder ARB file, deleted editor screen and tests). Both branches now point to the same tree.
- This STATUS.md update is a later commit on both branches marked `[skip ci]`; the code tested by the two runs above is c82c14f6de97c29754fe831a3d911d2feaad0d4f.
