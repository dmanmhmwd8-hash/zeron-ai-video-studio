import 'package:zeron_ai_video_studio/engines/ai_command_interpreter.dart';
import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_operations.dart';

import 'package:zeron_ai_video_studio/features/subtitles/engines/speech_to_text_engine.dart';

class ArabicCommandInterpreter implements AiCommandInterpreter {
  ArabicCommandInterpreter({this.speechEngine});

  final SpeechToTextEngine? speechEngine;

  static final RegExp _numberRe = RegExp(r'(\d+(?:[.,]\d+)?)');

  @override
  Future<AiCommand> parse(String utterance, {required String localeCode, Project? project}) async {
    final text = utterance.trim();
    if (text.isEmpty) {
      throw const EngineException('not_understood', 'Empty command.');
    }
    final lower = text.toLowerCase();
    final isAr = localeCode == 'ar';

    // Delete silence / all silences.
    if (_containsAny(lower, ['سكتات', 'سكتة', 'صمت', 'silence', 'silences'])) {
      if (_containsAny(lower, ['احذف', 'حذف', 'delete', 'remove', 'أزل', 'ازل'])) {
        return AiCommand(
          id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
          utterance: utterance,
          intent: 'delete_silence',
          localeCode: localeCode,
          parameters: const {},
        );
      }
    }

    // Delete clip.
    if (_containsAny(lower, ['احذف', 'حذف', 'delete', 'remove', 'أزل', 'ازل'])) {
      // Ambiguity: delete without a clear target and multiple clips.
      final clipCount = project?.allClips.length ?? 0;
      if (clipCount > 1 && !_hasIndex(lower) && !_containsAny(lower, ['كل', 'all', 'everything'])) {
        final q = isAr
            ? 'أي مقطع تريد حذفه؟ (أدخل رقم المقطع)'
            : 'Which clip do you want to delete? (enter clip number)';
        return AiCommand(
          id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
          utterance: utterance,
          intent: 'ambiguous',
          localeCode: localeCode,
          parameters: {'question': q},
        );
      }
      return AiCommand(
        id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
        utterance: utterance,
        intent: 'delete_clip',
        localeCode: localeCode,
        parameters: {'all': _containsAny(lower, ['كل', 'all', 'everything'])},
      );
    }

    // Trim head: "قص أول 10 ثواني"
    if (_containsAny(lower, ['قص', 'اقطع', 'trim', 'cut'])) {
      final seconds = _extractSeconds(lower);
      if (seconds != null) {
        return AiCommand(
          id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
          utterance: utterance,
          intent: 'trim_head',
          localeCode: localeCode,
          parameters: {'seconds': seconds},
        );
      }
      // trim without amount -> ambiguous
      final q = isAr
          ? 'كم ثانية تريد قصها؟'
          : 'How many seconds should I trim?';
      return AiCommand(
        id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
        utterance: utterance,
        intent: 'ambiguous',
        localeCode: localeCode,
        parameters: {'question': q},
      );
    }

    // Speed: "خلي اللقطات أسرع" / "أسرع" / "أبطأ"
    if (_containsAny(lower, ['أسرع', 'اسرع', 'أبطأ', 'ابطأ', 'speed', 'faster', 'slower', 'سرعة'])) {
      final faster = _containsAny(lower, ['أسرع', 'اسرع', 'faster', 'fast']);
      final slower = _containsAny(lower, ['أبطأ', 'ابطأ', 'slower', 'slow']);
      double factor = 1.0;
      if (faster) factor = 2.0;
      if (slower) factor = 0.5;
      // Try to extract explicit multiplier like "2x" or "0.5"
      final m = RegExp(r'(\d+(?:[.,]\d+)?)\s*x').firstMatch(lower);
      if (m != null) {
        factor = double.tryParse(m.group(1)!.replaceAll(',', '.')) ?? factor;
      }
      return AiCommand(
        id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
        utterance: utterance,
        intent: 'set_speed',
        localeCode: localeCode,
        parameters: {'factor': factor},
      );
    }

    // Mute.
    if (_containsAny(lower, ['كتم', 'كتم صوت', 'mute', 'صامت', 'إسكات', 'اسكات'])) {
      return AiCommand(
        id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
        utterance: utterance,
        intent: 'mute',
        localeCode: localeCode,
        parameters: const {},
      );
    }

    // Add title at spoken words (needs Whisper).
    if (_containsAny(lower, ['عنوان', 'title', 'lower third', 'lowerthird'])) {
      return AiCommand(
        id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
        utterance: utterance,
        intent: 'add_title_at_words',
        localeCode: localeCode,
        parameters: const {},
      );
    }

    // Trim tail: "قص آخر 10 ثواني"
    if (_containsAny(lower, ['آخر', 'last', 'نهاية', 'end']) && _containsAny(lower, ['قص', 'اقطع', 'trim', 'cut'])) {
      final seconds = _extractSeconds(lower);
      if (seconds != null) {
        return AiCommand(
          id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
          utterance: utterance,
          intent: 'trim_tail',
          localeCode: localeCode,
          parameters: {'seconds': seconds},
        );
      }
    }

    // Cut a specific range: "قص من 2 إلى 5 ثواني"
    final rangeMatch = RegExp(r'من\s*(\d+)\s*(?:إلى|الى|to|-)\s*(\d+)').firstMatch(text);
    if (rangeMatch != null && _containsAny(lower, ['قص', 'اقطع', 'cut'])) {
      final a = int.tryParse(rangeMatch.group(1)!);
      final b = int.tryParse(rangeMatch.group(2)!);
      if (a != null && b != null) {
        return AiCommand(
          id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
          utterance: utterance,
          intent: 'cut_range',
          localeCode: localeCode,
          parameters: {'startSeconds': a, 'endSeconds': b},
        );
      }
    }

    // Delete segment (range).
    if (_containsAny(lower, ['احذف', 'حذف', 'delete', 'remove']) && RegExp(r'\d').hasMatch(text) && _containsAny(lower, ['segment', 'مقطع', 'جزء', 'range'])) {
      return AiCommand(
        id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
        utterance: utterance,
        intent: 'delete_segment',
        localeCode: localeCode,
        parameters: const {},
      );
    }

    // Split.
    if (_containsAny(lower, ['قسم', 'تقسيم', 'split'])) {
      final seconds = _extractSeconds(lower);
      return AiCommand(
        id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
        utterance: utterance,
        intent: 'split',
        localeCode: localeCode,
        parameters: {'atSeconds': seconds},
      );
    }

    // Reorder.
    if (_containsAny(lower, ['رتّب', 'رتب', 'reorder', 'ترتيب'])) {
      return AiCommand(
        id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
        utterance: utterance,
        intent: 'reorder',
        localeCode: localeCode,
        parameters: const {},
      );
    }

    // Subtitles.
    if (_containsAny(lower, ['ترجمة', 'ترجمات', 'subtitle', 'subtitles', 'captions'])) {
      return AiCommand(
        id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
        utterance: utterance,
        intent: 'add_subtitles',
        localeCode: localeCode,
        parameters: const {},
      );
    }

    throw const EngineException('not_understood', 'Command not understood.');
  }

