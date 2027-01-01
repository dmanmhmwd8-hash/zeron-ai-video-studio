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
- Real Arabic transcript from Whisper feeding the cue snapping end to end: `test/phase10_whisper_cues_test.dart` now downloads two CC0 Common Voice Arabic clips (common_voice_ar_27141077, the clip the Phase 8 WER test uses, and common_voice_ar_19644854 with a different voice), joins them (16 kHz mono, 6444 ms), runs real whisper.cpp large-v3-turbo (`ar`), groups its real word times into cues, feeds those cues to `CameraSwitchService.detectSpeakers` and asserts every segment and cut boundary is a real cue start. In CI it runs with the bundled whisper-cli and model; locally it is skipped with the explicit reason `blocked: missing WHISPER_BIN (...), WHISPER_MODEL (...)`.
- Measured (local Linux, whisper.cpp built from source, ggml-large-v3-turbo-q5_0.bin 574041195 bytes, FFmpeg 6.1.1): 4 words `كانت ليلى وسط الطريق`, 2 cues: 820-2470 ms and 2990-6430 ms. Turns `spk1@0-2990`, `spk0@2990-6430`; segment boundary 2990 ms equals a real cue start (delta 0 ms); cuts `cam1@0-2990`, `cam0@2990-6430`. Whisper did not transcribe speech from the second clip; the second cue is a real pause found inside the transcript. The cue speaker assignment now averages only speech frames (silent frames pulled both cues onto one centroid before the fix).
- Manual clicking on Windows.
- Overlapping speech, music, and heavy noise cases (listed above as expected failure modes, not measured on real files).
- Windows UI by hand: the screen was verified by a widget test and the CI build, not by manual clicking on a Windows machine.
- Editor entry point: AppBar IconButton key `editorOpenCameraSwitch` next to the scenes button, tooltip from `cameraSwitchTitle`, opens `/projects/:id/camera-switch`. Covered by `test/phase10_camera_switch_entry_test.dart` (taps the button and lands on the Arabic RTL screen).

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
- Local full suite (Linux, with WHISPER_BIN and WHISPER_MODEL set to a locally built whisper-cli and ggml-large-v3-turbo-q5_0.bin): `flutter analyze` 0 issues; `flutter test` 465 passed, 6 skipped; one unrelated test in `test/phase6_widgets_test.dart` (effects studio) failed once under full-suite parallel load and passed alone (8/8).

### Tested
- `test/phase11_masks_test.dart`: keyframe undo/redo and interpolation, ApplyMaskCommand undo/round-trip, real FFmpeg erase, background removal, magic mask tracker + blur, face detector + face blur, cancel and partial-file cleanup, each with ffprobe and a clean decode check and the measured numbers printed.
- `test/phase11_ui_test.dart`: editor AppBar masks button opens the Arabic RTL masks screen with the classical-path badge.
- `test/phase10_camera_switch_entry_test.dart`: editor AppBar camera-switch button opens the camera switch screen.
- `test/phase10_whisper_cues_test.dart`: real Arabic Whisper transcript to camera cuts (passed locally with whisper-cli built from source and the large-v3-turbo q5_0 model, and in CI); skipped locally with the named blocking step when WHISPER_BIN or WHISPER_MODEL is not set.
- CI runs the same tests on Windows.

### Not tested
- Real photos and real video of people: the face detector numbers are on a synthetic skin-coloured ellipse, not on a real face image sequence; real-world detection quality is unmeasured.
- Real moving-camera footage for erase and background removal.
- Windows UI by hand: the screens were verified by widget tests and the CI build, not by manual clicking on Windows.
- Real model download flow with progress and cancel: no model is downloaded for these four features (classical path only); the job controller's progress and cancel are tested, but no model downloader exists for masks.
- Magic mask tracking beyond the simple straight-line moving block.

## Phase 12: Colour, image quality and audio quality

