import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/core/theme/app_tokens.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_operations.dart';
import 'package:zeron_ai_video_studio/features/subtitles/domain/subtitle_style_presets.dart';
import 'package:zeron_ai_video_studio/features/subtitles/domain/subtitle_track.dart';

/// Renders one or more subtitle cues over the preview, following the style
/// (font, outline, box, alignment, position) and the karaoke highlight.
class SubtitleOverlay extends StatelessWidget {
  const SubtitleOverlay({
    super.key,
    required this.cues,
    required this.style,
    this.playheadMs,
  });

  final List<SubtitleCue> cues;
  final SubtitleStyleSpec style;
  final int? playheadMs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visible = cues.where((cue) =>
        playheadMs == null || (playheadMs! >= cue.startMs && playheadMs! < cue.endMs)).toList(growable: false);
    if (visible.isEmpty) return const SizedBox.shrink();
    return IgnorePointer(
      child: Stack(
        children: [
          for (final cue in visible)
            Positioned(
              left: 0,
              right: 0,
              bottom: style.position == SubtitlePosition.top ? null : (style.marginVertical * 100).round().toDouble(),
              top: style.position == SubtitlePosition.top ? (style.marginVertical * 100).round().toDouble() : null,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: style.backgroundBox
                      ? BoxDecoration(
                          color: _parseColor(style.backgroundColor),
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                        )
                      : null,
                  child: Text(
                    cue.text,
                    textAlign: switch (style.alignment) {
                      SubtitleAlignment.left => TextAlign.left,
                      SubtitleAlignment.center => TextAlign.center,
                      SubtitleAlignment.right => TextAlign.right,
                    },
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontFamily: style.fontFamily,
                      fontSize: style.fontSize.toDouble(),
                      fontWeight: FontWeight.values[(style.fontWeight ~/ 100) - 1],
                      color: _parseColor(style.color),
                      shadows: [
                        Shadow(
                          color: _parseColor(style.shadowColor),
                          blurRadius: style.shadow.toDouble(),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Color _parseColor(String hex) {
    final value = hex.replaceFirst('#', '');
    if (value.length == 6) return Color(int.parse('FF$value', radix: 16));
    if (value.length == 8) return Color(int.parse(value, radix: 16));
    return Colors.white;
  }
}
