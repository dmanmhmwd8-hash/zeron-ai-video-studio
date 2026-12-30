import 'package:material_ui/material_ui.dart';

import 'package:zeron_ai_video_studio/engines/subtitle_engine.dart';

/// A chunked transcript view for Arabic RTL text.
///
/// Shows subtitle cues one chunk at a time so a long file stays smooth.
/// The cue whose time range contains [playheadMs] is highlighted.
class TranscriptView extends StatefulWidget {
  const TranscriptView({
    super.key,
    required this.cues,
    required this.playheadMs,
    this.chunkSize = 20,
    this.onCueTap,
  });

  final List<SubtitleCue> cues;
  final int playheadMs;
  final int chunkSize;

  /// Called when a cue is tapped (for cut/mute/move actions).
  final void Function(SubtitleCue cue)? onCueTap;

  @override
  State<TranscriptView> createState() => _TranscriptViewState();
}

class _TranscriptViewState extends State<TranscriptView> {
  int _chunkIndex = 0;

  int get _chunkCount {
    if (widget.cues.isEmpty) return 1;
    return (widget.cues.length + widget.chunkSize - 1) ~/ widget.chunkSize;
  }

  List<SubtitleCue> get _currentChunk {
    final start = _chunkIndex * widget.chunkSize;
    final end = (start + widget.chunkSize).clamp(0, widget.cues.length);
    if (start >= widget.cues.length) return const [];
    return widget.cues.sublist(start, end);
  }

  int _activeCueIndex(List<SubtitleCue> chunk) {
    for (var i = 0; i < chunk.length; i++) {
      final cue = chunk[i];
      if (widget.playheadMs >= cue.startMs && widget.playheadMs < cue.endMs) {
        return i;
      }
    }
    return -1;
  }

  @override
  void didUpdateWidget(covariant TranscriptView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cues.length != widget.cues.length) {
      _chunkIndex = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final chunk = _currentChunk;
    final activeIndex = _activeCueIndex(chunk);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_chunkCount > 1)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                icon: const Icon(Icons.chevron_left),
                onPressed: _chunkIndex > 0 ? () => setState(() => _chunkIndex--) : null,
              ),
              Text('${_chunkIndex + 1} / $_chunkCount'),
              IconButton(
                icon: const Icon(Icons.chevron_right),
                onPressed: _chunkIndex < _chunkCount - 1 ? () => setState(() => _chunkIndex++) : null,
              ),
            ],
          ),
        Expanded(
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var index = 0; index < chunk.length; index++)
                  Builder(builder: (context) {
                      final cue = chunk[index];
                      final isActive = index == activeIndex;
                      return GestureDetector(
                        onTap: () => widget.onCueTap?.call(cue),
                        child: Container(
                          color: isActive ? Colors.yellow.withValues(alpha: 0.3) : null,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          child: Text(
                            cue.text,
                            textDirection: TextDirection.rtl,
                            style: TextStyle(
                              fontWeight: isActive ? FontWeight.bold : FontWeight.normal,
                            ),
                          ),
                        ),
                      );
                    }),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
