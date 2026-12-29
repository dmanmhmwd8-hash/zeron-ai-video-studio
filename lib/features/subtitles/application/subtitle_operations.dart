import 'dart:math' as math;

import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/subtitle_engine.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/features/subtitles/domain/subtitle_style_presets.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_operations.dart';

/// Longest text a merged or edited cue may have before the editor warns.
const int kMaxSubtitleCueChars = 240;

/// Reads the word timings stored in a subtitle clip, if any.
List<SubtitleWord> wordsFromClip(TimelineClip clip) {
  final raw = clip.extensions['words'];
  if (raw is! List) return const [];
  final words = <SubtitleWord>[];
  for (final entry in raw) {
    if (entry is Map) {
      final text = entry['text'];
      final start = entry['startMs'];
      final end = entry['endMs'];
      if (text is String && start is num && end is num && end > start) {
        words.add(SubtitleWord(text: text, startMs: start.round(), endMs: end.round()));
      }
    }
  }
  return words;
}

/// Style id stored in a subtitle clip, or null for the default style.
String? styleIdFromClip(TimelineClip clip) {
  final raw = clip.extensions['styleId'];
  return raw is String && raw.isNotEmpty ? raw : null;
}

/// Converts a subtitle clip into a [SubtitleCue].
SubtitleCue cueFromClip(TimelineClip clip) {
  return SubtitleCue(
    id: clip.id,
    startMs: clip.timelineStartMs,
    endMs: clip.timelineEndMs,
    text: clipText(clip),
    styleId: styleIdFromClip(clip),
    words: wordsFromClip(clip),
  );
}

/// All subtitle cues of [project], in timeline order.
List<SubtitleCue> readSubtitleCues(Project project) {
  final cues = <SubtitleCue>[];
  for (final track in project.tracks) {
    if (track.type != TrackType.subtitle) continue;
    for (final clip in track.clips) {
      cues.add(cueFromClip(clip));
    }
  }
  cues.sort((a, b) {
    final byStart = a.startMs.compareTo(b.startMs);
    return byStart != 0 ? byStart : a.id.compareTo(b.id);
  });
  return cues;
}

/// Cues that are visible at [timeMs] on enabled subtitle tracks.
List<SubtitleCue> activeSubtitleCuesAt(Project project, int timeMs) {
  final result = <SubtitleCue>[];
  for (final track in project.tracks) {
    if (track.type != TrackType.subtitle || !track.enabled) continue;
    for (final clip in track.clips) {
      if (!clip.enabled) continue;
      if (timeMs >= clip.timelineStartMs && timeMs < clip.timelineEndMs) {
        result.add(cueFromClip(clip));
      }
    }
  }
  return result;
}

void validateSubtitleCue(SubtitleCue cue) {
  if (cue.endMs <= cue.startMs) {
    throw const EngineException('invalid_subtitle_cue', 'A subtitle cue must end after it starts.');
  }
  if (cue.startMs < 0) {
    throw const EngineException('invalid_subtitle_cue', 'A subtitle cue cannot start before 0.');
  }
}

TimelineClip _clipFromCue(Project project, SubtitleCue cue, String styleId) {
  final words = [for (final w in cue.words) w.toJson()];
  return TimelineClip(
    id: cue.id,
    timelineStartMs: cue.startMs,
    durationMs: cue.endMs - cue.startMs,
    subtitleStyle: resolveSubtitleStyle(project, styleId),
    extensions: {
      'text': cue.text,
      'styleId': styleId,
      if (words.isNotEmpty) 'words': words,
    },
  );
}

/// Returns a new project whose subtitle tracks hold exactly [cues].
///
/// Cues go on the first subtitle track (created when none exists) in timeline
/// order; clips on other subtitle tracks are removed. The preset styles are
/// added to the project when missing. Other tracks are not touched.
Project writeSubtitleCues(Project project, List<SubtitleCue> cues) {
  final withStyles = ensurePresetStyles(project);
  final sorted = [...cues]..sort((a, b) => a.startMs.compareTo(b.startMs));
  for (final cue in sorted) {
    validateSubtitleCue(cue);
  }
  String? targetTrackId;
  for (final track in withStyles.tracks) {
    if (track.type == TrackType.subtitle && !track.locked) {
      targetTrackId = track.id;
      break;
    }
  }
  targetTrackId ??= _uniqueTrackId(withStyles, 't_subtitles');
  final clips = [
    for (final cue in sorted) _clipFromCue(withStyles, cue, cue.styleId ?? kDefaultSubtitleStyleId),
  ];
  final tracks = <TimelineTrack>[];
  var placed = false;
  for (final track in withStyles.tracks) {
    if (track.type != TrackType.subtitle) {
      tracks.add(track);
      continue;
    }
    if (!placed && track.id == targetTrackId) {
      tracks.add(track.copyWith(clips: clips));
      placed = true;
    } else {
      tracks.add(track.copyWith(clips: const []));
    }
  }
  if (!placed) {
    tracks.add(
      TimelineTrack(id: targetTrackId, type: TrackType.subtitle, name: 'Subtitles', clips: clips),
    );
  }
  return withStyles.copyWith(tracks: tracks);
}