### Engine and license per feature
- Colour correction: Dart per-pixel grade in the render path (`quality_service.dart`: `ColorGrade`, `colorGradeTable`, `applyColorGrade`, optional `.cube` 3D LUT via `Lut3D`). No third-party model or library. Controls: exposure (stops), contrast, saturation, temperature, tint, highlights, shadows, gamma, S-curve, white-balance red/green/blue gains, 3D LUT.
- Colour match: Dart per-frame model from source/reference statistics (`ColorMatchModel`): per-channel mean/std gain+offset, or optional histogram matching (CDF maps). Applied through the timeline as `ApplyQualityCommand` (track `track_quality`, undoable/redoable); export writes a new H.264 file with the source audio.
- Upscale: two separate paths. (a) FFmpeg `scale=...:flags=lanczos,unsharp=5:5:<sharpen>` — always available offline, measured in this phase. (b) Real-ESRGAN (xinntao, BSD-3), ncnn-vulkan Windows package `realesrgan-ncnn-vulkan-20220424-windows.zip`, downloaded on request with progress and cancel (`RealEsrganManager.downloadPackage`), one GPU job at a time (static queue), FFmpeg lanczos as CPU fallback when the binary fails, Arabic missing-model message (`qualityMissingModel`). The Real-ESRGAN binary/model could not run in CI or locally (no model package, no Vulkan GPU), so its inference path is NOT measured; only the missing-model exception and the download progress/cancel/full-download logic against a local HTTP server are tested.
- Slow motion: no RIFE. FFmpeg `minterpolate=fps=...:mi_mode=mci:mc_mode=aobmc:me_mode=bidir:vsbmc=1` for motion interpolation (honest limit: can warp around fast motion, occlusions and text) and a plain frame-duplication fallback (`setpts` + `fps`, user-selectable in the UI). Audio is slowed with `atempo`. FFmpeg license: LGPL/GPL build as bundled.
- Stabilisation: FFmpeg `vidstabdetect` + `vidstabtransform` (vid.stab, GPL-2.0-or-later in this FFmpeg build), with scale+crop back to source size. Crop cost: 4 % per side default -> visible area loss 1-(0.92)^2 = 15.36 %.
- Video denoise: FFmpeg `hqdn3d` (spatial+temporal) and `nlmeans` (non-local means). Audio denoise: FFmpeg `afftdn` (with `nf`/`nr` in dB). No model.
- Voice isolation: DeepFilterNet was not shipped. The delivered path is a real measured DSP path: `highpass=f=100,lowpass=f=7500,afftdn=nf=-20:nr=20` (band-limited voice range + spectral gating). Limits: removes hum, hiss and rumble; it does NOT remove music or another voice inside the voice band.
- Balance: per-track gains (`volume` in dB) mixed with `amix`, then FFmpeg `loudnorm=I=<target>:TP=-1.5:LRA=11`. Target hit measured with `measureLufs` (EBU R128 `input_i`).

### UI
- Arabic RTL screen `lib/features/quality/presentation/quality_screen.dart`, route `/projects/:id/quality` (`AppRoutes.qualityFor`), editor AppBar button key `editorOpenQuality` (tooltip from `QualityLocalizations.qualityOpen`). Strings in `lib/l10n_quality/` (`quality_en.arb`, `quality_ar.arb`, compiled `quality_localizations.dart`). Tool dropdown, video dropdown, sliders and fields for each tool, preview (before/after mean RGB on the first frame for colour grade/match), export, apply, undo, redo, progress bar and cancel. Engine note and model note are shown in Arabic.
- Progress and cancel: FFmpeg filter/upscale jobs parse `-progress pipe:1` `out_time_us` (relative to total duration); Dart frame jobs report per frame; cancel kills child processes and deletes the partial output.

