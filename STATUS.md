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
- `test/phase10_camera_switch_entry_test.dart`: taps the new editor AppBar camera-switch button (key `editorOpenCameraSwitch`, Arabic tooltip) and lands on the Arabic RTL camera switch screen.
- `test/phase10_whisper_cues_test.dart`: downloads two CC0 Common Voice Arabic clips (common_voice_ar_27141077, the clip the Phase 8 WER test uses, and common_voice_ar_19644854 with a different voice), joins them (16 kHz mono, 6444 ms), runs real whisper.cpp large-v3-turbo (`ar`), groups its real word times into cues, feeds those cues to `CameraSwitchService.detectSpeakers` and asserts every segment and cut boundary is a real cue start. In CI it runs with the bundled whisper-cli and model; locally it is skipped with the explicit reason `blocked: missing WHISPER_BIN (...), WHISPER_MODEL (...)`. Passed locally with a whisper-cli built from source and ggml-large-v3-turbo-q5_0.bin.
- Measured (local Linux, whisper.cpp built from source, ggml-large-v3-turbo-q5_0.bin 574041195 bytes, FFmpeg 6.1.1): 4 words `كانت ليلى وسط الطريق`, 2 cues: 820-2470 ms and 2990-6430 ms. Turns `spk1@0-2990`, `spk0@2990-6430`; segment boundary 2990 ms equals a real cue start (delta 0 ms); cuts `cam1@0-2990`, `cam0@2990-6430`. Whisper did not transcribe speech from the second clip; the second cue is a real pause found inside the transcript. The cue speaker assignment now averages only speech frames (silent frames pulled both cues onto one centroid before the fix).
- CI runs the same tests on Windows.

### Not tested
- Real multi-camera recordings with real people and real room acoustics.
- Overlapping speech, music, and heavy noise cases (listed above as expected failure modes, not measured on real files).
- Windows UI by hand: the screen was verified by a widget test and the CI build, not by manual clicking on a Windows machine.

## Phase 11: Masks, object erase, background removal, face blur

### Model or fallback per feature (all four: classical, model-free; no model is downloaded and no third-party model license applies)
- Object erase: temporal fill from a reference frame. Pixels inside the box mask during the erase window are replaced by the same pixels of one reference frame (`referenceMs`). Fails on: moving camera, a reference frame that still contains the object, objects larger than the mask.
- Background removal: classical border-colour keying. The median colour of the frame border is the background key; pixels within a colour tolerance of it become chroma green `(0,255,0)`; other pixels keep their colour. Fails on: complex or multi-colour backgrounds, backgrounds that share the subject colour, moving camera (the key is measured per frame from the border).
- Magic mask: classical colour-similarity box tracker. The user seeds a box; each sampled frame searches a window within 35 % of the previous box for pixels within the seed colour tolerance, takes the 5-95 percentile box and expands it 10 %. One keyframe per tracked frame, linear interpolation between keyframes. Fails on: fast motion beyond the search window, occlusion, objects whose colour changes or that share the background colour.
- Face blur: classical skin-colour heuristic detector (RGB rule) with connected components and size/aspect filtering; detected boxes are expanded 10 % and blurred with a box blur (feathered at the box edge). Heuristic, not a trained detector. Fails on: non-skin-tone lighting or makeup, skin-coloured backgrounds, very small or tilted faces, faces that are dark or heavily shaded.
- The Arabic screen states plainly that no ML model is installed and the local classical path is used.

### Export pipeline and undo
- Export: FFmpeg decodes the source to raw RGB24 frames; Dart processes each frame (no FFmpeg filter does the masking); a second FFmpeg encodes libx264 crf 12 yuv420p with the source audio (AAC). Cancel kills both child FFmpeg processes and deletes the partial output.
- Originals are never modified: the output is a new file in the exports directory.
- Apply is `ApplyMaskCommand extends TimelineCommand` on `TimelineHistory` (track `track_masks`, one clip per keyframe, extensions maskMode/maskX/maskY/maskW/maskH), undoable and redoable, saved through the project repository; `readMaskTrack` reads it back. Keyframe edits in the editor have per-edit undo and redo.
- Arabic RTL screen: route `/projects/:id/masks` (`AppRoutes.masksFor`), editor AppBar button key `editorOpenMasks` (tooltip from `MaskLocalizations.masksOpen`). Masks strings live in `lib/l10n_masks/` (`masks_en.arb`, `masks_ar.arb`, compiled `mask_localizations.dart`) because the main ARB files cannot be edited in this environment.
- Progress and cancel: `MaskJobController` exposes `progress`, `isRunning`, `cancel`; the screen shows a progress bar and a cancel button while a job runs.

