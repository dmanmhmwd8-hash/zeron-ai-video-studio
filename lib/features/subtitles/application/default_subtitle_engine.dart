import 'package:zeron_ai_video_studio/core/utils/id_generator.dart';
import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/subtitle_engine.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/ass_writer.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_codecs.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_operations.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_transcription_service.dart';

/// Default subtitle engine: cues live as clips on tracks of type
/// [TrackType.subtitle] (text in `extensions['text']`, style name in
/// `extensions['styleId']`, word timings in `extensions['words']`).
///
/// Import and export support SRT and WebVTT; burn-in ASS files are generated
/// from the same cues and styles. Transcription runs [SubtitleTranscriptionService]
/// which uses the local speech engine (Whisper by default).
class DefaultSubtitleEngine implements SubtitleEngine {
  DefaultSubtitleEngine({this.transcription, IdGenerator? ids}) : _ids = ids ?? IdGenerator();

  final SubtitleTranscriptionService? transcription;
  final IdGenerator _ids;

  @override
  List<SubtitleCue> readCues(Project project) => readSubtitleCues(project);

  @override
  Project writeCues(Project project, List<SubtitleCue> cues) => writeSubtitleCues(project, cues);

  @override
  String export(Project project, {SubtitleFormat format = SubtitleFormat.srt}) {
    final cues = readCues(project);
    switch (format) {
      case SubtitleFormat.srt:
        return SubtitleCodec.encodeSrt(cues);
      case SubtitleFormat.vtt:
        return SubtitleCodec.encodeVtt(cues);
      case SubtitleFormat.ass:
        return buildProjectAss(
          project,
          cues,
          width: project.settings.resolution.width,
          height: project.settings.resolution.height,
          title: project.name,
        );
    }
  }

  @override
  Project import(
    Project project, {
    required String content,
    required SubtitleFormat format,
    bool replaceExisting = false,
  }) {
    final parsed = switch (format) {
      SubtitleFormat.srt => SubtitleCodec.decodeSrt(content),
      SubtitleFormat.vtt => SubtitleCodec.decodeVtt(content),
      SubtitleFormat.ass => throw const EngineException(
        'invalid_subtitle_file',
        'ASS subtitle files can be exported but not imported.',
      ),
    };
    final fresh = [
      for (final cue in parsed)
        SubtitleCue(id: _ids.next('sub'), startMs: cue.startMs, endMs: cue.endMs, text: cue.text, styleId: cue.styleId),
    ];
    final all = replaceExisting ? fresh : [...readCues(project), ...fresh];
    return writeCues(project, all);
  }

  @override
  Future<List<SubtitleCue>> transcribe(
    Project project, {
    required String mediaId,
    required String filePath,
    String? languageCode,
  }) async {
    final service = transcription;
    if (service == null) {
      throw const EngineException('stt_unavailable', 'The local speech engine is not configured.');
    }
    final media = project.mediaById(mediaId);
    if (media == null) {
      throw EngineException('media_not_found', 'Media "$mediaId" does not exist in the project.');
    }
    final cues = await service.transcribeMedia(
      filePath: filePath,
      sourceStartMs: 0,
      sourceDurationMs: media.durationMs,
      timelineStartMs: 0,
      languageCode: languageCode,
    );
    return cues;
  }
}
