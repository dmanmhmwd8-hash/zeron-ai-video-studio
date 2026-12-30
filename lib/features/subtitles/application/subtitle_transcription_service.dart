import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/core/utils/id_generator.dart';
import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/engines/subtitle_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/speech_to_text_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/whisper_cpp_engine.dart';

/// Splits recognised words into subtitle cues.
///
/// A new cue starts when there is a pause of at least [pauseMs] between words,
/// or when the cue reaches [maxWords] words, [maxChars] characters or
/// [maxDurationMs] milliseconds, or after sentence-ending punctuation. Cue
/// text joins the words with single spaces; word timings stay on each cue.
List<SubtitleCue> groupWordsIntoCues(
  List<SpeechWord> words, {
  required String Function() newId,
  int maxWords = 8,
  int maxChars = 42,
  int maxDurationMs = 5000,
  int pauseMs = 700,
}) {
  final sorted = [
    for (final w in words)
      if (w.text.trim().isNotEmpty && w.endMs > w.startMs) w,
  ]..sort((a, b) => a.startMs.compareTo(b.startMs));
  final cues = <SubtitleCue>[];
  final current = <SpeechWord>[];

  String joinText(List<SpeechWord> list) {
    final buffer = StringBuffer();
    for (final word in list) {
      final text = word.text.trim();
      if (buffer.isEmpty) {
        buffer.write(text);
        continue;
      }
      // No space before closing punctuation, question marks and commas.
      if (RegExp(r'^[,.;:!?،؛؟]').hasMatch(text)) {
        buffer.write(text);
      } else {
        buffer.write(' $text');
      }
    }
    return buffer.toString();
  }

  void flush() {
    if (current.isEmpty) return;
    cues.add(
      SubtitleCue(
        id: newId(),
        startMs: current.first.startMs,
        endMs: current.last.endMs,
        text: joinText(current),
        words: [
          for (final w in current) SubtitleWord(text: w.text.trim(), startMs: w.startMs, endMs: w.endMs),
        ],
      ),
    );
    current.clear();
  }

  for (final word in sorted) {
    if (current.isNotEmpty) {
      final last = current.last;
      final gap = word.startMs - last.endMs;
      final textSoFar = joinText(current);
      final withWord = joinText([...current, word]);
      final duration = word.endMs - current.first.startMs;
      if (gap >= pauseMs ||
          current.length >= maxWords ||
          withWord.length > maxChars ||
          duration > maxDurationMs) {
        flush();
      } else if (textSoFar.isNotEmpty) {
        // keep building the current cue
      }
    }
    current.add(word);
    final text = word.text.trim();
    if (RegExp(r'[.!?…؟]$').hasMatch(text)) {
      flush();
    }
  }
  flush();
  return cues;
}

/// Runs the local speech engine on one media file and returns subtitle cues
/// on the timeline.
///
/// Audio is extracted with FFmpeg to a 16 kHz mono WAV in [scratchDirectory];
/// the WAV is deleted after the run. Word timings are shifted by
/// [timelineStartMs], so a clip that starts at 4 s on the timeline gives cues
/// at 4 s and later.
class SubtitleTranscriptionService {
  SubtitleTranscriptionService({
    required this.runner,
    required this.scratchDirectory,
    required this.speech,
    required this.subtitles,
    IdGenerator? ids,
  }) : _ids = ids ?? IdGenerator();

  final FfmpegRunner runner;
  final Directory scratchDirectory;
  final SpeechToTextEngine speech;
  final SubtitleEngine subtitles;
  final IdGenerator _ids;

  int _counter = 0;

  Future<SpeechEngineStatus> status() => speech.status();

  Future<List<SubtitleCue>> transcribeMedia({
    required String filePath,
    int sourceStartMs = 0,
    int? sourceDurationMs,
    int timelineStartMs = 0,
    String? languageCode,
    void Function(double progress)? onProgress,
  }) async {
    final current = await speech.status();
    if (!current.ready) {
      if (current.state == SpeechEngineState.missingModel) {
        throw EngineException('stt_missing_model', current.message ?? 'The Whisper model is not installed.');
      }
      throw EngineException('stt_unavailable', current.message ?? 'The local speech engine is not installed.');
    }
    if (!File(filePath).existsSync()) {
      throw EngineException('media_not_found', 'Media file does not exist: $filePath');
    }
    await scratchDirectory.create(recursive: true);
    _counter++;
    final wavPath = p.join(
      scratchDirectory.path,
      'stt_${DateTime.now().microsecondsSinceEpoch}_$_counter.wav',
    );
    onProgress?.call(0.05);
    try {
      final args = whisperAudioExtractArgs(
        inputPath: filePath,
        outputWavPath: wavPath,
        startMs: sourceStartMs,
        durationMs: sourceDurationMs,
      );
      final result = await runner.start(args).result;
      if (!result.success) {
        throw EngineException(
          'audio_extract_failed',
          'Could not extract audio (exit ${result.lexitCode}). ${result.logTail}',
        );
      }
      final wavFile = File(wavPath);
      if (!await wavFile.exists() || await wavFile.length() < 44) {
        throw const EngineException('audio_extract_failed', 'The extracted audio file is empty.');
      }
      onProgress?.call(0.2);
      final transcript = await speech.transcribe(
        audioPath: wavPath,
        languageCode: languageCode,
        onProgress: (value) => onProgress?.call(0.2 + value.clamp(0.0, 1.0) * 0.8),
      );
      final shifted = [
        for (final word in transcript.words)
          SpeechWord(
            text: word.text,
            startMs: word.startMs + timelineStartMs,
            endMs: word.endMs + timelineStartMs,
          ),
      ],
      final cues = groupWordsIntoCues(shifted, newId: () => _ids.next('sub'));
      onProgress?.call(1);
      return cues;
    } finally {
      try {
        final wavFile = File(wavPath);
        if (await wavFile.exists()) await wavFile.delete();
      } catch (_) {
        // Temporary file cleanup  is best effort.
      }
    }
  }
}