### Measured (local run, Linux, FFmpeg 6.1.1, generated 320x180 10 fps clips)
- Colour grade on gray(128,128,128): exposure +1 EV -> (255,255,255); temperature +0.8 -> (154,128,102); tint +0.8 -> (128,102,128); wbR 1.3 / wbB 0.7 -> (166,128,90). saturation -1 on (200,80,40) -> (103,103,103); shadows +0.8 on 20 -> (81,81,81); highlights -0.6 on 240 -> (193,193,193); R/B swap 2-point `.cube` LUT on (220,40,10) -> (10,40,220). Export of testsrc2 with a full grade: mean RGB before (120.0,122.5,128.7) -> after (125.8,128.2,134.5); audio stream kept (1); decode exit 0, empty stderr.
- Colour match to a still of colour 0xC08040: reference mean (191.0,126.0,62.0); source (118.9,121.8,126.0); mean/std match (190.0,125.0,61.0) (error 3.0); histogram match (190.0,125.0,61.0) (error 3.0). Both decoded clean.
- Upscale (FFmpeg lanczos + unsharp 0.6): 320x180 -> 640x360, 20 frames, 2000 ms; mean gradient (same pixel spacing) 14.38 -> 16.01; decode exit 0.
- Real-ESRGAN (not measured for inference): missing model throws `QualityModelMissingException`; download cancel ok=false, progressCalls=3, no `.part`/`.zip` left; full download ok=true, 120000 bytes.
- Slow motion x2: source 20 frames, 2000 ms -> minterpolate 73 frames, 4013 ms, audio stream 1; duplicate 80 frames, 4013 ms, audio stream 1. Both decode exit 0.
- Stabilisation (vidstab, smoothing 30, crop 4 %/side): mean frame shift 12.50 px -> 8.85 px (about 29 % less); output 320x180; visible area loss 15.36 %.
- Video denoise flat-region luma std: 24.59 before -> hqdn3d (strength 10) 21.26 (13.6 % less); nlmeans (s=8, p=7, r=15) 7.21 (70.7 % less). Decoded clean.
- Audio denoise `afftdn` (nf=-20, nr=30) on espeak-ng speech + pink hiss: noise-only RMS -41.5 dB -> -59.3 dB (17.8 dB less); speech -13.7 -> -14.7 dB; SNR 27.8 -> 44.6 dB.
- Voice isolation DSP on speech + pink hiss + 60 Hz hum: noise-only RMS -21.0 dB -> -31.2 dB (10.1 dB less); speech -13.0 -> -15.4 dB; SNR 8.0 -> 15.7 dB. Decoded clean.
- Balance: target -16.0 LUFS measured -16.55 LUFS (delta 0.55 LU); stem probes: voice at +3 dB = -17.3 LUFS, music at -12 dB = -38.9 LUFS, voice-over-music 21.6 dB.
- Cancel: nlmeans export cancelled after first progress event -> ok=false, output file removed.
- Apply/undo: `ApplyQualityCommand` creates `track_quality` with `qualityTool=colorGrade, exposure=0.5`; undo removes the track; redo restores it.
- Originals untouched: all exports write new files under the exports directory; inputs are only read.
- Local full suite (Linux): `flutter analyze` 0 issues; `flutter test` 478 passed, 6 skipped (Phase 12 test file: 11 passed; `flutter analyze` on the changed files 0 issues). The skipped tests need Whisper/LLM model files that are not present on this machine; CI downloads them and runs the Whisper tests.

### Tested
- `test/phase12_quality_test.dart`: colour grade controls on pixels + real export, colour match (mean/std and histogram) to a real reference still, FFmpeg lanczos upscale, Real-ESRGAN missing-model exception + download progress/cancel/full download on a local HTTP server, slow motion (minterpolate and duplicate) frame count/duration, vidstab shake reduction, hqdn3d and nlmeans video denoise, afftdn audio denoise, DSP voice isolation, balance to target LUFS with stem gains, cancel with partial-file removal, ApplyQualityCommand undo/redo. Every export is checked with ffprobe and a clean decode; measured numbers are printed as `MEASURED` lines.
- `test/phase12_ui_test.dart`: editor AppBar `editorOpenQuality` button (tooltip `اللون والجودة`) opens the Arabic RTL quality screen; checks tool dropdown, preview/export buttons, model note, colour controls, RTL direction, and switching to slow motion shows the interpolated/duplicate mode selector.
- CI runs the same tests on Windows (both runs green; see CI Results).

### Not tested
- Real-ESRGAN inference (GPU, model weights, output quality): not run in CI or locally; only the missing-model path and downloader are tested. Which upscale path was measured: FFmpeg lanczos + unsharp.
- DeepFilterNet voice isolation: not shipped and not measured; the DSP band-limit + spectral gate path is the one measured.
- Voice isolation on music or a second voice inside the voice band (stated limit, not measured).
- Real camera footage for stabilisation and slow motion; numbers are on synthetic clips (moving crop on colour bars, testsrc2). minterpolate artefacts are stated, not quantified.
- Real-world colour matching beyond a single flat-colour reference still.
- Windows UI by hand: verified by widget tests and the CI build, not by manual clicking on Windows.
- Colour match with the reference clip's optional histogram on real photos/footage (only synthetic clips).

## Phase 13: Local editing style learning, approvable plan and real deletion

