import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/subtitles/domain/subtitle_style_presets.dart';
import 'package:zeron_ai_video_studio/features/subtitles/domain/subtitle_track.dart';

/// Writes an ASS file from a subtitle track and its style.
class AssWriter {
  final String _outputPath;
  final SubtitleTrack _track;
  final SubtitleStyle _style;

  AssWriter({required String outputPath, required SubtitleTrack track, required SubtitleStyle style})
    : _outputPath = outputPath,
      _track = track,
      _style = style;

  /// Writes the track to disk. Returns the absolute path of the file.
  Future<String> write() async {
    final file = File(_outputPath);
    await file.parent.create(recursive: true);
    final lines = <String>[
      '[Script Info]',
      'Title: ZERON Subtitle',
      'ScriptType: v4.00+',
      'WrapStyle: 0',
      'ScaledBorderAndShadow: yes',
      'PlayResX: 1920',
      'PlayResY: 1080',
      '',
      '[V4+ Styles]',
      'Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding',
      'Style: Default,${_style.fontFamily ?? 'Arial'},${_style.fontSize},&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,${_style.outlineWidth},0,2,10,10,10,1',
      '',
      '[Events]',
      'Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text',
      for (final cue in _track.cues)
        'Dialogue: 0,${_formatTime(cue.startMs)},${_formatTime(cue.endMs)},Default,,0,0,0,,${cue.text.replaceAll('\n', '\\N')}',
    ];
    await file.writeAsString(lines.join('\n'));
    return _outputPath;
  }

  String _formatTime(int ms) {
    final totalSeconds = ms ~/ 1000;
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    final centiseconds = (ms % 1000) ~/ 10;
    return '${hours.toString().padLeft(1, '0')}:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}.${centiseconds.toString().padLeft(2, '0')}';
  }
}
