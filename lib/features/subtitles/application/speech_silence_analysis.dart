import 'package:zeron_ai_video_studio/features/subtitles/engines/speech_to_text_engine.dart';

/// Kind of a marker found by the speech/silence analysis.
enum SpeechMarkerKind { speech, silence, filler, repeat, falseStart }

/// One marker on the timeline produced by the analysis.
class SpeechMarker {
  const SpeechMarker({
    required this.id,
    required this.kind,
    required this.startMs,
    required this.endMs,
    required this.label,
    this.accepted = false,
  });

  final String id;
  final SpeechMarkerKind kind;
  final int startMs;
  final int endMs;
  final String label;

  /// Whether the owner accepted this marker for cutting.
  final bool accepted;

  int get durationMs => endMs - startMs;

  SpeechMarker copyWith({bool? accepted}) => SpeechMarker(
        id: id,
        kind: kind,
        startMs: startMs,
        endMs: endMs,
        label: label,
        accepted: accepted ?? this.accepted,
      );
}

/// Configuration for the silence/filler/repeat analysis.
class SpeechAnalysisConfig {
  const SpeechAnalysisConfig({
    this.minSilenceMs = 500,
    this.paddingMs = 80,
    this.minGapMs = 200,
    this.fillerWords = const {
      'أه', 'أمم', 'يعني', 'مثل', 'كذا', 'ها', 'أو', 'uh', 'um', 'like',
      'you', 'know', 'so', 'well', 'basically', 'actually',
    },
  });

  /// Minimum gap between words to count as silence.
  final int minSilenceMs;

  /// Padding kept around cuts so no word is clipped.
  final int paddingMs;

  /// Minimum gap length for a cut.
  final int minGapMs;

  /// Words treated as fillers.
  final Set<String> fillerWords;
}

/// Analyzes a transcript (list of timed words) and returns markers.
class SpeechSilenceAnalyzer {
  const SpeechSilenceAnalyzer({this.config = const SpeechAnalysisConfig()});

  final SpeechAnalysisConfig config;

  List<SpeechMarker> analyze(List<SpeechWord> words, {String idPrefix = 'm'}) {
    final filtered = [for (final w in words) if (w.text.trim().isNotEmpty) w];
    filtered.sort((a, b) => a.startMs.compareTo(b.startMs));
    final sorted = filtered;
    final markers = <SpeechMarker>[];
    var counter = 0;
    String nextId() => '${idPrefix}_${counter++}';

    // Silence gaps between words.
    for (var i = 0; i + 1 < sorted.length; i++) {
      final gap = sorted[i + 1].startMs - sorted[i].endMs;
      if (gap >= config.minSilenceMs) {
        markers.add(SpeechMarker(
          id: nextId(),
          kind: SpeechMarkerKind.silence,
          startMs: sorted[i].endMs,
          endMs: sorted[i + 1].startMs,
          label: 'silence ${gap}ms',
        ));
      }
    }

    // Fillers.
    for (final w in sorted) {
      final normalized = w.text.trim().toLowerCase().replaceAll(RegExp(r'[^\w\u0600-\u06FF]'), '');
      if (config.fillerWords.contains(normalized)) {
        markers.add(SpeechMarker(
          id: nextId(),
          kind: SpeechMarkerKind.filler,
          startMs: w.startMs,
          endMs: w.endMs,
          label: 'filler: ${w.text}',
        ));
      }
    }

    // Repeats: consecutive duplicate words.
    for (var i = 1; i < sorted.length; i++) {
      final prev = sorted[i - 1].text.trim().toLowerCase();
      final curr = sorted[i].text.trim().toLowerCase();
      if (prev.isNotEmpty && prev == curr) {
        markers.add(SpeechMarker(
          id: nextId(),
          kind: SpeechMarkerKind.repeat,
          startMs: sorted[i].startMs,
          endMs: sorted[i].endMs,
          label: 'repeat: ${sorted[i].text}',
        ));
      }
    }

    // False starts: short word followed by a longer word sharing the prefix.
    for (var i = 0; i + 1 < sorted.length; i++) {
      final first = sorted[i].text.trim();
      final second = sorted[i + 1].text.trim();
      if (first.length >= 2 && first.length < second.length && second.toLowerCase().startsWith(first.toLowerCase().substring(0, (first.length / 2).ceil()))) {
        markers.add(SpeechMarker(
          id: nextId(),
          kind: SpeechMarkerKind.falseStart,
          startMs: sorted[i].startMs,
          endMs: sorted[i].endMs,
          label: 'false start: ${sorted[i].text}',
        ));
      }
    }

    markers.sort((a, b) => a.startMs.compareTo(b.startMs));
    return markers;
  }

  /// Returns only markers of a given kind.
  List<SpeechMarker> markersOfKind(List<SpeechMarker> markers, SpeechMarkerKind kind) =>
      [for (final m in markers) if (m.kind == kind) m];

  /// Computes the cut ranges (startMs, endMs) for accepted markers, applying
  /// padding and minimum gap length.
  List<(int, int)> cutRanges(List<SpeechMarker> accepted) {
    final ranges = <(int, int)>[];
    for (final m in accepted) {
      final start = m.startMs + config.paddingMs;
      final end = m.endMs - config.paddingMs;
      if (end - start >= config.minGapMs) {
        ranges.add((start, end));
      } else if (m.endMs - m.startMs >= config.minGapMs) {
        ranges.add((m.startMs, m.endMs));
      }
    }
    return ranges;
  }
}