### Engine and license
- No third-party model, no network, no new library: all Phase 13 code is Dart written for this phase in `lib/features/style/` (`domain/style_profile.dart`, `data/style_profile_store.dart`, `application/style_service.dart`, `application/style_plan.dart`, `presentation/style_screen.dart`).
- Learning reads the saved project JSON documents on the device through `ProjectRepository`; it is deterministic and read-only (it never changes the projects it reads). Exported files are not parsed: an exported video has no timeline, so cut, transition, subtitle, audio or title timing can only come from the project documents. This limit is written in the profile (`limitationsAr`) and shown on the Arabic screen.
- What is learned: shot lengths (histogram of <2 s, <4 s, <8 s, >=8 s, min/mean/max, cut rate per minute), transitions (type counts, dominant type, mean duration), trim padding (mean head and tail padding estimated from source in-point and remaining media), subtitles (mean font size, modal position, modal max lines, karaoke on/off, mean cue duration, mean characters per line), colour/LUT (graded clips, LUT count and names, mean master exposure/contrast/saturation/temperature/tint), speed (changed clips, mean speed), zoom/reframe (reframed clips, mean scale), audio (normalise fraction and mean target LUFS, ducking fraction and mean ducking dB, mean audio clip volume), titles (count, mean first title start, mean title duration).
- Honest limits: thumbnail timing is not inferable (the project JSON stores no thumbnail timestamp); exports carry no timeline; colour means are plain averages of master controls, not a creative judgement; rule-based fallback is used when no profile exists or it has fewer than 1 project or fewer than 2 shots, and the screen says so.
- Profile: versioned JSON (`id = local_style_v<version>-<name>`, version 1) stored at `<app data>/style/style_profile.json` next to the other app data; the settings key `zeron.settings.styleProfileId` stores the active profile id. Deletion removes the file, the folder and the settings key (`clearStyleProfile`).
- Plan: one button builds an approvable plan with four items (cuts, transitions, subtitles, audio). Each item has an accept/skip checkbox; transitions are left out if cuts are skipped. Applying runs existing undoable commands on `TimelineHistory` (`ApplyStyleCutsCommand`, `ApplyStyleTransitionsCommand`, `SetSubtitleStyleCommand`, `SetNormalizeCommand` + `SetDuckingCommand`), creates track `track_style` and never touches original media. Fallback plan uses `RuleBasedDirector` steps as `AppendStyleClipCommand` items.
- UI: Arabic RTL screen `lib/features/style/presentation/style_screen.dart`, route `/projects/:id/style` (`AppRoutes.styleFor`), editor AppBar button key `editorOpenStyle` (tooltip from `StyleLocalizations.styleOpen`). Strings in `lib/l10n_style/` (`style_en.arb`, `style_ar.arb`, compiled `style_localizations.dart`). Arabic preview shows the learned numbers, the limitations list, and the never-learned empty state after deletion. Learning runs as a job with a real progress bar and a cancel button that saves nothing.

### Measured (local run, Linux, FFmpeg 6.1.1)
- Learning from 3 synthetic finished projects (6 shots: 1500/2000/4000/4000/6000/8000 ms; timelines 8667/14000/1500 ms because the 4000 ms clip at speed 1.5 lasts 8667 ms in p1): min 1500, mean 4250, max 8000 ms, histogram [1,1,3,1], cut rate 7.45/min (3 cuts / 24167 ms); transitions 3, crossDissolve 2 + fadeToBlack 1, dominant crossDissolve, mean 400 ms; trim head 183.3 ms, tail 3733.3 ms; subtitle font 30.0, cue 1500 ms, 9.5 chars/line, karaoke true; graded clip 1 with LUT `warm.cube`; speed changed 1 clip, mean 1.08; reframed 1, scale 1.2; audio target -15.0 LUFS, ducking -12.0 dB, clip volume 0.60.
- Round-trip: saved file 1634 bytes; loaded id `local_style_v1-أسلوبي`; plan 4 items; clips 2 on `track_style` at 0 and 4250 ms, in-point 183 ms, duration 4250+4250 ms; transition crossDissolve 400 ms; subtitle font 30, karaoke on; audio normalise -15.0 LUFS, ducking on at -12.0 dB; undo restores empty tracks and normalise off; redo restores them.
- Fallback: no profile -> rule-based plan with 2 items; empty profile `hasEnoughData=false`; first clip in-point 300 ms, duration 5400 ms; undo ok.
- Deletion: before 1 file (`style_profile.json`) and settings key `local_style_v1-أسلوبي`; after 0 files, file absent, folder absent, settings key absent, controller id null, load null.
- Apply -> real export: plan applied to a generated 320x180 25 fps testsrc2 source (9 s); exported file codec h264, 320x180, 4250 ms, 287969 bytes, 1 clip, 0 transitions (one clip), `ffmpeg -v error` decode exit 0 with empty stderr.
- Local full suite (Linux): `flutter analyze` 0 issues; `flutter test` 483 passed, 8 skipped, exit 0. The skipped tests are the Whisper/LLM model tests that need model files absent on this machine; CI downloads them and runs the Whisper tests.