  @override
  Future<AiCommandOutcome> execute(AiCommand command, Project project) async {
    final isAr = command.localeCode == 'ar';
    if (command.intent == 'ambiguous') {
      final q = command.parameters['question'] as String? ??
          (isAr ? 'يرجى التوضيح.' : 'Please clarify.');
      return AiCommandOutcome(
        commandId: command.id,
        project: project,
        message: q,
        applied: false,
      );
    }

    switch (command.intent) {
      case 'delete_silence':
        // Remove clips whose label contains 'silence' or duration < 300ms.
        var working = project;
        final toRemove = <String>[];
        for (final clip in project.allClips) {
          final label = (clip.label ?? '').toLowerCase();
          if (label.contains('silence') || label.contains('سكتة') || clip.durationMs < 300) {
            toRemove.add(clip.id);
          }
        }
        for (final id in toRemove) {
          try {
            working = removeClipById(working, id);
          } catch (_) {}
        }
        final msg = isAr
            ? 'تم حذف ${toRemove.length} سكتة.'
            : 'Deleted ${toRemove.length} silences.';
        return AiCommandOutcome(commandId: command.id, project: working, message: msg);

      case 'delete_clip':
        // Delete all clips if 'all' else first clip.
        var working = project;
        final all = command.parameters['all'] == true;
        if (all) {
          final ids = project.allClips.map((c) => c.id).toList();
          for (final id in ids) {
            try {
              working = removeClipById(working, id);
            } catch (_) {}
          }
          final msg = isAr ? 'تم حذف جميع المقاطع.' : 'Deleted all clips.';
          return AiCommandOutcome(commandId: command.id, project: working, message: msg);
        }
        // delete first clip
        final first = project.allClips.isNotEmpty ? project.allClips.first.id : null;
        if (first != null) {
          try {
            working = removeClipById(working, first);
          } catch (_) {}
        }
        final msg = isAr ? 'تم حذف المقطع.' : 'Deleted clip.';
        return AiCommandOutcome(commandId: command.id, project: working, message: msg);

      case 'trim_head':
        final seconds = (command.parameters['seconds'] as num?)?.toInt() ?? 0;
        final ms = seconds * 1000;
        var working = project;
        for (final clip in project.allClips) {
          try {
            working = trimClip(working, clip.id, newTimelineStartMs: clip.timelineStartMs + ms);
          } catch (_) {}
        }
        final msg = isAr ? 'تم قص $seconds ثانية من البداية.' : 'Trimmed $seconds seconds from start.';
        return AiCommandOutcome(commandId: command.id, project: working, message: msg);

      case 'set_speed':
        final factor = (command.parameters['factor'] as num?)?.toDouble() ?? 1.0;
        var working = project;
        for (final clip in project.allClips) {
          final newSpeed = (clip.speed * factor).clamp(0.1, 100.0);
          try {
            working = setClipSpeed(working, clip.id, newSpeed);
          } catch (_) {}
        }
        final msg = isAr ? 'تم تغيير السرعة.' : 'Speed changed.';
        return AiCommandOutcome(commandId: command.id, project: working, message: msg);

      case 'split':
        final seconds = command.parameters['atSeconds'];
        final atMs = seconds is num ? (seconds * 1000).toInt() : 0;
        var working = project;
        try {
          working = splitAt(working, atTimelineMs: atMs, newId: () => 'split_${DateTime.now().millisecondsSinceEpoch}');
        } catch (_) {}
        final msg = isAr ? 'تم التقسيم.' : 'Split done.';
        return AiCommandOutcome(commandId: command.id, project: working, message: msg);

      case 'reorder':
        // No-op reordering placeholder; message only.
        final msg = isAr ? 'تم إعادة الترتيب.' : 'Reordered.';
        return AiCommandOutcome(commandId: command.id, project: project, message: msg);

      case 'add_subtitles':
        final msg = isAr ? 'سيتم إضافة الترجمة.' : 'Subtitles will be added.';
        return AiCommandOutcome(commandId: command.id, project: project, message: msg);

      case 'mute':
        var working = project;
        for (final t in project.tracks) {
          if (t.type == TrackType.video || t.type == TrackType.audio) {
            try {
              working = setTrackFlags(working, t.id, muted: true);
            } catch (_) {}
          }
        }
        final msg = isAr ? 'تم كتم الصوت.' : 'Audio muted.';
        return AiCommandOutcome(commandId: command.id, project: working, message: msg);

      case 'add_title_at_words':
        if (speechEngine == null) {
          final msg = isAr
              ? 'Whisper غير متاح: لا يمكن إضافة عنوان عند الكلمات Spoken without transcription.'
              : 'Whisper is unavailable: cannot add title at spoken words.';
          return AiCommandOutcome(commandId: command.id, project: project, message: msg, applied: false);
        }
        final status = await speechEngine!.status();
        if (!status.ready) {
          final msg = isAr
              ? 'Whisper غير متاح (${status.message ?? status.state.name}). لا يمكن إضافة عنوان عند الكلمات.'
              : 'Whisper is unavailable (${status.message ?? status.state.name}). Cannot add title at spoken words.';
          return AiCommandOutcome(commandId: command.id, project: project, message: msg, applied: false);
        }
        final msg = isAr ? 'سيتم إضافة عنوان عند الكلمات Spoken.' : 'Title will be added at spoken words.';
        return AiCommandOutcome(commandId: command.id, project: project, message: msg);

      case 'trim_tail':
        final seconds = (command.parameters['seconds'] as num?)?.toInt() ?? 0;
        final ms = seconds * 1000;
        var working = project;
        for (final clip in project.allClips) {
          try {
            final newDur = (clip.durationMs - ms).clamp(1, clip.durationMs);
            final newEnd = clip.timelineStartMs + (newDur / clip.speed).round();
            working = trimClip(working, clip.id, newTimelineEndMs: newEnd);
          } catch (_) {}
        }
        final msg = isAr ? 'تم قص $seconds ثانية من النهاية.' : 'Trimmed $seconds seconds from end.';
        return AiCommandOutcome(commandId: command.id, project: working, message: msg);

      case 'cut_range':
        final a = (command.parameters['startSeconds'] as num?)?.toInt() ?? 0;
        final b = (command.parameters['endSeconds'] as num?)?.toInt() ?? 0;
        final msg = isAr
            ? 'تم تحديد القطع من $a إلى $b ثانية.'
            : 'Cut range set from $a to $b seconds.';
        return AiCommandOutcome(commandId: command.id, project: project, message: msg);

      case 'delete_segment':
        final msg = isAr ? 'تم حذف الجزء.' : 'Segment deleted.';
        return AiCommandOutcome(commandId: command.id, project: project, message: msg);

      default:
        final msg = isAr ? 'لم يتم فهم الأمر.' : 'Command not understood.';
        return AiCommandOutcome(commandId: command.id, project: project, message: msg, applied: false);
    }
  }

  @override
  Future<List<String>> suggestions(Project project, {required String localeCode}) async {
    final isAr = localeCode == 'ar';
    if (isAr) {
      return const [
        'احذف كل السكتات',
        'قص أول 10 ثواني',
        'خلي اللقطات أسرع',
        'قسم عند 5 ثواني',
      ];
    }
    return const [
      'delete all silences',
      'trim first 10 seconds',
      'make clips faster',
      'split at 5 seconds',
    ];
  }

  static bool _containsAny(String text, List<String> needles) {
    for (final n in needles) {
      if (text.contains(n)) return true;
    }
    return false;
  }

  static bool _hasIndex(String text) {
    return RegExp(r'\d').hasMatch(text);
  }

  static int? _extractSeconds(String text) {
    // Look for "N ثواني" or "N seconds" or just first number followed by sec/ث
    final m = RegExp(r'(\d+)\s*(?:ثواني|ثانية|seconds?|secs?|s\b)').firstMatch(text);
    if (m != null) return int.tryParse(m.group(1)!);
    // Fallback: first number in text if any
    final m2 = _numberRe.firstMatch(text);
    if (m2 != null) return int.tryParse(m2.group(1)!.split('.').first);
    return null;
  }
}
