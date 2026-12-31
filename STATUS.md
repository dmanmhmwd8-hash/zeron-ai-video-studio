# Status

## Phase 8 — Speech, silence and titles

**Completed:** December 31, 2026

### What Phase 8 really does
- Arabic subtitle burn-in verified with real FFmpeg (libass/libfribidi shaping) on a real frame.
- Silence/filler/repeat/false-start detection from a transcript, with undoable cut commands.
- Arabic RTL transcript view (chunked, current line highlighted).
- Thumbnail picker scores sharpness (Laplacian variance) and brightness.
- WER measurement on real human Arabic speech via Whisper (large-v3-turbo q5_0), with Arabic normalization (strip diacritics/tatweel, unify alef/ya/ta-marbuta, drop punctuation and extra spaces). Both raw and normalized WER are reported for the same clips.
- espeak-ng synthesized clip is informational only; synthesized speech was not usable (Whisper hallucinated "اشتركوا في القناة" on the espeak output instead of the reference), so it is never presented as a WER result.

### Measured WER (CI, windows-latest, run 52941692377, commit 516f25cc)
Model: Whisper `ggml-large-v3-turbo-q5_0.bin` (large-v3-turbo q5_0), language `ar`, plain flags `-m model -f wav -ojf -l ar -np`. Default model downloaded in-app on request.

Real human clips (scored):
- Common Voice 18.0 Arabic, clip `common_voice_ar_27141077.mp3`, CC0 1.0 (redistributed via abedbanna/Sygma-ASR-Arabic). Reference: "كانت ليلى وسط الطّريق". Raw WER 0.2500; normalized WER 0.0000 (difference is only the shadda on الطّريق).
- MASC test split, clip `v_Ma1Vf_wDs_76.52.wav`, CC BY 4.0 (redistributed via abedbanna/Sygma-ASR-Arabic). Reference: "وحرك ابهامك وحاول اتشيل كتاب". Raw WER 0.6000; normalized WER 0.4000 (alef-hamza unification removes one substitution).

Informational only (not scored): espeak-ng synthesized Arabic ("مرحبا بالعالم هذا اختبار للكلام العربي") transcribed as "اشتركوا في القناة" (large-v3-turbo) / "بابي الادم..." (tiny); WER ~1.0. Synthesized speech is not usable, so it is excluded from scoring.

### What was really tested (local Linux VM)
- `flutter analyze` — no issues found.
- `flutter test test/phase8_speech_analysis_test.dart` — 8 tests pass.
- `flutter test test/phase8_arabic_burnin_test.dart` — 1 test passes (real FFmpeg Arabic burn-in).
- `flutter test test/phase8_ui_widgets_test.dart` — 2 tests pass.
- `flutter test test/phase8_wer_test.dart` — skips (no Whisper binary/model locally).
- `flutter test test/phase9_scenes_test.dart` — 5 tests pass.

### What was NOT tested / not verified
- No hand-run of the GUI on Windows by me; only automated tests and CI.
- WER numbers above confirmed from CI run 52941692377 (WER_NORMALIZED printed by the test).
- MADLAD-400 translation stays disabled by default behind the provider interface.

## CI (final, December 31, 2026)

Both branches green with the portable and installer artifacts.

- main: run https://github.com/dmanmhmwd8-hash/zeron-ai-video-studio/actions/runs/52941540840, commit 62f6d73361242212735a5de6bee9cb78a01612dd. Portable 146,385,720 bytes; installer 97,453,501 bytes.
- windows-desktop: run https://github.com/dmanmhmwd8-hash/zeron-ai-video-studio/actions/runs/52941692377, commit 516f25ccd3df6e8a583f85ff252106b94618339f. Portable 146,385,104 bytes; installer 97,457,446 bytes.

## Phase 9 — Scenes, shots, shorts, tracking and vertical

**In progress:** December 31, 2026

### What was added
- `lib/features/scenes/application/scene_services.dart`: scene/shot detection via FFmpeg `scdet` (scene score + shot boundary merge), best-shot ranking from measured signals (sharpness, exposure, motion, audio level, face presence), frame analysis (Laplacian sharpness + exposure), subject tracking via frame-difference centroid fallback, and vertical shorts export (1080x1920, tracked crop, optional subtitle burn-in, NVENC when available else libx264).
- `test/phase9_scenes_test.dart`: 5 tests (multi-shot scene detection, deterministic ranking, frame analysis, tracking movement, real vertical shorts export verified with ffprobe).
- Tracking is a real measured fallback (frame-difference centroid), not MediaPipe; no unclear/non-commercial model licenses. MediaPipe/SAM 2.1/MobileSAM/BiRefNet deferred to Phase 11.

### Tested vs untested
Tested: scene detection on a generated multi-shot clip; ranking determinism; frame metrics finite; tracking produces measurable movement; shorts export produces real 1080x1920 files with audio and duration in range.
Untested: Arabic RTL UI screens and route wiring for Phase 9; background jobs with progress/cancel; one-model-on-GPU-at-a-time scheduling; CPU fallback on target hardware (RTX 2060 6GB / Ryzen 7 4800 / 16GB); subject tracking quality on real footage; NVENC path (not available in local FFmpeg).

### Next phase
- Phase 10: Audio, voice and music.