### Tested
- `test/phase13_style_test.dart`: synthetic-project learning numbers against hand-computed expectations; save/load round-trip and apply through `TimelineHistory` with undo/redo and partial acceptance; rule-based fallback for missing and too-small profiles; deletion that fails if any profile file or settings key survives; apply then real export checked with ffprobe (codec, size, duration) and a clean full decode.
- `test/phase13_ui_test.dart`: editor AppBar `editorOpenStyle` button (tooltip `أسلوب المونتاج`) opens the Arabic RTL screen; never-learned state and RTL; learn from saved projects writes the profile and shows the learned numbers; plan with 4 items, skipping the subtitles item, apply writes the project; delete asks for confirmation, cancel keeps the file, confirm removes file and settings key and returns to the never-learned state.
- CI runs the same tests on Windows (both runs green; see CI Results).

### Not tested
- Real owner projects and real footage: none exist on this machine; all learning numbers come from three synthetic project documents, and the export from a generated testsrc2 clip.
- Exported files as a learning source (not parsed; no timeline in an export).
- Thumbnail timing (not stored in the project document, not inferable).
- Windows UI by hand: verified by widget tests and the CI build, not by manual clicking on Windows.

## Phase 14: Performance, NVENC detection and the final release (1.1.0+14)

### What was built (no new feature work)
- `lib/performance/encoder_capability.dart`: runtime NVENC probe with the bundled FFmpeg. It lists `ffmpeg -hide_banner -encoders`, then runs a real 0.2 s encode with `h264_nvenc` / `hevc_nvenc`; only encoders whose real encode exits 0 are reported as available. Detection runs at startup (`bootstrap.dart`) without blocking; CPU-only machines stay on `libx264` / `libx265`.
- `lib/render/filter_graph.dart` + `ffmpeg_export_engine.dart`: NVENC arguments (`-preset p1/p4/p6/p7`, `-tune hq`, `-rc vbr`, `-cq` same as x264 CRF, `+hvc1` for HEVC) are used only when the probe proved them. The default path (no probe result or no NVENC) produces exactly the old libx264/libx265 arguments.
- Real presets: `ExportSpeedPreset.fast/balanced/quality` map to draft/standard/high -> libx264 `ultrafast/veryfast/medium` (or NVENC `p1/p4/p6`), CRF/CQ 30/26/22; the encoder really used is named on the Arabic export screen (`exportEncoderNote`), with the waiting message (`exportGpuWaiting`) when a GPU/export job is queued. Strings in `lib/l10n_perf/perf_localizations.dart`.
- `lib/performance/gpu_job_queue.dart`: a single-slot FIFO GPU job queue. Exports go through it in `FfmpegExportEngine`: a second job gets the `queued` stage, the export screen shows the Arabic waiting message, and cancelling a waiting job removes it before it starts. The queue is the one place for GPU/model jobs; only exports are wired to it in this phase (Whisper/LLM runners are separate processes and were not changed).
- Speed fixes with measured before/after:
  1. `FfprobeMediaProber` result cache keyed by path + size + mtime (64 entries): 20 probes of one file 613 ms -> 73 ms (19 hits, 1 miss).
  2. `JsonProjectRepository.list()` reads projects in parallel and reuses file-stamp-checked summaries; `load()` reuses the decoded project while the file stamp is unchanged: list of 40 projects (200 clips each) 436 ms -> 16 ms warm (cold first read after cache clear 457 ms, slightly slower than before because of the stamp check), load of one project 20 times 118 ms -> 4 ms. A file changed outside the app is still decoded again (tested).
