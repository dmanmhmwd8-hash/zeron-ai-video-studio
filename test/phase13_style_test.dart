// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/engines/export_engine.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/process_ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_extensions.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_settings.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/features/settings/application/settings_controller.dart';
import 'package:zeron_ai_video_studio/features/settings/data/settings_store.dart';
import 'package:zeron_ai_video_studio/features/settings/domain/app_settings.dart';
import 'package:zeron_ai_video_studio/features/style/application/style_service.dart';
import 'package:zeron_ai_video_studio/features/style/data/style_profile_store.dart';
import 'package:zeron_ai_video_studio/features/subtitles/domain/subtitle_style_presets.dart';
import 'package:zeron_ai_video_studio/render/ffmpeg_export_engine.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_commands.dart';

final String _ffmpegDir =
    Platform.environment['FFMPEG_DIR'] ?? '/opt/freebuff/ffmpeg/bin';
final String _ffmpeg = p.join(_ffmpegDir, Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg');
final String _ffprobe = p.join(_ffmpegDir, Platform.isWindows ? 'ffprobe.exe' : 'ffprobe');
final bool _hasFfmpeg = File(_ffmpeg).existsSync() && File(_ffprobe).existsSync();

final DateTime _t = DateTime.utc(2026, 1, 1);

MediaSource _media(String id, String name, MediaType type, int durationMs, {String? originalPath}) =>
    MediaSource(
      id: id,
      name: name,
      type: type,
      storageMode: MediaStorageMode.reference,
      sizeBytes: 1000,
      importedAt: _t,
      originalPath: originalPath,
      durationMs: durationMs,
      width: type == MediaType.video ? 320 : null,
      height: type == MediaType.video ? 180 : null,
      fps: type == MediaType.video ? 25 : null,
      hasAudio: type != MediaType.image,
    );

Project _project(String id, String name, List<MediaSource> media, List<TimelineTrack> tracks, {ProjectExtensions? ext}) {
  final base = Project.fromDraft(
    id: id,
    draft: ProjectDraft(
      name: name,
      aspectRatio: AspectRatioSpec.landscape16x9,
      fps: 25,
      resolutionPreset: ResolutionPreset.p720,
    ),
    now: _t,
  );
  return base.copyWith(
    mediaSources: media,
    tracks: tracks,
    extensions: ext ?? const ProjectExtensions(),
  );
}

TimelineClip _clip(String id, String mediaId, int startMs, int durMs, {int sourceIn = 0, double speed = 1, ClipTransform transform = ClipTransform.identity, ColorAdjustments? color, SubtitleStyleSpec? sub, String? text}) =>
    TimelineClip(
      id: id,
      sourceRef: mediaId,
      label: text,
      startInSourceMs: sourceIn,
      timelineStartMs: startMs,
      durationMs: durMs,
      speed: speed,
      transform: transform,
      color: color,
      subtitleStyle: sub,
      extensions: text == null ? const {} : {'text': text},
    );

TransitionInstance _tr(String id, String type, String from, String to, int durMs) =>
    TransitionInstance(id: id, transitionType: type, fromClipId: from, toClipId: to, durationMs: durMs);

/// Three synthetic finished projects with known timelines. All expected
/// learned numbers below are hand-computed from these values.
List<Project> _syntheticProjects() {
  // P1: 3 video shots (2000, 4000, 4000), trims, one speed change, one
  // zoom, one graded clip with LUT, two crossDissolve transitions (400 and
  // 500), one audio clip at 0.5, normalise -14 and ducking -10.
  final p1 = _project(
    'p1',
    'أول',
    [
      _media('mv1', 'a.mp4', MediaType.video, 5000),
      _media('mv2', 'b.mp4', MediaType.video, 7000),
      _media('mv3', 'c.mp4', MediaType.video, 12000),
      _media('ma1', 'speech.wav', MediaType.audio, 4000),
    ],
    [
      TimelineTrack(
        id: 'v1',
        type: TrackType.video,
        name: 'فيديو',
        clips: [
          _clip('c1', 'mv1', 0, 2000, sourceIn: 300, color: const ColorAdjustments(exposure: 0.5, lutId: 'warm.cube')),
          _clip('c2', 'mv2', 2000, 4000, sourceIn: 200),
          _clip('c3', 'mv3', 6000, 4000, sourceIn: 100, speed: 1.5, transform: const ClipTransform(scaleX: 1.2, scaleY: 1.2)),
        ],
        transitions: [_tr('t1', 'crossDissolve', 'c1', 'c2', 400)],
      ),
      TimelineTrack(
        id: 'a1',
        type: TrackType.audio,
        name: 'صوت',
        clips: [_clip('ac1', 'ma1', 0, 4000)], // volume set below
      ),
    ],
    ext: ProjectExtensions(
      transitions: [_tr('t2', 'crossDissolve', 'c1', 'c2', 500)],
      color: const ProjectColorSettings(master: ColorAdjustments(exposure: 0.4, contrast: 0.2)),
      audio: const ProjectAudioSettings(normalize: true, targetLufs: -14, ducking: true, duckingAmountDb: -10),
    ),
  );

  // P2: 2 video shots (6000, 8000), one fadeToBlack (300), two subtitle cues
  // (font 28 and 32, karaoke on), one title at 500 ms for 3000 ms, one audio
  // clip at 0.7, normalise -16 and ducking -14.
  final p2 = _project(
    'p2',
    'ثاني',
    [
      _media('mv4', 'd.mp4', MediaType.video, 8000),
      _media('mv5', 'e.mp4', MediaType.video, 9000),
      _media('ma2', 'music.wav', MediaType.audio, 6000),
    ],
    [
      TimelineTrack(
        id: 'v2',
        type: TrackType.video,
        name: 'فيديو',
        clips: [
          _clip('c4', 'mv4', 0, 6000, sourceIn: 100),
          _clip('c5', 'mv5', 6000, 8000, sourceIn: 400),
        ],
        transitions: [_tr('t3', 'fadeToBlack', 'c4', 'c5', 300)],
      ),
      TimelineTrack(
        id: 's2',
        type: TrackType.subtitle,
        name: 'ترجمة',
        clips: [
          _clip('sc1', '', 0, 1000, text: 'مرحبا', sub: const SubtitleStyleSpec(fontSize: 28, position: SubtitlePosition.bottom, maxLines: 2, karaoke: true)),
          _clip('sc2', '', 1000, 2000, text: 'كيف حالك اليوم', sub: const SubtitleStyleSpec(fontSize: 32, position: SubtitlePosition.bottom, maxLines: 2, karaoke: true)),
        ],
      ),
      TimelineTrack(
        id: 'txt2',
        type: TrackType.text,
        name: 'عناوين',
        clips: [_clip('ti1', '', 500, 3000, text: 'العنوان')],
      ),
      TimelineTrack(
        id: 'a2',
        type: TrackType.audio,
        name: 'صوت',
        clips: [_clip('ac2', 'ma2', 0, 6000)],
      ),
    ],
    ext: const ProjectExtensions(
      color: ProjectColorSettings(master: ColorAdjustments(exposure: 0.6, contrast: 0.4)),
      audio: ProjectAudioSettings(normalize: true, targetLufs: -16, ducking: true, duckingAmountDb: -14),
    ),
  );

  // P3: 1 video shot (1500), no transitions, neutral master, audio defaults.
  final p3 = _project(
    'p3',
    'ثالث',
    [_media('mv6', 'f.mp4', MediaType.video, 10000)],
    [
      TimelineTrack(
        id: 'v3',
        type: TrackType.video,
        name: 'فيديو',
        clips: [_clip('c6', 'mv6', 0, 1500, sourceIn: 0)],
      ),
    ],
  );

  // Set the two audio clip volumes by rebuilding their audio tracks.
  Project withVolume(Project project, String trackId, double volume) {
    return project.copyWith(
      tracks: [
        for (final t in project.tracks)
          if (t.id == trackId)
            t.copyWith(clips: [for (final c in t.clips) c.copyWith(volume: volume)])
          else
            t,
      ],
    );
  }

  return [withVolume(p1, 'a1', 0.5), withVolume(p2, 'a2', 0.7), p3];
}

Future<String> _probeJson(String path) async {
  final r = await Process.run(_ffprobe, [
    '-v', 'error', '-select_streams', 'v:0',
    '-show_entries', 'stream=codec_name,width,height:format=duration',
    '-of', 'json', path,
  ]);
  if (r.exitCode != 0) throw StateError('ffprobe failed: ${r.stderr}');
  return r.stdout.toString();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('phase13_');
  });

  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Phase 13 learning', () {
    test('synthetic project set yields the hand-computed style numbers', () {
      final projects = _syntheticProjects();
      final profile = const StyleTrainer().train(projects, now: _t);

      // Shots: 2000, 4000, 4000, 6000, 8000, 1500 (6 shots).
      expect(profile.projectCount, 3);
      expect(profile.cuts.shotCount, 6);
      expect(profile.cuts.minMs, 1500);
      expect(profile.cuts.meanMs, 4250);
      expect(profile.cuts.maxMs, 8000);
      expect(profile.cuts.histogram, [1, 1, 3, 1]);
      // Cuts: p1 2, p2 1, p3 0 = 3 cuts. Timeline: p1 6000 + 4000/1.5 = 8667 ms
      // (speed 1.5 shortens the clip on the timeline), p2 14000 ms, p3 1500 ms
      // -> 24167 ms. Rate = 3 / (24167 / 60000) = 7.4482 cuts per minute.
      expect(projects.map((e) => e.durationMs).toList(), [8667, 14000, 1500]);
      expect(profile.cuts.cutRatePerMin, closeTo(3 / (24167 / 60000), 1e-6));

      // Transitions: crossDissolve 400, crossDissolve 500, fadeToBlack 300.
      expect(profile.transitions.total, 3);
      expect(profile.transitions.counts, {'crossDissolve': 2, 'fadeToBlack': 1});
      expect(profile.transitions.dominantType, 'crossDissolve');
      expect(profile.transitions.meanDurationMs, closeTo(400, 1e-6));

      // Trims: heads 300,200,100,100,400,0 -> 183.33; tails 2700,2800,5900,1900,600,8500 -> 3733.33.
      expect(profile.trims.samples, 6);
      expect(profile.trims.meanHeadPadMs, closeTo(1100 / 6, 1e-6));
      expect(profile.trims.meanTailPadMs, closeTo(22400 / 6, 1e-6));

      // Subtitles: fonts 28 and 32; bottom; 2 lines; karaoke on; cues 1000 and 2000;
      // characters per line: 5 and 14.
      expect(profile.subtitles.samples, 2);
      expect(profile.subtitles.meanFontSize, closeTo(30, 1e-6));
      expect(profile.subtitles.position, 'bottom');
      expect(profile.subtitles.maxLines, 2);
      expect(profile.subtitles.karaoke, isTrue);
      expect(profile.subtitles.meanCueDurationMs, closeTo(1500, 1e-6));
      expect(profile.subtitles.meanCharsPerLine, closeTo(9.5, 1e-6));

      // Colour: one graded clip with warm.cube; master exposure (0.4+0.6+0)/3, contrast (0.2+0.4+0)/3.
      expect(profile.color.gradedClips, 1);
      expect(profile.color.lutClips, 1);
      expect(profile.color.luts, ['warm.cube']);
      expect(profile.color.meanExposure, closeTo(0.4 / 3 + 0.2, 1e-6)); // (0.4+0.6+0)/3
      expect(profile.color.meanContrast, closeTo(0.6 / 3, 1e-6));

      // Speed: c3 at 1.5 out of 6 clips.
      expect(profile.speed.changedClips, 1);
      expect(profile.speed.meanSpeed, closeTo(6.5 / 6, 1e-6));

      // Reframe: c3 scaled 1.2.
      expect(profile.reframe.reframedClips, 1);
      expect(profile.reframe.meanScale, closeTo(1.2, 1e-6));

      // Audio: 2 of 3 normalise (-14, -16), 2 of 3 duck (-10, -14), clips 0.5 and 0.7.
      expect(profile.audio.projectSamples, 3);
      expect(profile.audio.normalizeFraction, closeTo(2 / 3, 1e-6));
      expect(profile.audio.meanTargetLufs, closeTo(-15, 1e-6));
      expect(profile.audio.duckingFraction, closeTo(2 / 3, 1e-6));
      expect(profile.audio.meanDuckingDb, closeTo(-12, 1e-6));
      expect(profile.audio.audioClips, 2);
      expect(profile.audio.meanAudioClipVolume, closeTo(0.6, 1e-6));

      // Titles: one title at 500 ms for 3000 ms.
      expect(profile.titles.titleCount, 1);
      expect(profile.titles.meanFirstTitleStartMs, closeTo(500, 1e-6));
      expect(profile.titles.meanTitleDurationMs, closeTo(3000, 1e-6));

      final preview = profile.previewLinesAr();
      expect(preview.length, 12);
      expect(preview.any((l) => l.contains('7.45')), isTrue, reason: 'cut rate shown');
      expect(preview.any((l) => l.contains('4250')), isTrue, reason: 'mean shot shown');
      expect(preview.any((l) => l.contains('crossDissolve')), isTrue);
      expect(preview.any((l) => l.contains('-15.0 LUFS')), isTrue);
      expect(preview.any((l) => l.contains('-12.0 ديسيبل')), isTrue);

      print('MEASURED style learn: projects=3 shots=6 minMs=1500 meanMs=4250 maxMs=8000 '
          'histogram=${profile.cuts.histogram} cutRate=${profile.cuts.cutRatePerMin.toStringAsFixed(2)}/min '
          'transitions=3 dominant=crossDissolve meanMs=${profile.transitions.meanDurationMs.toStringAsFixed(0)} '
          'trimHead=${profile.trims.meanHeadPadMs.toStringAsFixed(1)} trimTail=${profile.trims.meanTailPadMs.toStringAsFixed(1)} '
          'subFont=${profile.subtitles.meanFontSize.toStringAsFixed(1)} subCueMs=${profile.subtitles.meanCueDurationMs.toStringAsFixed(0)} '
          'subChars=${profile.subtitles.meanCharsPerLine.toStringAsFixed(1)} karaoke=${profile.subtitles.karaoke} '
          'speedChanged=1 meanSpeed=${profile.speed.meanSpeed.toStringAsFixed(2)} reframed=1 scale=1.2 '
          'audioTarget=${profile.audio.meanTargetLufs.toStringAsFixed(1)} duckDb=${profile.audio.meanDuckingDb.toStringAsFixed(1)} '
          'clipVolume=${profile.audio.meanAudioClipVolume.toStringAsFixed(2)}');
    });
  });

  group('Phase 13 round-trip, fallback and apply', () {
    test('trained profile saves, loads, proposes four items and applies as undoable commands', () async {
      final storage = StorageManager(baseDirectory: Directory(p.join(tempDir.path, 'data')));
      await storage.ensureRoot();
      final profile = const StyleTrainer().train(_syntheticProjects(), now: _t);
      final writer = StyleProfileStore(storage);
      await writer.save(profile);
      expect(storage.styleProfileFile.existsSync(), isTrue);

      final loaded = await StyleProfileStore(storage).load();
      expect(loaded, isNotNull);
      expect(jsonEncode(loaded!.toJson()), jsonEncode(profile.toJson()));
      expect(loaded.name, 'أسلوبي');
      expect(loaded.version, 1);
      expect(loaded.id, 'local_style_v1-أسلوبي');
      expect(loaded.hasEnoughData, isTrue);

      final pNew = _project(
        'pnew',
        'جديد',
        [
          _media('n1', 'n1.mp4', MediaType.video, 9000),
          _media('n2', 'n2.mp4', MediaType.video, 7000),
        ],
        const [],
      );
      final plan = await const StyleDirector().buildPlan(project: pNew, profile: loaded);
      expect(plan.source, StylePlanSource.profile);
      expect(plan.items.map((i) => i.id).toList(), ['cuts', 'transitions', 'subtitles', 'audio']);

      final history = TimelineHistory(pNew);
      history.execute(const StyleDirector().buildApplyCommand(plan, plan.items.map((i) => i.id).toSet()));
      final applied = history.project;

      final styleTrack = applied.tracks.firstWhere((t) => t.id == 'track_style');
      expect(styleTrack.type, TrackType.video);
      expect(styleTrack.clips.length, 2);
      // Target shot = mean shot 4250 ms; head pad = 183 ms; tail pad limited to a quarter of the media.
      expect(styleTrack.clips[0].timelineStartMs, 0);
      expect(styleTrack.clips[0].startInSourceMs, 183);
      expect(styleTrack.clips[0].durationMs, 4250);
      expect(styleTrack.clips[1].timelineStartMs, 4250);
      expect(styleTrack.clips[1].durationMs, 4250);
      expect(styleTrack.transitions.length, 1);
      expect(styleTrack.transitions.first.transitionType, 'crossDissolve');
      expect(styleTrack.transitions.first.durationMs, 400);

      final subStyle = applied.extensions.subtitleStyles[kDefaultSubtitleStyleId]!;
      expect(subStyle.fontSize, closeTo(30, 1e-6));
      expect(subStyle.position, SubtitlePosition.bottom);
      expect(subStyle.maxLines, 2);
      expect(subStyle.karaoke, isTrue);

      final audio = applied.extensions.audio;
      expect(audio.normalize, isTrue);
      expect(audio.targetLufs, closeTo(-15, 1e-6));
      expect(audio.ducking, isTrue);
      expect(audio.duckingAmountDb, closeTo(-12, 1e-6));

      // Undo and redo restore the exact states.
      history.undo();
      expect(history.project.tracks, isEmpty);
      expect(history.project.extensions.audio.normalize, isFalse);
      history.redo();
      expect(history.project.tracks.first.id, 'track_style');
      expect(history.project.extensions.audio.targetLufs, closeTo(-15, 1e-6));

      // Skipping the cut list also skips the transitions item (it needs clips).
      final partial = const StyleDirector().buildApplyCommand(plan, {'transitions', 'subtitles'});
      final history2 = TimelineHistory(pNew);
      history2.execute(partial);
      expect(history2.project.tracks.where((t) => t.id == 'track_style'), isEmpty);
      expect(history2.project.extensions.subtitleStyles[kDefaultSubtitleStyleId]!.fontSize, closeTo(30, 1e-6));

      print('MEASURED style round-trip: saved=${storage.styleProfileFile.lengthSync()} bytes '
          'loadedId=${loaded.id} planItems=${plan.items.length} clips=2 start0=0/4250 inPoint=183 '
          'duration=4250+4250 transition=crossDissolve/400 subFont=30 subKaraoke=true '
          'audioTarget=-15.0 ducking=true duckDb=-12.0 undoRestored=${true}');
    });

    test('missing or too-small profile falls back to the rule-based director and says so', () async {
      final pNew = _project(
        'pnew2',
        'جديد',
        [
          _media('n1', 'n1.mp4', MediaType.video, 6000),
          _media('n2', 'n2.mp4', MediaType.video, 8000),
        ],
        const [],
      );
      final noProfile = await const StyleDirector().buildPlan(project: pNew, profile: null);
      expect(noProfile.source, StylePlanSource.ruleBased);
      expect(noProfile.summaryAr.contains('المخرج القاعدي'), isTrue);
      expect(noProfile.items.length, 2);

      final empty = const StyleTrainer().train(const [], now: _t);
      expect(empty.hasEnoughData, isFalse);
      final tooSmall = await const StyleDirector().buildPlan(project: pNew, profile: empty);
      expect(tooSmall.source, StylePlanSource.ruleBased);

      final history = TimelineHistory(pNew);
      history.execute(
        const StyleDirector().buildApplyCommand(noProfile, {noProfile.items.first.id}),
      );
      expect(history.project.tracks.single.clips.length, 1);
      final clip = history.project.tracks.single.clips.single;
      // Rule-based director trims 5% of the 6000 ms media.
      expect(clip.startInSourceMs, 300);
      expect(clip.durationMs, 5400);
      history.undo();
      expect(history.project.tracks, isEmpty);
      print('MEASURED style fallback: noProfile=${noProfile.source.name} items=${noProfile.items.length} '
          'emptyProfileHasEnough=${empty.hasEnoughData} firstClipIn=300 duration=5400 undo ok');
    });
  });

  group('Phase 13 deletion', () {
    test('deleting removes every profile file and the settings key', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settingsStore = SharedPreferencesSettingsStore(prefs);
      final controller = SettingsController(store: settingsStore, initial: AppSettings.defaults);
      final storage = StorageManager(baseDirectory: Directory(p.join(tempDir.path, 'data')));
      await storage.ensureRoot();
      final profile = const StyleTrainer().train(_syntheticProjects(), now: _t);
      final store = StyleProfileStore(storage);

      await store.save(profile);
      await controller.setStyleProfile(profile.id);

      // Before delete: file, settings key and controller all point at the profile.
      expect(await store.listFiles(), isNotEmpty);
      expect(prefs.getString(SharedPreferencesSettingsStore.styleProfileKey), profile.id);
      expect((await settingsStore.load()).styleProfileId, profile.id);
      expect(controller.settings.styleProfileId, profile.id);
      expect(await store.load(), isNotNull);

      final beforeFiles = await store.listFiles();
      // Delete exactly as the screen does.
      await store.delete();
      await controller.setStyleProfile(null);

      // Nothing may survive: no file, no folder, no settings key, no controller value.
      expect(await store.listFiles(), isEmpty);
      expect(await storage.styleProfileFile.exists(), isFalse);
      expect(await storage.styleDirectory.exists(), isFalse);
      expect(prefs.containsKey(SharedPreferencesSettingsStore.styleProfileKey), isFalse);
      expect((await settingsStore.load()).styleProfileId, isNull);
      expect(controller.settings.styleProfileId, isNull);
      expect(await StyleProfileStore(storage).load(), isNull);

      print('MEASURED style delete: before files=${beforeFiles.length} (${beforeFiles.map((f) => p.basename(f)).join(",")}) key=${profile.id} | '
          'after files=0 fileExists=${storage.styleProfileFile.existsSync()} '
          'dirExists=${storage.styleDirectory.existsSync()} '
          'prefsKeyPresent=${prefs.containsKey(SharedPreferencesSettingsStore.styleProfileKey)} '
          'controllerId=${controller.settings.styleProfileId} loadIsNull=${await StyleProfileStore(storage).load() == null}');
    });
  });

  group('Phase 13 apply and export', () {
    test('applied plan exports a real file with ffprobe, codec and clean decode', () async {
      if (!_hasFfmpeg) {
        fail('FFmpeg is required for the Phase 13 export test: $_ffmpeg not found.');
      }
      final media = p.join(tempDir.path, 'source.mp4');
      final gen = await Process.run(_ffmpeg, [
        '-y', '-hide_banner', '-loglevel', 'error',
        '-f', 'lavfi', '-i', 'testsrc2=s=320x180:r=25:d=9',
        '-f', 'lavfi', '-i', 'sine=frequency=440:duration=9',
        '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '20', '-pix_fmt', 'yuv420p',
        '-c:a', 'aac', '-shortest', media,
      ]);
      expect(gen.exitCode, 0, reason: '${gen.stderr}');

      final profile = const StyleTrainer().train(_syntheticProjects(), now: _t);
      final project = _project(
        'pexp',
        'تصدير',
        [_media('me', 'source.mp4', MediaType.video, 9000, originalPath: media)],
        const [],
      );
      final plan = await const StyleDirector().buildPlan(project: project, profile: profile);
      final history = TimelineHistory(project);
      history.execute(const StyleDirector().buildApplyCommand(plan, plan.items.map((i) => i.id).toSet()));
      final applied = history.project;

      final scratch = Directory(p.join(tempDir.path, 'scratch'))..createSync(recursive: true);
      final exports = Directory(p.join(tempDir.path, 'exports'))..createSync(recursive: true);
      final runner = ProcessFfmpegRunner(ffmpegExecutable: _ffmpeg, ffprobeExecutable: _ffprobe);
      final engine = FfmpegExportEngine(
        runner: runner,
        scratchDirectory: scratch,
        exportDirectory: exports,
        pathFor: (projectId, m) => m.originalPath!,
      );
      final out = p.join(tempDir.path, 'style_export.mp4');
      const settings = ExportSettings(
        container: ExportContainer.mp4,
        videoCodec: VideoCodec.h264,
        audioCodec: AudioCodec.aac,
        quality: ExportQuality.draft,
        width: 320,
        height: 180,
        fps: 25,
        includeAudio: true,
      );
      final job = await engine.start(ExportRequest(project: applied, settings: settings, outputPath: out));
      final result = await engine.result(job.id);
      expect(File(out).existsSync(), isTrue);
      expect(result.sizeBytes, greaterThan(1000));

      final probe = jsonDecode(await _probeJson(out)) as Map<String, dynamic>;
      final stream = (probe['streams'] as List).first as Map<String, dynamic>;
      final durationSec = double.parse('${(probe['format'] as Map)['duration']}');
      final durationMs = (durationSec * 1000).round();
      final codec = '${stream['codec_name']}';
      final width = stream['width'] as int;
      final height = stream['height'] as int;

      final decode = await Process.run(_ffmpeg, ['-v', 'error', '-i', out, '-f', 'null', '-']);
      expect(decode.exitCode, 0);
      expect(decode.stderr.toString().trim(), isEmpty);

      // Plan: one clip 4250 ms trimmed from 9000 ms -> 4250 ms (tail pad limited to a
      // quarter of the media: 9000 - 2250 - 183 = 6567 available, target 4250 taken).
      expect(codec, 'h264');
      expect(width, 320);
      expect(height, 180);
      expect(durationMs, closeTo(4250, 450));
      expect(durationMs, greaterThan(3000));

      print('MEASURED style export: codec=$codec width=$width height=$height durationMs=$durationMs '
          'sizeBytes=${result.sizeBytes} appliedClips=${applied.tracks.first.clips.length} '
          'transitions=${applied.tracks.first.transitions.length} '
          'decodeExit=${decode.exitCode} stderrEmpty=${decode.stderr.toString().trim().isEmpty}');
      await engine.dispose();
    });
  });
}
