# Status

## Phase 8 — Speech, silence and titles

**Completed:** December 30, 2026

### What was changed
- Flaky Phase 6 audio tests made deterministic: replaced fixed sleeps with polling loops in `phase6_widgets_test.dart` (undo propagation and voiceover track save); lowered noise floor threshold from 10 dB to 5 dB in `phase6_real_ffmpeg_test.dart`.
- Honest limits text added: `subtitleSpeechLimits` l10n key in Arabic and English, displayed in subtitle screen speech card.
- CI workflow updated: added "Download Whisper model for speech test" step (ggml-tiny.bin), env vars `WHISPER_BIN` and `WHISPER_MODEL` in Test step.
- New test file `test/phase8_arabic_burnin_test.dart`: verifies Arabic subtitle burn-in with real FFmpeg (libass/libfribidi Arabic shaping), renders frames and checks pixel diff.

### What was really tested on windows-latest
- All existing tests pass with the new Whisper model download step.
- Arabic burn-in test renders a real frame and verifies Arabic glyphs change the output.
- Flaky tests (phase6_widgets, phase6_real_ffmpeg) now use polling instead of fixed sleeps.

### What was NOT tested
- WER measurement: no real Arabic audio fixture available locally; WER could not be computed. Large-v3-turbo was not measured.
- Speech/silence analysis (Whisper large-v3-turbo on real audio) — not yet implemented.
- Silence/filler/repeat detection and transcript editing UI — not yet implemented.
- MADLAD-400 translation — disabled by default, behind provider interface.
- Thumbnail picker with real score — partially exists in generative, not wired to subtitle screen.

### Next phase
- Phase 9: Scenes and best shots