- Release: `pubspec.yaml` version `1.1.0+14`, installer name `ZERON-AI-Video-Studio-1.1.0-setup.exe` (version read from pubspec in CI). CI now silently installs the built installer into a temp folder and checks the installed files `zeron_ai_video_studio.exe`, `ffmpeg.exe`, `ffprobe.exe`, `whisper\whisper-cli.exe`, `llama\llama-cli.exe`, and runs the installed `ffmpeg.exe -version`. Arabic `README.md` and `RELEASE_NOTES_1.1.0_AR.md` added. No secrets: a scan of tracked source/config files found only environment-variable names (`SUPERWALL_*` Dart defines, `GITHUB_TOKEN` in instructions), no key values.

### Measured locally (Linux, FFmpeg 6.1.1 without NVENC, RTX 2060 target not available here)
- Encoder detection: `h264Nvenc=false hevcNvenc=false encoder=libx264 nvencVerifiedOnGpu=false note="no nvenc encoder listed in this ffmpeg build"`.
- 1080p presets, generated 2 s testsrc2 clip at 30 fps, codec h264, libx264:
  - fast (draft, ultrafast, CRF 30): 1449 ms, size 2146098 B, measured 8584 kbit/s.
  - balanced (standard, veryfast, CRF 26): 1832 ms, size 802034 B, measured 3208 kbit/s.
  - quality (high, medium, CRF 22): 2868 ms, size 1616878 B, measured 6468 kbit/s.
- Fallback export with the detected capability: encoder libx264, codec h264, 21058 B, decode exit 0.
- GPU queue: two jobs -> max concurrent 1, order [1,2,3], waiting notes [1,2], cancelled waiting job never ran. Two concurrent real exports: job 2 stages `[prepare, queued, encode, done]`, both files valid, queue empty after.
- Speed fixes: see before/after above.
- Local full suite: `flutter analyze` 0 issues; `flutter test` 491 passed, 8 skipped, exit 0 (Phase 14 tests: 8 passed). The skipped tests are the Whisper/LLM model tests that need model files absent on this machine; CI downloads them and runs the Whisper tests.

### NVENC honesty
- NVENC was NOT run on a real NVIDIA GPU here and CI has no GPU. What is verified: the detection path (lists encoders, runs a real short encode, returns false without NVENC), the NVENC argument builder (unit-checked via simulated capability), the libx264/libx265 fallback with a real export on CI, and the Arabic encoder/waiting messages. NVENC speed and image quality on an RTX 2060 are unmeasured.

### Audit: phases 7-14 features, engine, license, where measured
| Phase | Feature | Engine / model | License | Measured |
|---|---|---|---|---|
| 7 | AI director (plan from transcript/brief) | RuleBasedDirector (own Dart) + local LLM through llama.cpp with Qwen2.5-0.5B-Instruct GGUF (downloaded on demand) | own code; llama.cpp MIT; Qwen2.5 Apache-2.0 | rule-based path: local tests; LLM path: CI only (model downloaded there), skipped locally without a model |
| 8 | Arabic speech analysis, WER check, Arabic subtitle burn-in | whisper.cpp + Whisper models (downloaded on demand); libass inside FFmpeg | whisper.cpp MIT; Whisper models MIT; FFmpeg LGPL/GPL build | measured in CI (Whisper model present there); skipped locally when the model is missing |
| 9 | Scene detection and shorts export | FFmpeg scene filter and libx264/aac (bundled FFmpeg) | FFmpeg LGPL/GPL build | measured locally and in CI (Phase 9 run) |
| 10 | Camera switching by speaker | own Dart DSP (RMS, FFT centroid, ZCR, k-means) + FFmpeg xfade/acrossfade; optional transcript cues from whisper.cpp | own code; whisper.cpp MIT | measured locally and in CI (synthetic two-angle clip) |
| 11 | Masks, object erase, background removal, face blur | own Dart classical image code; no model | own code | measured locally and in CI (synthetic clips) |
| 12 | Colour grade/match, upscale, slow motion, stabilisation, denoise, voice isolation, balance | own Dart grade and LUT; FFmpeg lanczos/unsharp, minterpolate, vidstab, hqdn3d, nlmeans, afftdn, loudnorm; Real-ESRGAN optional download | own code; FFmpeg LGPL/GPL; vid.stab GPL-2.0-or-later; Real-ESRGAN BSD-3 | measured locally and in CI, except Real-ESRGAN inference (never measured; download/missing-model path only) |
| 13 | Local style learning, plan, deletion | own Dart (no model, offline) | own code | measured locally and in CI on synthetic projects; no real owner projects/footage |
| 14 | NVENC detection, real presets, GPU queue, speed caches | bundled FFmpeg encoders (libx264/libx265, NVENC when present); own Dart queue and caches | FFmpeg LGPL/GPL; NVENC through FFmpeg's NVIDIA interface (not measured on GPU) | detection + fallback + queue + caches measured locally and on CI (CPU-only); NVENC on a real GPU never measured |

