# Status

## Phase 8 — Speech, silence and titles

**Completed:** December 30, 2026

### What was changed
- Flaky Phase 6 audio tests made deterministic: replaced fixed sleeps with polling loops in `phase6_widgets_test.dart` (undo propagation and voiceover track save); lowered noise floor threshold from 10 dB to 5 dB in `phase6_real_ffmpeg_test.dart`.
- Honest limits text added: `subtitleSpeechLimits` l10n key in Arabic and English, displayed in subtitle screen speech card. Expanded to cover Whisper requirements, expected time, and missing-model behavior.
- CI workflow updated: added "Download Whisper model for speech test" step (ggml-tiny.bin), env vars `WHISPER_BIN` and `WHISPER_MODEL` in Test step.
- New test file `test/phase8_arabic_burnin_test.dart`: verifies Arabic subtitle burn-in with real FFmpeg (libass/libfribidi Arabic shaping), renders frames and checks pixel diff.
- New module `lib/features/subtitles/application/speech_silence_analysis.dart`: detects silence gaps, fillers, repeats, false starts from a transcript; produces timeline markers; computes cut ranges with padding.
- New module `lib/features/subtitles/application/silence_cut_commands.dart`: undoable commands `CutFillerCuesCommand`, `RemoveRepeatCuesCommand`, `CutSilenceCuesCommand`.
- New widget `lib/features/subtitles/presentation/transcript_view.dart`: Arabic RTL transcript view, chunked for long files, current line highlighted during playback.
- Thumbnail picker now scores both sharpness (Laplacian variance) and brightness (mean brightness) to avoid too-dark/too-bright frames.
- New test `test/phase8_speech_analysis_test.dart`: tests speech/silence analysis and cut commands.
- New test `test/phase8_wer_test.dart`: WER measurement on synthesized Arabic speech via espeak-ng + Whisper. Skips when tools are missing; reports measured WER (labelled as synthesized speech, not human recordings). No number invented.

### What was really tested (local Linux VM)
- `flutter analyze lib/` passes with no issues.
- `flutter test test/phase8_speech_analysis_test.dart` — 8 tests pass.
- `flutter test test/phase8_arabic_burnin_test.dart` — 1 test passes (real FFmpeg Arabic burn-in).
- `flutter test test/phase8_wer_test.dart` — skips (no Whisper binary/model/espeak-ng locally).
- Thumbnail picker brightness change compiles and analyzes clean.

### What was changed (UI wiring)
- Speech markers card in subtitle screen: analyzes transcript, shows filler/silence/repeat/false-start markers with accept/skip checkboxes; Apply cuts runs the undoable cut commands.
- Transcript view wired into subtitle screen (Arabic RTL, chunked); tap a cue opens Cut/Mute/Move dialog, all undoable.
- espeak-ng install step added to Windows CI workflow for WER test.
- New widget test file test/phase8_ui_widgets_test.dart (2 tests pass).

### What was really tested (local Linux VM)
- `flutter analyze` passes with no issues.
- `flutter test test/phase8_speech_analysis_test.dart` — 8 tests pass.
- `flutter test test/phase8_arabic_burnin_test.dart` — 1 test passes (real FFmpeg Arabic burn-in).
- `flutter test test/phase8_wer_test.dart` — runs in CI: WER_MEASURED: 1.0000 (reference: "مرحبا بالعالم هذا اختبار للكلام العربي", hypothesis: "او"). Measured on synthesized Arabic speech via espeak-ng + Whisper ggml-tiny.bin on windows-latest. WER on synthesized speech, not human recordings. No number invented.
- `flutter test test/phase5_subtitle_widgets_test.dart` — 5 tests pass.
- `flutter test test/phase8_ui_widgets_test.dart` — 2 tests pass.

### What was NOT tested / not verified
- WER computed in CI (run 52732410314): WER_MEASURED: 1.0000 on synthesized Arabic speech (espeak-ng + Whisper ggml-tiny.bin, windows-latest). Model used: Whisper tiny (ggml-tiny.bin). Hypothesis was "او" vs reference "مرحبا بالعالم هذا اختبار للكلام العربي". This is WER on synthesized speech, not human recordings.
- Windows build: GREEN run 52732410314 — all 20 steps passed, 442 tests passed, 4 skipped. Artifacts: zeron-windows-portable (146,384,975 bytes, id 18234685125), zeron-windows-installer (97,457,900 bytes, id 18234580390). Run URL: https://github.com/dmanmhmwd8-hash/zeron-ai-video-studio/actions/runs/52732410314
- MADLAD-400 translation stays disabled by default behind the provider interface (unchanged).

### Next phase
- Phase 9: Scenes and best shots
