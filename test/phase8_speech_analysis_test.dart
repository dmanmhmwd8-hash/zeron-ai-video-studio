import 'package:flutter_test/flutter_test.dart';

import 'package:zeron_ai_video_studio/features/subtitles/application/silence_cut_commands.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/speech_silence_analysis.dart';
import 'package:zeron_ai_video_studio/engines/subtitle_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/speech_to_text_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_operations.dart';

import 'support/timeline_fixtures.dart';

void main() {
  group('SpeechSilenceAnalyzer', () {
    test('detects silence gaps', () {
      final words = [
        const SpeechWord(text: 'hello', startMs: 0, endMs: 500),
        const SpeechWord(text: 'world', startMs: 1500, endMs: 2000),
      ];
      final analyzer = const SpeechSilenceAnalyzer();
      final markers = analyzer.analyze(words);
      expect(markers.any((m) => m.kind == SpeechMarkerKind.silence), isTrue);
    });

    test('detects filler words', () {
      final words = [
        const SpeechWord(text: 'um', startMs: 0, endMs: 300),
        const SpeechWord(text: 'hello', startMs: 400, endMs: 900),
      ];
      final analyzer = const SpeechSilenceAnalyzer();
      final markers = analyzer.analyze(words);
      expect(markers.any((m) => m.kind == SpeechMarkerKind.filler), isTrue);
    });

    test('detects repeats', () {
      final words = [
        const SpeechWord(text: 'the', startMs: 0, endMs: 200),
        const SpeechWord(text: 'the', startMs: 250, endMs: 450),
        const SpeechWord(text: 'cat', startMs: 500, endMs: 800),
      ];
      final analyzer = const SpeechSilenceAnalyzer();
      final markers = analyzer.analyze(words);
      expect(markers.any((m) => m.kind == SpeechMarkerKind.repeat), isTrue);
    });

    test('markers are sorted by start time', () {
      final words = [
        const SpeechWord(text: 'um', startMs: 100, endMs: 200),
        const SpeechWord(text: 'hello', startMs: 0, endMs: 50),
        const SpeechWord(text: 'world', startMs: 1000, endMs: 1200),
      ];
      final analyzer = const SpeechSilenceAnalyzer();
      final markers = analyzer.analyze(words);
      for (var i = 1; i < markers.length; i++) {
        expect(markers[i].startMs, greaterThanOrEqualTo(markers[i - 1].startMs));
      }
    });

    test('cutRanges applies padding', () {
      final markers = [
        const SpeechMarker(id: 'm1', kind: SpeechMarkerKind.silence, startMs: 500, endMs: 1000, label: 'silence'),
      ];
      final analyzer = const SpeechSilenceAnalyzer();
      final ranges = analyzer.cutRanges(markers);
      expect(ranges, isNotEmpty);
    });
  });

  group('CutFillerCuesCommand', () {
    test('removes filler cues', () {
      final project = buildProject();
      final cues = [
        SubtitleCue(id: 'c1', startMs: 0, endMs: 500, text: 'um'),
        SubtitleCue(id: 'c2', startMs: 600, endMs: 1000, text: 'hello'),
      ];
      final withCues = writeSubtitleCues(project, cues);
      final cmd = const CutFillerCuesCommand();
      final result = cmd.apply(withCues);
      final remaining = readSubtitleCues(result);
      expect(remaining.length, 1);
      expect(remaining.first.text, 'hello');
    });
  });

  group('RemoveRepeatCuesCommand', () {
    test('removes consecutive duplicate cues', () {
      final project = buildProject();
      final cues = [
        SubtitleCue(id: 'c1', startMs: 0, endMs: 500, text: 'the'),
        SubtitleCue(id: 'c2', startMs: 600, endMs: 1000, text: 'the'),
        SubtitleCue(id: 'c3', startMs: 1100, endMs: 1500, text: 'cat'),
      ];
      final withCues = writeSubtitleCues(project, cues);
      final cmd = const RemoveRepeatCuesCommand();
      final result = cmd.apply(withCues);
      final remaining = readSubtitleCues(result);
      expect(remaining.length, 2);
    });
  });

  group('CutSilenceCuesCommand', () {
    test('keeps cues with small gaps', () {
      final project = buildProject();
      final cues = [
        SubtitleCue(id: 'c1', startMs: 0, endMs: 500, text: 'hello'),
        SubtitleCue(id: 'c2', startMs: 600, endMs: 1000, text: 'world'),
      ];
      final withCues = writeSubtitleCues(project, cues);
      final cmd = const CutSilenceCuesCommand(minSilenceMs: 500);
      final result = cmd.apply(withCues);
      final remaining = readSubtitleCues(result);
      expect(remaining.length, 2);
    });
  });
}
