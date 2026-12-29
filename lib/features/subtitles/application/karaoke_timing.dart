import 'package:zeron_ai_video_studio/engines/subtitle_engine.dart';

/// One piece of a karaoke line: a spoken word or an empty gap.
class KaraokeChunk {
  const KaraokeChunk({required this.text, required this.durationCs, required this.isWord});

  /// Text shown during this chunk. Empty for a silent gap.
  final String text;

  /// Duration in centiseconds (the ASS `\k` unit).
  final int durationCs;

  /// True when the chunk is a spoken word, false for a gap.
  final bool isWord;
}

/// Karaoke timing of one cue: the full cue duration and its chunks, in order.
///
/// The chunks always add up to the cue duration in centiseconds. Words are
/// clamped to the cue range; the gaps before, between and after words become
/// empty chunks so the highlight stays in step with the audio.
class KaraokeTiming {
  const KaraokeTiming({required this.chunks, required this.totalCs});

  final List<KaraokeChunk> chunks;
  final int totalCs;

  bool get hasWords => chunks.any((chunk) => chunk.isWord);
}

/// Builds karaoke chunks for [cue] from its word timings.
///
/// Without words, the whole cue is one chunk with the cue text. Words are
/// sorted by start time and clamped to `[startMs, endMs]`; overlapping words
/// are trimmed so the sum of the chunks never changes the cue length.
KaraokeTiming karaokeTimingForCue(SubtitleCue cue) {
  final totalMs = cue.endMs - cue.startMs;
  if (totalMs <= 0) {
    return KaraokeTiming(chunks: const [KaraokeChunk(text: '', durationCs: 0, isWord: false)], totalCs: 0);
  }
  final words = [
    for (final w in cue.words)
      if (w.text.trim().isNotEmpty) w,
  ]..sort((a, b) => a.startMs.compareTo(b.startMs));

  if (words.isEmpty) {
    return KaraokeTiming(
      chunks: [KaraokeChunk(text: cue.text.trim(), durationCs: (totalMs / 10).round(), isWord: false)],
      totalCs: (totalMs / 10).round(),
    );
  }

  final chunks = <KaraokeChunk>[];
  var cursor = cue.startMs;
  for (final word in words) {
    final start = word.startMs.clamp(cue.startMs, cue.endMs);
    final end = word.endMs.clamp(start, cue.endMs);
    if (start > cursor) {
      chunks.add(KaraokeChunk(text: '', durationCs: ((start - cursor) / 10).round(), isWord: false));
      cursor = start;
    }
    if (end <= cursor) continue;
    final text = word.text.trim();
    chunks.add(KaraokeChunk(text: '$text ', durationCs: ((end - cursor) / 10).round(), isWord: true));
    cursor = end;
  }
  if (cursor < cue.endMs) {
    chunks.add(KaraokeChunk(text: '', durationCs: ((cue.endMs - cursor) / 10).round(), isWord: false));
  }
  final totalCs = chunks.fold<int>(0, (sum, chunk) => sum + chunk.durationCs);
  return KaraokeTiming(chunks: chunks, totalCs: totalCs);
}

/// ASS karaoke tags for [cue]: `{\k12}Hello {\k8}world `. Non-karaoke cues
/// get the plain text with no tags.
String karaokeAssText(SubtitleCue cue, {required bool karaoke}) {
  if (!karaoke) return cue.text.trim().replaceAll(RegExp(r'\r\n|\r|\n'), '\\N');
  final timing = karaokeTimingForCue(cue);
  if (!timing.hasWords) return cue.text.trim().replaceAll(RegExp(r'\r\n|\r|\n'), '\\N');
  final buffer = StringBuffer();
  for (final chunk in timing.chunks) {
    final safe = chunk.text.replaceAll(RegExp(r'\r\n|\r|\n'), '\\N');
    buffer.write('{\\k${chunk.durationCs}}$safe');
  }
  return buffer.toString().trimRight();
}
