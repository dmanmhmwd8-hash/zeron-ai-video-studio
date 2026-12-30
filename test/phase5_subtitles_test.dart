import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/engines/subtitle_engine.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_codec.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_settings.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/ass_writer.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/default_subtitle_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/karaoke_timing.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_codecs.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_commands.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_operations.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_time_format.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_transcription_service.dart';
import 'package:zeron_ai_video_studio/features/subtitles/domain/subtitle_style_presets.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/speech_to_text_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/translation_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/whisper_cpp_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/whisper_model_downloader.dart';
import 'package:zeron_ai_video_studio/render/filter_graph.dart';
import 'package:zeron_ai_video_studio/render/render_plan.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_commands.dart';

Project _project({List<TimelineTrack> tracks = const []}) {
  final base = Project.fromDraft(
    id: 'p_sub',
    draft: const ProjectDraft(
      name: 'Subtitle demo',
      aspectRatio: AspectRatioSpec.landscape16x9,
      fps: 25,
      resolutionPreset: ResolutionPreset.p720,
    ),
    now: DateTime(2026, 1, 1),
  );
  return base.copyWith(
    mediaSources: [
      MediaSource(
        id: 'm_video',
        name: 'clip.mp4',
        type: MediaType.video,
        storageMode: MediaStorageMode.copy,
        relativePath: 'media/clip.mp4',
        sizeBytes: 8,
        importedAt: DateTime(2026, 1, 1),
        durationMs: 4000,
        width: 1280,
        height: 720,
        fps: 25,
        hasAudio: true,
      ),
    ],
    tracks: tracks,
  );
}

const List<SubtitleWord> _words = [
  SubtitleWord(text: 'Hello', startMs: 0, endMs: 500),
  SubtitleWord(text: 'brave', startMs: 500, endMs: 1000),
  SubtitleWord(text: 'new', startMs: 1000, endMs: 1500),
  SubtitleWord(text: 'world', startMs: 1500, endMs: 2000),
];

SubtitleCue _cue({String id = 'sub_1', int start = 0, int end = 4000, String text = 'Hello brave new world', List<SubtitleWord> words = _words, String? styleId}) {
  return SubtitleCue(id: id, startMs: start, endMs: end, text: text, words: words, styleId: styleId);
}

class _FakeFfmpegRunner implements FfmpegRunner {
  _FakeFfmpegRunner({this.fail = false});

  final bool fail;
  final List<List<String>> calls = [];

  @override
  Future<FfmpegResult> probe(List<String> args) async => const FfmpegResult(exitCode: 0, output: '');

  @override
  FfmpegJob start(List<String> args, {void Function(FfmpegProgress progress)? onProgress, void Function(String line)? onLog}) {
    calls.add(args);
    final completer = Completer<FfmpegResult>();
    final output = File(args.last);
    output.parent.createSync(recursive: true);
    output.writeAsBytesSync(List<int>.filled(200, 0));
    scheduleMicrotask(() {
      completer.complete(FfmpegResult(exitCode: fail ? 1 : 0, logs: fail ? 'boom' : ''));
    });
    return FfmpegJob(result: completer.future, onCancel: () {});
  }
}

class _FakeSpeechEngine implements SpeechToTextEngine {
  _FakeSpeechEngine({required this.words, this.ready = true});

  final List<SpeechWord> words;
  final bool ready;
  String? lastAudioPath;
  String? lastLanguage;

  @override
  String get engineName => 'Fake speech';

  @override
  Future<SpeechEngineStatus> status() async => SpeechEngineStatus(
    state: ready ? SpeechEngineState.ready : SpeechEngineState.missingBinary,
    binaryPath: '/fake/whisper-cli',
    modelPath: '/fake/ggml-tiny.bin',
    message: ready ? null : 'missing',
  );

  @override
  Future<SpeechTranscript> transcribe({required String audioPath, String? languageCode, void Function(double progress)? onProgress}) async {
    lastAudioPath = audioPath;
    lastLanguage = languageCode;
    onProgress?.call(0.5);
    return SpeechTranscript(text: words.map((w) => w.text).join(' '), words: words, language: 'en');
  }
}

