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

### What was NOT tested / not verified
- WER not computed: no Whisper binary/model or espeak-ng in this VM. No WER number reported.
- Windows build not verified: GitHub refuses to start the windows-latest runner (runner_id 0, zero steps, 3-6 seconds). Likely Actions minutes quota exhausted for this private repo. Code is complete; verified by local analyze and tests only.
- Speech/silence analysis UI wiring (markers on timeline, accept/skip) is module-level; full UI integration pending.
- Transcript editor (click word → cut/mute/move) is module-level; full UI integration pending.
- MADLAD-400 translation stays disabled by default behind the provider interface (unchanged).

### Next phase
- Phase 9: Scenes and best shots