### Measured (local run on Linux, FFmpeg 6.1.1, generated 320x240 10 fps clips)
- Erase: t=500 ms inside (220,0,0) -> (0,0,200), reference (0,0,200); outside (20,20) unchanged before/after (0,0,200); t=1500 ms inside unchanged (0,0,198); ffprobe 320x240, 2000 ms; decode exit 0, empty stderr.
- Background removal: background pixel (0,0,200) -> (0,253,0) chroma green; subject block (220,0,0) -> (218,0,0); background pixels 73200, keyed pixels 73200, IoU 1.0000.
- Magic mask tracker: 20 keyframes, mean centre error 0.00 px, max 0.00 px against the known linear motion. Export at t=1000 ms: block edge (219,0,0) -> (173,0,38) (blurred), block centre stays red, background (0,0,200) and far pixel (0,0,200) unchanged.
- Face detector: 10/10 face frames detected, mean IoU 0.727 against the known ellipse box; 5/5 empty frames produced 0 false positives. Face blur at t=500 ms: 3467/11520 pixels (30.1 %) changed inside the box, 0/65280 changed outside the box, 0 changed samples on the no-face frame at t=2500 ms.
- Cancel: ok=false, progressCalls=2, output file removed.
- Full local suite (Linux, with WHISPER_BIN and WHISPER_MODEL set to a locally built whisper-cli and ggml-large-v3-turbo-q5_0.bin): `flutter analyze` 0 issues; `flutter test` 465 passed, 6 skipped; one unrelated test in `test/phase6_widgets_test.dart` (effects studio) failed once under full-suite parallel load and passed alone (8/8).

### Tested
- `test/phase11_masks_test.dart`: keyframe undo/redo and interpolation, ApplyMaskCommand undo/round-trip, real FFmpeg erase, background removal, magic mask tracker + blur, face detector + face blur, cancel and partial-file cleanup, each with ffprobe and a clean decode check and the measured numbers printed.
- `test/phase11_ui_test.dart`: editor AppBar masks button opens the Arabic RTL masks screen with the classical-path badge.
- CI runs the same tests on Windows.

### Not tested
- Real photos and real video of people: the face detector numbers are on a synthetic skin-coloured ellipse, not on a real face image sequence; real-world detection quality is unmeasured.
- Real moving-camera footage for erase and background removal.
- Windows UI by hand: the screens were verified by widget tests and the CI build, not by manual clicking on Windows.
- Real model download flow with progress and cancel: no model is downloaded for these four features (classical path only); the job controller's progress and cancel are tested, but no model downloader exists for masks.
- Magic mask tracking beyond the simple straight-line moving block.

## CI Results (code commit 81e89cdbb54899c5d2e2c4d7d54383b61869d32b)
- windows-desktop: run 53030522565 (success) https://github.com/dmanmhmwd8-hash/zeron-ai-video-studio/actions/runs/53030522565 ; commit 81e89cdbb54899c5d2e2c4d7d54383b61869d32b
  - portable zeron-windows-portable: 146514956 bytes
  - installer zeron-windows-installer: 97541017 bytes
- main: run 53033101632 (success) https://github.com/dmanmhmwd8-hash/zeron-ai-video-studio/actions/runs/53033101632 ; commit 81e89cdbb54899c5d2e2c4d7d54383b61869d32b
  - portable zeron-windows-portable: 146514958 bytes
  - installer zeron-windows-installer: 97548815 bytes
- The `main` branch was force-synchronized to this commit. Earlier failed run 53025784709 (commit c1238f07) failed only in the real Arabic Whisper cue test: the cue speaker assignment averaged silent frames, so both cues landed on one centroid and the test saw one speaker. The fix (average speech frames only) and the two-voice clip pair are in this commit.
- This STATUS.md update is a later commit on both branches marked `[skip ci]`; the code tested by the two runs above is 81e89cdbb54899c5d2e2c4d7d54383b61869d32b.

## Earlier CI Results (code commit c82c14f6de97c29754fe831a3d911d2feaad0d4f)
- main: run 53010323047 (success) https://github.com/dmanmhmwd8-hash/zeron-ai-video-studio/actions/runs/53010323047 ; commit c82c14f6de97c29754fe831a3d911d2feaad0d4f
  - portable zeron-windows-portable: 146459305 bytes
  - installer zeron-windows-installer: 97504202 bytes
- windows-desktop: run 53010254556 (success) https://github.com/dmanmhmwd8-hash/zeron-ai-video-studio/actions/runs/53010254556 ; commit c82c14f6de97c29754fe831a3d911d2feaad0d4f
  - portable zeron-windows-portable: 146459304 bytes
  - installer zeron-windows-installer: 97512334 bytes
- The `main` branch tree was force-synchronized to this commit because its previous head (7720357) was broken (placeholder ARB file, deleted editor screen and tests). Both branches now point to the same tree.
- This STATUS.md update is a later commit on both branches marked `[skip ci]`; the code tested by the two runs above is c82c14f6de97c29754fe831a3d911d2feaad0d4f.