void main() {
  group('SRT and VTT codecs', () {
    const cues = [
      SubtitleCue(id: 'a', startMs: 0, endMs: 1500, text: 'First line'),
      SubtitleCue(id: 'b', startMs: 1500, endMs: 3000, text: 'Second line'),
      SubtitleCue(id: 'c', startMs: 3661000, endMs: 3662500, text: 'One hour in'),
    ];

    test('SRT round trip keeps times and text', () {
      final text = SubtitleCodec.encodeSrt(cues);
      expect(text, contains('1\n00:00:00,000 --> 00:00:01,500\nFirst line\n'));
      expect(text, contains('01:01:01,000 --> 01:01:02,500\nOne hour in'));
      final parsed = SubtitleCodec.decodeSrt(text);
      expect(parsed.length, 3);
      for (var i = 0; i < cues.length; i++) {
        expect(parsed[i].startMs, cues[i].startMs);
        expect(parsed[i].endMs, cues[i].endMs);
        expect(parsed[i].text, cues[i].text);
      }
    });

    test('VTT round trip keeps times and text', () {
      final text = SubtitleCodec.encodeVtt(cues);
      expect(text, startsWith('WEBVTT\n\n'));
      expect(text, contains('00:00:01.500 --> 00:00:03.000\nSecond line'));
      final parsed = SubtitleCodec.decodeVtt(text);
      expect(parsed.length, 3);
      for (var i = 0; i < cues.length; i++) {
        expect(parsed[i].startMs, cues[i].startMs);
        expect(parsed[i].endMs, cues[i].endMs);
        expect(parsed[i].text, cues[i].text);
      }
    });

    test('VTT parsing accepts cue ids, settings, NOTE blocks and tags', () {
      const vtt = 'WEBVTT\n\nNOTE a comment\n\nintro\n00:01.000 --> 00:02.500 align:start line:0\n<i>Hello</i> &amp; welcome\n\n00:00:03.000 --> 00:00:04.000\nSecond\n';
      final parsed = SubtitleCodec.decodeVtt(vtt);
      expect(parsed.length, 2);
      expect(parsed.first.startMs, 1000);
      expect(parsed.first.endMs, 2500);
      expect(parsed.first.text, 'Hello & welcome');
      expect(parsed.last.text, 'Second');
    });

    test('SRT accepts dots and a BOM, and rejects broken files', () {
      final parsed = SubtitleCodec.decodeSrt('\uFEFF1\r\n00:00:01.000 --> 00:00:02.250\r\nHi\r\n');
      expect(parsed.single.startMs, 1000);
      expect(parsed.single.endMs, 2250);
      expect(
        () => SubtitleCodec.decodeSrt('not a subtitle file'),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'invalid_subtitle_file')),
      );
      expect(
        () => SubtitleCodec.decodeVtt('1\n00:00:01,000 --> 00:00:02,000\nNo header\n'),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'invalid_subtitle_file')),
      );
      expect(
        () => SubtitleCodec.decodeSrt('1\n00:00:02,000 --> 00:00:01,000\nBackwards\n'),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'invalid_subtitle_file')),
      );
    });

    test('time format helpers round trip', () {
      expect(formatSubtitleTime(0), '00:00.000');
      expect(formatSubtitleTime(65250), '01:05.250');
      expect(formatSubtitleTime(3661000), '1:01:01.000');
      expect(parseSubtitleTime('01:05.250'), 65250);
      expect(parseSubtitleTime('1:01:01.000'), 3661000);
      expect(parseSubtitleTime('2.5'), 2500);
      expect(parseSubtitleTime('nope'), isNull);
    });
  });

  group('Karaoke timing', () {
    test('chunks cover the cue, with gaps before, between and after words', () {
      const cue = SubtitleCue(
        id: 'k',
        startMs: 1000,
        endMs: 3000,
        text: 'One two',
        words: [
          SubtitleWord(text: 'One', startMs: 1300, endMs: 2000),
          SubtitleWord(text: 'two', startMs: 2200, endMs: 2800),
        ],
      );
      final timing = karaokeTimingForCue(cue);
      expect(timing.chunks.length, 5);
      expect(timing.chunks[0].isWord, isFalse);
      expect(timing.chunks[0].durationCs, 30);
      expect(timing.chunks[1].text.trim(), 'One');
      expect(timing.chunks[1].durationCs, 70);
      expect(timing.chunks[2].isWord, isFalse);
      expect(timing.chunks[2].durationCs, 20);
      expect(timing.chunks[3].text.trim(), 'two');
      expect(timing.chunks[3].durationCs, 60);
      expect(timing.chunks[4].isWord, isFalse);
      expect(timing.chunks[4].durationCs, 20);
      expect(timing.totalCs, 200);
      final sum = timing.chunks.fold<int>(0, (s, c) => s + c.durationCs);
      expect(sum, (cue.endMs - cue.startMs) ~/ 10);
    });

    test('words outside the cue are clamped and empty words are dropped', () {
      const cue = SubtitleCue(
        id: 'k',
        startMs: 1000,
        endMs: 2000,
        text: 'a b',
        words: [
          SubtitleWord(text: 'a', startMs: 0, endMs: 1200),
          SubtitleWord(text: '  ', startMs: 1200, endMs: 1300),
          SubtitleWord(text: 'b', startMs: 1900, endMs: 5000),
        ],
      );
      final timing = karaokeTimingForCue(cue);
      expect(timing.chunks.where((c) => c.isWord).length, 2);
      expect(timing.totalCs, 100);
      expect(karaokeAssText(cue, karaoke: true), '{\\k20}a {\\k70}{\\k10}b');
    });

    test('plain text and no-word cues produce no karaoke tags', () {
      expect(karaokeAssText(_cue(), karaoke: false), 'Hello brave new world');
      const noWords = SubtitleCue(id: 'n', startMs: 0, endMs: 1000, text: 'Plain');
      expect(karaokeAssText(noWords, karaoke: true), 'Plain');
      final timing = karaokeTimingForCue(noWords);
      expect(timing.chunks.single.durationCs, 100);
    });
  });

  group('ASS generation', () {
    test('colours and timestamps use ASS form', () {
      expect(assColorFromHex('#FFFFFFFF'), '&H00FFFFFF');
      expect(assColorFromHex('#FFFFD400'), '&H0000D4FF');
      expect(assColorFromHex('#99000000'), '&H66000000');
      expect(assTimestamp(0), '0:00:00.00');
      expect(assTimestamp(61230), '0:01:01.23');
      expect(assTimestamp(3661000), '1:01:01.00');
    });

    test('alignment, box and outline modes map to the ASS style line', () {
      expect(assAlignment(SubtitlePosition.bottom, SubtitleAlignment.left), 1);
      expect(assAlignment(SubtitlePosition.center, SubtitleAlignment.center), 5);
      expect(assAlignment(SubtitlePosition.top, SubtitleAlignment.right), 9);

      final plain = SubtitleStyleSpec(
        fontSize: 30,
        color: '#FFFFFFFF',
        outlineColor: '#FF000000',
        outlineWidth: 3,
        backgroundBox: false,
        shadow: 2,
        shadowColor: '#CC000000',
        alignment: SubtitleAlignment.left,
        position: SubtitlePosition.bottom,
      );
      final plainLine = assStyleLine(name: 'Default', style: plain, width: 1280, height: 720);
      expect(plainLine, startsWith('Style: Default,Arial,30,'));
      expect(plainLine, contains('&H00FFFFFF,&H00FFFFFF,&H00000000,'));
      final plainFields = plainLine.substring('Style: '.length).split(',');
      // BorderStyle=1 (outline + shadow), Outline=3, Shadow=2, Alignment=1.
      expect(plainFields[15], '1');
      expect(plainFields[16], '3');
      expect(plainFields[17], '2');
      expect(plainFields[18], '1');

      final boxed = SubtitleStylePresets.boxed.style;
      final boxedLine = assStyleLine(name: 'Boxed', style: boxed, width: 1920, height: 1080);
      final boxedFields = boxedLine.substring('Style: '.length).split(',');
      expect(boxedFields[15], '3', reason: 'box mode uses BorderStyle 3');
      expect(boxedFields[5], assColorFromHex(boxed.backgroundColor), reason: 'box colour is the ASS outline colour');
      expect(boxedFields[17], '0');
    });

    test('karaoke style gives primary = highlight colour and \\k tags in dialogue', () {
      final project = _project();
      final ass = buildProjectAss(
        project,
        const [
          SubtitleCue(id: 'c1', startMs: 0, endMs: 2000, text: 'Hello brave new world', styleId: 'karaoke', words: _words),
          SubtitleCue(id: 'c2', startMs: 2500, endMs: 3000, text: 'Line\nbreak'),
        ],
        width: 1280,
        height: 720,
      );
      expect(ass, contains('[Script Info]'));
      expect(ass, contains('PlayResX: 1280'));
      expect(ass, contains('PlayResY: 720'));
      expect(ass, contains('Style: Default,Arial,'));
      expect(ass, contains('Style: S_karaoke,Arial,'));
      expect(ass, contains('&H0000D4FF'), reason: 'karaoke highlight colour');
      expect(ass, contains('Dialogue: 0,0:00:00.00,0:00:02.00,S_karaoke,,0,0,0,,{\\k50}Hello {\\k50}brave {\\k50}new {\\k50}world'));
      expect(ass, contains('Dialogue: 0,0:00:02.50,0:00:03.00,Default,,0,0,0,,Line\\Nbreak'));
      final engine = DefaultSubtitleEngine();
      final exported = engine.export(_project(tracks: const []).copyWith(extensions: project.extensions), format: SubtitleFormat.ass);
      expect(exported, isNot(contains('Dialogue:')));
    });
  });

  group('Subtitle operations and commands', () {
    test('write and read cues on a subtitle track, creating the track when needed', () {
      final project = writeSubtitleCues(_project(), [_cue(), _cue(id: 'sub_2', start: 4500, end: 6000, text: 'Later', words: const [])]);
      final track = project.tracks.last;
      expect(track.type, TrackType.subtitle);
      expect(track.clips.length, 2);
      expect(track.clips.first.timelineStartMs, 0);
      expect(track.clips.first.durationMs, 4000);
      expect(track.clips.first.subtitleStyle, isNotNull);
      expect(track.clips.first.extensions['text'], 'Hello brave new world');
      expect((track.clips.first.extensions['words'] as List).length, 4);
      expect(project.extensions.subtitleStyles.keys, containsAll(['default', 'boxed', 'karaoke']));
      final cues = readSubtitleCues(project);
      expect(cues.length, 2);
      expect(cues.first.words.length, 4);
      expect(cues.first.words[1].text, 'brave');
      expect(cues.first.words[1].startMs, 500);
    });

    test('add, edit text, re-time with word snapping, delete with undo and redo', () {
      final history = TimelineHistory(_project());
      history.execute(AddSubtitleCueCommand(cue: _cue()));
      expect(readSubtitleCues(history.project).single.text, 'Hello brave new world');
      expect(history.canUndo, isTrue);

      history.execute(const UpdateSubtitleCueCommand(cueId: 'sub_1', text: 'Edited text'));
      expect(readSubtitleCues(history.project).single.text, 'Edited text');

      // 1450 snaps to the word boundary at 1500 when the words are close.
      history.execute(const UpdateSubtitleCueCommand(cueId: 'sub_1', startMs: 1450));
      var cue = readSubtitleCues(history.project).single;
      expect(cue.startMs, 1500, reason: 'start snapped to the word boundary');
      expect(cue.endMs, 4000);

      // 2400 ms is not within 300 ms of a boundary (word ends at 2000): kept.
      history.execute(const UpdateSubtitleCueCommand(cueId: 'sub_1', startMs: 2400));
      cue = readSubtitleCues(history.project).single;
      expect(cue.startMs, 2400);

      history.undo();
      expect(readSubtitleCues(history.project).single.startMs, 1500);
      history.redo();
      expect(readSubtitleCues(history.project).single.startMs, 2400);
      history.undo();
      history.undo();
      expect(readSubtitleCues(history.project).single.text, 'Edited text');
      history.undo();
      expect(readSubtitleCues(history.project).single.text, 'Hello brave new world');
      history.undo();
      expect(readSubtitleCues(history.project), isEmpty);
      expect(history.canUndo, isFalse);
    });

    test('an edit that breaks the time range or overlaps is rejected and history stays clean', () {
      final history = TimelineHistory(_project());
      history.execute(AddSubtitleCueCommand(cue: _cue()));
      history.execute(AddSubtitleCueCommand(cue: _cue(id: 'sub_2', start: 4500, end: 6000, text: 'Next', words: const [])));
      final undoBefore = history.undoCount;
      expect(() => history.execute(const UpdateSubtitleCueCommand(cueId: 'sub_1', endMs: 5000)), throwsA(isA<EngineException>()));
      expect(() => history.execute(const UpdateSubtitleCueCommand(cueId: 'sub_1', startMs: 4500, endMs: 4600)), throwsA(isA<EngineException>()));
      expect(history.undoCount, undoBefore);
      expect(readSubtitleCues(history.project).first.endMs, 4000);

      history.execute(const RemoveSubtitleCueCommand(cueId: 'sub_1'));
      expect(readSubtitleCues(history.project).single.id, 'sub_2');
      history.undo();
      expect(readSubtitleCues(history.project).length, 2);
    });

    test('split snaps to the nearest word boundary and merge joins the words back', () {
      final history = TimelineHistory(_project());
      history.execute(AddSubtitleCueCommand(cue: _cue()));
      history.execute(SplitSubtitleCueCommand(cueId: 'sub_1', atMs: 1200, newId: () => 'sub_2'));
      final cues = readSubtitleCues(history.project);
      expect(cues.length, 2);
      expect(cues[0].startMs, 0);
      expect(cues[0].endMs, 1000, reason: '1200 snaps to the nearer boundary at 1000');
      expect(cues[0].text, 'Hello brave');
      expect(cues[0].words.map((w) => w.text).toList(), ['Hello', 'brave']);
      expect(cues[1].id, 'sub_2');
      expect(cues[1].startMs, 1000);
      expect(cues[1].endMs, 4000);
      expect(cues[1].text, 'new world');
      expect(cues[1].words.map((w) => w.text).toList(), ['new', 'world']);

      history.execute(const MergeSubtitleCuesCommand(firstId: 'sub_1'));
      final merged = readSubtitleCues(history.project).single;
      expect(merged.startMs, 0);
      expect(merged.endMs, 4000);
      expect(merged.text, 'Hello brave new world');
      expect(merged.words.length, 4);

      history.undo();
      expect(readSubtitleCues(history.project).length, 2);
      history.undo();
      expect(readSubtitleCues(history.project).single.text, 'Hello brave new world');
      expect(() => history.execute(const MergeSubtitleCuesCommand(firstId: 'sub_1')), throwsA(isA<EngineException>()));

      // Text without words splits near the time fraction at a space.
      history.execute(AddSubtitleCueCommand(cue: _cue(id: 'sub_plain', start: 5000, end: 7000, text: 'one two three four', words: const [])));
      history.execute(SplitSubtitleCueCommand(cueId: 'sub_plain', atMs: 6000, newId: () => 'sub_plain2'));
      final plain = readSubtitleCues(history.project).where((c) => c.startMs >= 5000).toList();
      expect(plain.length, 2);
      expect(plain[0].text.isNotEmpty && plain[1].text.isNotEmpty, isTrue);
      expect('${plain[0].text} ${plain[1].text}', 'one two three four');
    });

    test('style presets are real styles and applying one updates the cues', () {
      final history = TimelineHistory(_project());
      history.execute(AddSubtitleCueCommand(cue: _cue()));
      history.execute(const ApplySubtitleStyleCommand(styleId: 'karaoke', presetId: 'karaoke'));
      var project = history.project;
      expect(readSubtitleCues(project).single.styleId, 'karaoke');
      expect(project.extensions.subtitleStyles['karaoke']!.karaoke, isTrue);
      expect(project.extensions.subtitleStyles['karaoke']!.karaokeHighlightColor, '#FFFFD400');
      expect(readSubtitleCues(project).single.styleId, isNotNull);

      final edited = project.extensions.subtitleStyles['karaoke']!.copyWith(shadow: 4, alignment: SubtitleAlignment.right);
      history.execute(SetSubtitleStyleCommand(styleId: 'karaoke', style: edited));
      project = history.project;
      expect(project.extensions.subtitleStyles['karaoke']!.shadow, 4);
      expect(project.extensions.subtitleStyles['karaoke']!.alignment, SubtitleAlignment.right);
      history.undo();
      expect(history.project.extensions.subtitleStyles['karaoke']!.shadow, isNot(4));

      final styled = resolveSubtitleStyle(project, 'karaoke');
      expect(styled.karaoke, isTrue);
      expect(SubtitleStylePresets.all.length, 3);
      expect(SubtitleStylePresets.boxed.style.backgroundBox, isTrue);
      expect(SubtitleStylePresets.standard.style.karaoke, isFalse);

      history.execute(const SetSubtitleBurnInCommand(enabled: false));
      expect(subtitleBurnInEnabled(history.project), isFalse);
      history.undo();
      expect(subtitleBurnInEnabled(history.project), isTrue);
    });

    test('subtitle clips, words and the new style fields survive JSON round trip', () {
      final base = _project();
      final project = writeSubtitleCues(base, [
        _cue(styleId: 'karaoke'),
      ]).copyWith(
        extensions: base.extensions.copyWith(subtitleStyles: {
          'karaoke': SubtitleStylePresets.karaoke.style.copyWith(shadow: 3, alignment: SubtitleAlignment.left, fontSize: 33),
        }),
      );
      // writeSubtitleCues added the preset styles; re-apply our edited style.
      final edited = writeSubtitleStyle(project, 'karaoke', SubtitleStylePresets.karaoke.style.copyWith(shadow: 3, alignment: SubtitleAlignment.left, fontSize: 33));
      final codec = ProjectCodec();
      final decoded = codec.decode(codec.encode(edited));
      expect(decoded.toJson(), edited.toJson());
      final cues = readSubtitleCues(decoded);
      expect(cues.single.words.length, 4);
      expect(cues.single.words[3].endMs, 2000);
      expect(cues.single.styleId, 'karaoke');
      final style = decoded.extensions.subtitleStyles['karaoke']!;
      expect(style.shadow, 3);
      expect(style.alignment, SubtitleAlignment.left);
      expect(style.fontSize, 33);
    });

    test('DefaultSubtitleEngine imports and exports SRT and VTT and refuses ASS import', () {
      final engine = DefaultSubtitleEngine();
      final project = engine.import(
        _project(),
        content: '1\n00:00:01,000 --> 00:00:02,000\nHello\n\n2\n00:00:03,000 --> 00:00:04,000\nWorld\n',
        format: SubtitleFormat.srt,
      );
      final cues = engine.readCues(project);
      expect(cues.length, 2);
      expect(cues.first.id, startsWith('sub_'));
      final vtt = engine.export(project, format: SubtitleFormat.vtt);
      expect(vtt, startsWith('WEBVTT'));
      expect(vtt, contains('Hello'));
      final replaced = engine.import(project, content: 'WEBVTT\n\n00:01.000 --> 00:02.000\nOnly\n', format: SubtitleFormat.vtt, replaceExisting: true);
      expect(engine.readCues(replaced).single.text, 'Only');
      expect(
        () => engine.import(project, content: 'x', format: SubtitleFormat.ass),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'invalid_subtitle_file')),
      );
    });
  });

  group('FFmpeg burn-in command building', () {
    RenderPlan planFor(Project project) {
      final settings = ExportSettings(container: ExportContainer.mp4, videoCodec: VideoCodec.h264, audioCodec: AudioCodec.aac, width: 640, height: 360, fps: 25, quality: ExportQuality.draft, includeAudio: false);
      return buildRenderPlan(project, settings, outputPath: '/tmp/out.mp4', pathFor: (_) => '/tmp/clip.mp4');
    }

    Project projectWithSubtitle() {
      final base = _project().copyWith(
        tracks: const [
          TimelineTrack(
            id: 't_video',
            type: TrackType.video,
            name: 'Video',
            clips: [TimelineClip(id: 'c_video', sourceRef: 'm_video', timelineStartMs: 0, durationMs: 4000)],
          ),
        ],
      );
      return writeSubtitleCues(base, [_cue()]);
    }

    test('the subtitles filter is added and subtitle PNG overlays are skipped', () {
      final plan = planFor(projectWithSubtitle());
      expect(plan.visuals.where((l) => l.isSubtitle).length, 1);
      final built = buildExportArgs(plan, subtitleAssPath: '/tmp/zeron test/sub.ass');
      final filter = built.args[built.args.indexOf('-filter_complex') + 1];
      expect(filter, contains("subtitles=filename='/tmp/zeron test/sub.ass'"));
      expect(filter, contains('format=yuv420p,subtitles='));
      // Input 0 is the black canvas, input 1 is the video; no PNG input for the subtitle.
      expect(built.args.where((a) => a == '-i').length, 2);
      expect(built.args.where((a) => a == '-loop').isEmpty, isTrue);
    });

    test('without an ASS file the subtitle stays a PNG overlay and no subtitles filter is used', () {
      final plan = planFor(projectWithSubtitle());
      final skipped = buildExportArgs(plan);
      expect(skipped.args.join(' '), isNot(contains('subtitles=')));
      expect(skipped.warnings.any((w) => w.contains('sub_1')), isTrue);
      expect(skipped.args.where((a) => a == '-loop').isEmpty, isTrue);
      final withPng = buildExportArgs(plan, overlayImages: {'sub_1': '/tmp/sub_1.png'});
      final filter = withPng.args[withPng.args.indexOf('-filter_complex') + 1];
      expect(filter, isNot(contains('subtitles=')));
      expect(withPng.args.where((a) => a == '-loop').length, 1);
    });

    test('filter path escaping handles Windows and Unix paths', () {
      expect(escapeFfmpegFilterPath('/tmp/a b/sub.ass'), "'/tmp/a b/sub.ass'");
      expect(escapeFfmpegFilterPath(r'C:\Users\me\Zeron\sub.ass'), r"'C\:/Users/me/Zeron/sub.ass'");
      expect(escapeFfmpegFilterPath("/tmp/it's.ass"), r"'/tmp/it\'s.ass'");
    });
  });

  group('Local speech engines', () {
    test('whisper path resolution: env, bundled folder, exe folder, models folder', () {
      final exe = p.join('/Apps', 'Zeron', 'zeron.exe');
      final exeDir = p.dirname(exe);
      final bundledDir = p.join(exeDir, 'whisper');
      final binaryCandidate = p.join(bundledDir, 'whisper-cli.exe');
      final modelCandidate = p.join(bundledDir, 'ggml-large-v3-turbo-q5_0.bin');
      final modelsDir = p.join('/docs', 'models');
      final paths = resolveWhisperPaths(
        executablePath: exe,
        modelsDirectory: modelsDir,
        windows: true,
        exists: (path) => path == binaryCandidate,
      );
      expect(paths.binaryPath, binaryCandidate);
      expect(paths.modelPath, p.join(modelsDir, 'ggml-large-v3-turbo-q5_0.bin'));

      final found = resolveWhisperPaths(
        executablePath: exe,
        modelsDirectory: modelsDir,
        windows: true,
        exists: (path) => path == modelCandidate,
      );
      expect(found.modelPath, modelCandidate);
      expect(found.binaryPath, binaryCandidate);

      final fromEnv = resolveWhisperPaths(
        executablePath: p.join('/Apps', 'Zeron', 'zeron.exe'),
        modelsDirectory: p.join('/docs', 'models'),
        windows: false,
        exists: (_) => false,
        envBinary: '/opt/whisper/whisper-cli',
        envModel: '/opt/models/ggml-small.bin',
      );
      expect(fromEnv.binaryPath, '/opt/whisper/whisper-cli');
      expect(fromEnv.modelPath, '/opt/models/ggml-small.bin');

      final nothingExe = p.join('/Apps', 'Zeron', 'zeron');
      final nothingDir = p.dirname(nothingExe);
      final nothing = resolveWhisperPaths(
        executablePath: nothingExe,
        modelsDirectory: p.join('/docs', 'models'),
        windows: false,
        exists: (_) => false,
      );
      expect(nothing.binaryPath, p.join(nothingDir, 'whisper', 'whisper-cli'));
      expect(nothing.modelPath, p.join('/docs', 'models', 'ggml-large-v3-turbo-q5_0.bin'));
    });

    test('FFmpeg audio extraction and whisper arguments', () {
      final extract = whisperAudioExtractArgs(inputPath: 'in.mp4', outputWavPath: 'out.wav', startMs: 1500, durationMs: 2500);
      expect(extract, containsAllInOrder(['-ss', '1.500', '-i', 'in.mp4', '-t', '2.500', '-ac', '1', '-ar', '16000', '-c:a', 'pcm_s16le', 'out.wav']));
      expect(extract, contains('-vn'));
      final whisper = whisperTranscribeArgs(modelPath: 'm.bin', wavPath: 'a.wav', outputPrefix: '/tmp/out', languageCode: null);
      expect(whisper, containsAllInOrder(['-m', 'm.bin', '-f', 'a.wav', '-of', '/tmp/out', '-ojf', '-l', 'auto', '-ml', '1', '-sow']));
      expect(whisperTranscribeArgs(modelPath: 'm.bin', wavPath: 'a.wav', outputPrefix: 'o', languageCode: 'ar'), containsAllInOrder(['-l', 'ar']));
    });

    test('whisper JSON parsing merges tokens into words with timing', () {
      const json = '''
      {"result":{"language":"en"},"transcription":[
        {"offsets":{"from":0,"to":2000},"text":" Hello brave world.","tokens":[
          {"text":" Hel","offsets":{"from":0,"to":240}},
          {"text":"lo","offsets":{"from":240,"to":500}},
          {"text":" brave","offsets":{"from":540,"to":1100}},
          {"text":" world","offsets":{"from":1180,"to":1800}},
          {"text":".","offsets":{"from":1800,"to":1850}}
        ]}
      ]}''';
      final transcript = parseWhisperJson(json);
      expect(transcript.language, 'en');
      expect(transcript.words.map((w) => w.text).toList(), ['Hello', 'brave', 'world.']);
      expect(transcript.words.first.startMs, 0);
      expect(transcript.words.first.endMs, 500);
      expect(transcript.words[1].startMs, 540);
      expect(transcript.words[2].endMs, 1850);
      expect(transcript.text, 'Hello brave world.');

      // Real whisper.cpp output with control tokens and timestamp markers.
      const realShape = '''
      {"result":{"language":"en"},"transcription":[
        {"tokens":[
          {"text":"[_BEG_]","offsets":{"from":0,"to":0}},
          {"text":"[_LANG_en]","offsets":{"from":0,"to":0}},
          {"text":"[_TRANSCRIBE_]","offsets":{"from":0,"to":0}},
          {"text":" And","offsets":{"from":0,"to":300}},
          {"text":" so","offsets":{"from":320,"to":560}},
          {"text":" country.","offsets":{"from":9000,"to":9600}},
          {"text":"[_TT_528]","offsets":{"from":9600,"to":9600}}
        ]}
      ]}''';
      final real = parseWhisperJson(realShape);
      expect(real.words.map((w) => w.text).toList(), ['And', 'so', 'country.']);
      expect(real.words.last.endMs, 9600);
      expect(() => parseWhisperJson('not json'), throwsA(isA<EngineException>().having((e) => e.code, 'code', 'transcription_failed')));
      expect(() => parseWhisperJson('{"x":1}'), throwsA(isA<EngineException>().having((e) => e.code, 'code', 'transcription_failed')));
    });

    test('WhisperCppEngine runs the process, reads its JSON and reports missing files', () async {
      final dir = await Directory.systemTemp.createTemp('zeron_whisper_test_');
      addTearDown(() => dir.delete(recursive: true));
      final wav = File(p.join(dir.path, 'audio.wav'))..writeAsBytesSync(List<int>.filled(100, 0));
      final missing = WhisperCppEngine(binaryPath: p.join(dir.path, 'nope.exe'), modelPath: p.join(dir.path, 'model.bin'), outputDirectory: dir);
      expect((await missing.status()).state, SpeechEngineState.missingBinary);
      await expectLater(
        missing.transcribe(audioPath: wav.path),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'stt_unavailable')),
      );

      final binary = File(p.join(dir.path, 'whisper-cli'))..writeAsStringSync('fake');
      final model = File(p.join(dir.path, 'ggml-tiny.bin'))..writeAsStringSync('fake');
      final noModel = WhisperCppEngine(binaryPath: binary.path, modelPath: p.join(dir.path, 'model.bin'), outputDirectory: dir);
      expect((await noModel.status()).state, SpeechEngineState.missingModel);

      List<String>? seenArgs;
      final engine = WhisperCppEngine(
        binaryPath: binary.path,
        modelPath: model.path,
        outputDirectory: dir,
        processLauncher: (exe, args) async {
          seenArgs = args;
          final prefix = args[args.indexOf('-of') + 1];
          File('$prefix.json').writeAsStringSync(
            '{"result":{"language":"en"},"transcription":[{"tokens":[{"text":" Hi","offsets":{"from":0,"to":300}},{"text":" there","offsets":{"from":320,"to":700}}]}]}',
          );
          return ProcessResult(0, 0, '', '');
        },
      );
      expect((await engine.status()).ready, isTrue);
      final transcript = await engine.transcribe(audioPath: wav.path, languageCode: 'en');
      expect(transcript.words.map((w) => w.text).toList(), ['Hi', 'there']);
      expect(seenArgs, containsAllInOrder(['-m', model.path, '-f', wav.path, '-ojf', '-l', 'en']));
      expect(File(p.join(dir.path, 'whisper_0.json')).existsSync(), isFalse);

      final failing = WhisperCppEngine(
        binaryPath: binary.path,
        modelPath: model.path,
        outputDirectory: dir,
        processLauncher: (exe, args) async => ProcessResult(1, 1, '', 'model load failed'),
      );
      await expectLater(
        failing.transcribe(audioPath: wav.path),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'transcription_failed')),
      );
    });

    test('words are grouped into cues on pauses, punctuation, length and time', () {
      final words = [
        const SpeechWord(text: 'Hello', startMs: 0, endMs: 400),
        const SpeechWord(text: 'world', startMs: 420, endMs: 800),
        const SpeechWord(text: 'Next', startMs: 1900, endMs: 2300), // 1100 ms pause
        const SpeechWord(text: 'cue', startMs: 2300, endMs: 2600),
        const SpeechWord(text: 'here.', startMs: 2600, endMs: 3000), // sentence end
        const SpeechWord(text: 'More', startMs: 3100, endMs: 3400),
      ];
      var n = 0;
      final cues = groupWordsIntoCues(words, newId: () => 'c${++n}');
      expect(cues.map((c) => c.text).toList(), ['Hello world', 'Next cue here.', 'More']);
      expect(cues[0].startMs, 0);
      expect(cues[0].endMs, 800);
      expect(cues[1].startMs, 1900);
      expect(cues[1].endMs, 3000);
      expect(cues[1].words.length, 3);
      expect(cues[1].words.first.text, 'Next');

      var m = 0;
      final short = groupWordsIntoCues(
        [for (var i = 0; i < 6; i++) SpeechWord(text: 'w$i', startMs: i * 200, endMs: i * 200 + 180)],
        newId: () => 's${++m}',
        maxWords: 2,
      );
      expect(short.length, 3);
      expect(short.first.text, 'w0 w1');
    });

    test('transcription service extracts audio, runs the engine and shifts cues to the timeline', () async {
      final dir = await Directory.systemTemp.createTemp('zeron_stt_test_');
      addTearDown(() => dir.delete(recursive: true));
      final runner = _FakeFfmpegRunner();
      final speech = _FakeSpeechEngine(words: const [
        SpeechWord(text: 'Hello', startMs: 0, endMs: 500),
        SpeechWord(text: 'there', startMs: 600, endMs: 1000),
      ]);
      final service = SubtitleTranscriptionService(
        runner: runner,
        scratchDirectory: dir,
        speech: speech,
        subtitles: DefaultSubtitleEngine(),
      );
      final media = File(p.join(dir.path, 'clip.mp4'))..writeAsBytesSync(const [1, 2, 3]);
      final progress = <double>[];
      final cues = await service.transcribeMedia(
        filePath: media.path,
        sourceStartMs: 1000,
        sourceDurationMs: 5000,
        timelineStartMs: 4000,
        languageCode: 'en',
        onProgress: progress.add,
      );
      expect(runner.calls.single, containsAllInOrder(['-ss', '1.000', '-i', media.path, '-t', '5.000', '-ac', '1', '-ar', '16000', '-c:a', 'pcm_s16le']));
      expect(speech.lastLanguage, 'en');
      expect(cues.single.text, 'Hello there');
      expect(cues.single.startMs, 4000);
      expect(cues.single.endMs, 5000);
      expect(cues.single.words.first.startMs, 4000);
      expect(progress.last, 1);
      // The temporary WAV is deleted after the run.
      expect(dir.listSync().whereType<File>().where((f) => f.path.endsWith('.wav')), isEmpty);

      final missing = _FakeSpeechEngine(words: const [], ready: false);
      final notReady = SubtitleTranscriptionService(runner: runner, scratchDirectory: dir, speech: missing, subtitles: DefaultSubtitleEngine());
      await expectLater(
        notReady.transcribeMedia(filePath: media.path),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'stt_unavailable')),
      );

      final failing = _FakeFfmpegRunner(fail: true);
      final badAudio = SubtitleTranscriptionService(runner: failing, scratchDirectory: dir, speech: speech, subtitles: DefaultSubtitleEngine());
      await expectLater(
        badAudio.transcribeMedia(filePath: media.path),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'audio_extract_failed')),
      );
    });

    test('translation reports unavailable and never returns text', () async {
      final engine = LocalTranslationEngine(modelPath: '/missing/translation.bin', runnerPath: '');
      expect(engine.status().available, isFalse);
      expect(engine.status().reason, contains('No local translation model'));
      expect(
        () => engine.translate('hello', fromLanguage: 'en', toLanguage: 'ar'),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'translation_unavailable')),
      );
    });

    test('model downloader writes the file and fails cleanly on HTTP errors', () async {
      final dir = await Directory.systemTemp.createTemp('zeron_download_test_');
      addTearDown(() => dir.delete(recursive: true));
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) {
        if (request.uri.path == '/model.bin') {
          request.response
            ..headers.contentLength = 6
            ..add([1, 2, 3, 4, 5, 6]);
        } else {
          request.response.statusCode = 404;
        }
        request.response.close();
      });
      final destination = p.join(dir.path, 'models', 'ggml-tiny.bin');
      final progress = <int>[];
      await downloadWhisperModel(
        url: 'http://127.0.0.1:${server.port}/model.bin',
        destination: destination,
        onProgress: (received, total) => progress.add(total),
      );
      expect(File(destination).lengthSync(), 6);
      expect(File('$destination.part').existsSync(), isFalse);
      expect(progress.last, 6);
      await expectLater(
        downloadWhisperModel(url: 'http://127.0.0.1:${server.port}/missing', destination: p.join(dir.path, 'x.bin')),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'model_download_failed')),
      );
      expect(File(p.join(dir.path, 'x.bin')).existsSync(), isFalse);
    });
  });
}