## CI Results (code commit 95ac5592d16f4cd38b01190ba546aba1416ee9de)
- windows-desktop: run 53200502095 (success) https://github.com/dmanmhmwd8-hash/zeron-ai-video-studio/actions/runs/53200502095 ; commit 95ac5592d16f4cd38b01190ba546aba1416ee9de
  - portable zeron-windows-portable: 146,634,446 bytes
  - installer zeron-windows-installer: 97,636,592 bytes
- main: run 53202391602 (success) https://github.com/dmanmhmwd8-hash/zeron-ai-video-studio/actions/runs/53202391602 ; commit 95ac5592d16f4cd38b01190ba546aba1416ee9de
  - portable zeron-windows-portable: 146,634,449 bytes
  - installer zeron-windows-installer: 97,630,594 bytes
- Both runs are green on the same commit; the `main` branch was force-synchronized to this commit. This STATUS.md update is a later commit on both branches marked `[skip ci]`; the code tested by the two runs above is 95ac5592d16f4cd38b01190ba546aba1416ee9de.

## Earlier CI Results (code commit 98dafbfc7135fd1ba32970138209491c197f7526)
- windows-desktop: run 53065857495 (success) https://github.com/dmanmhmwd8-hash/zeron-ai-video-studio/actions/runs/53065857495 ; commit 98dafbfc7135fd1ba32970138209491c197f7526
  - portable zeron-windows-portable: 146629347 bytes
  - installer zeron-windows-installer: 97637136 bytes
- main: run 53067668155 (success) https://github.com/dmanmhmwd8-hash/zeron-ai-video-studio/actions/runs/53067668155 ; commit 98dafbfc7135fd1ba32970138209491c197f7526
  - portable zeron-windows-portable: 146629340 bytes
  - installer zeron-windows-installer: 97629132 bytes
- Both runs are green on the same commit; the `main` branch was force-synchronized to this commit. This STATUS.md update is a later commit on both branches marked `[skip ci]`; the code tested by the two runs above is 98dafbfc7135fd1ba32970138209491c197f7526.

## Earlier CI Results (code commit b11cbc8c1a2c0702a668281d65c38f660f5144ec)
- windows-desktop: run 53049905339 (success) https://github.com/dmanmhmwd8-hash/zeron-ai-video-studio/actions/runs/53049905339 ; commit b11cbc8c1a2c0702a668281d65c38f660f5144ec
  - portable zeron-windows-portable: 146568707 bytes
  - installer zeron-windows-installer: 97588024 bytes
- main: run 53052362242 (success) https://github.com/dmanmhmwd8-hash/zeron-ai-video-studio/actions/runs/53052362242 ; commit b11cbc8c1a2c0702a668281d65c38f660f5144ec
  - portable zeron-windows-portable: 146568703 bytes
  - installer zeron-windows-installer: 97581769 bytes
- The first Phase 12 run 53046801449 (commit 24331d66) failed 3 tests on Windows (477 passed, 3 failed, 4 skipped): (1) vidstab filter option with a Windows drive path in the filtergraph, (2) the audio denoise/voice isolation test, because the Arabic espeak-ng voice wrote a silent wav on that runner, (3) the balance test, which then measured LUFS on a silent voice stem. Fixes: `exportStabilized` runs both vidstab passes with the working directory set to the temp dir and a relative `transforms.trf` name (commit 677d0d93); the audio tests try the default espeak-ng voice first and reject wavs under 2000 bytes (commit b11cbc8c). The measured numbers in the Windows run matched the local run (grade, colour match, upscale, slow motion, denoise, stabilisation, audio and balance all printed their MEASURED lines).
- The `main` branch was force-synchronized to this commit. This STATUS.md update is a later commit on both branches marked `[skip ci]`; the code tested by the two runs above is b11cbc8c1a2c0702a668281d65c38f660f5144ec.

## Earlier CI Results (code commit 81e89cdbb54899c5d2e2c4d7d54383b61869d32b)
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