String _uniqueTrackId(Project project, String base) {
  if (!project.tracks.any((t) => t.id == base)) return base;
  var n = 2;
  while (project.tracks.any((t) => t.id == '${base}_$n')) {
    n++;
  }
  return '${base}_$n';
}

/// Result of snapping a time to a word boundary.
int snapToWordBoundary(
  List<SubtitleWord> words,
  int timeMs, {
  int toleranceMs = 250,
  int? minMs,
  int? maxMs,
}) {
  var result = timeMs;
  if (words.isNotEmpty) {
    var bestDelta = toleranceMs + 1;
    for (final word in words) {
      for (final boundary in [word.startMs, word.endMs]) {
        if (minMs != null && boundary <= minMs) continue;
        if (maxMs != null && boundary >= maxMs) continue;
        if ((boundary - timeMs).abs() <= toleranceMs && (boundary - timeMs).abs() < bestDelta) {
          bestDelta = (boundary - timeMs).abs();
          result = boundary;
        }
      }
    }
  }
  if (minMs != null && result <= minMs) result = timeMs;
  if (maxMs != null && result >= maxMs) result = timeMs;
  return result;
}

/// Splits the text of [cue] at [atMs] into text for the left and right parts.
///
/// With word timings, the split follows the words; without them, the text is
/// split near the time fraction, at a space when possible.
(String leftText, String rightText) splitCueText(SubtitleCue cue, int atMs) {
  final words = cue.words;
  if (words.isNotEmpty) {
    final left = <String>[];
    final right = <String>[];
    for (final word in words) {
      final mid = word.startMs + word.durationMs ~/ 2;
      if (mid <= atMs) {
        left.add(word.text.trim());
      } else {
        right.add(word.text.trim());
      }
    }
    return (left.join(' ').trim(), right.join(' ').trim());
  }
  final text = cue.text.trim();
  final duration = cue.endMs - cue.startMs;
  if (duration <= 0 || atMs <= cue.startMs) return ('', text);
  if (atMs >= cue.endMs) return (text, '');
  final fraction = ((atMs - cue.startMs) / duration).clamp(0.05, 0.95);
  var cut = (text.length * fraction).round().clamp(1, math.max(1, text.length - 1)).toInt();
  final spaceBefore = text.lastIndexOf(' ', cut);
  final spaceAfter = text.indexOf(' ', cut);
  if (spaceBefore >= cut - 12 && spaceBefore > 0) {
    cut = spaceBefore;
  } else if (spaceAfter >= 0 && spaceAfter <= cut + 12) {
    cut = spaceAfter;
  }
  return (text.substring(0, cut).trim(), text.substring(cut).trim());
}

/// Splits [cue] into two cues at [atMs], snapping to a word boundary.
///
/// Throws [EngineException] with code `cannot_split` when no time strictly
/// inside the cue and no word boundary is available.
(SubtitleCue left, SubtitleCue right) splitSubtitleCue(SubtitleCue cue, int atMs, {required String newId}) {
  final snapped = snapToWordBoundary(cue.words, atMs, toleranceMs: 300, minMs: cue.startMs, maxMs: cue.endMs);
  final splitAt = snapped.clamp(cue.startMs + 1, cue.endMs - 1).toInt();
  if (splitAt <= cue.startMs || splitAt >= cue.endMs) {
    throw const EngineException('cannot_split', 'The split point must be inside the cue.');
  }
  final (leftText, rightText) = splitCueText(cue.copyWith(words: cue.words), splitAt);
  if (leftText.trim().isEmpty || rightText.trim().isEmpty) {
    throw const EngineException('cannot_split', 'Both parts of the split cue need text.');
  }
  final leftWords = [for (final w in cue.words) if (w.startMs + w.durationMs ~/ 2 <= splitAt) w];
  final rightWords = [for (final w in cue.words) if (w.startMs + w.durationMs ~/ 2 > splitAt) w];
  final left = cue.copyWith(id: cue.id, endMs: splitAt, text: leftText, words: leftWords);
  final right = cue.copyWith(id: newId, startMs: splitAt, endMs: cue.endMs, text: rightText, words: rightWords);
  return (left, right);
}

/// Merges two cues into one: from the start of [first] to the end of [second].
SubtitleCue mergeSubtitleCues(SubtitleCue first, SubtitleCue second) {
  final a = first.startMs <= second.startMs ? first : second;
  final b = identical(a, first) ? second : first;
  final words = [...first.words, ...second.words]..sort((x, y) => x.startMs.compareTo(y.startMs));
  final text = '${first.text.trim()} ${second.text.trim()}'.trim();
  return SubtitleCue(
    id: a.id,
    startMs: a.startMs,
    endMs: math.max(a.endMs, b.endMs),
    text: text,
    styleId: a.styleId ?? b.styleId,
    words: words,
  );
}
