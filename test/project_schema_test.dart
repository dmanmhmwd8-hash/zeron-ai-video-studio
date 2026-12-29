import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/json_utils.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_codec.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_extensions.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_settings.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_validation.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';

final DateTime _created = DateTime.utc(2026, 1, 10, 9, 30);
final DateTime _updated = DateTime.utc(2026, 1, 11, 12, 0);
final String _hexChecksum = 'a' * 64;

/// A project that uses every part of the schema at least once.
Project buildRichProject() {
  final mediaVideo = MediaSource(
    id: 'm_video',
    name: 'clip 01.mp4',
    type: MediaType.video,
    storageMode: MediaStorageMode.copy,
    relativePath: 'media/m_video.mp4',
    originalPath: '/storage/emulated/0/DCIM/clip 01.mp4',
    sizeBytes: 5242880,
    durationMs: 12000,
    width: 1920,
    height: 1080,
    fps: 29.97,
    hasAudio: true,
    checksum: _hexChecksum,
    thumbnailPath: 'thumbnails/m_video.jpg',
    codec: 'avc1',
    importedAt: DateTime.utc(2026, 1, 10, 9, 40),
    extra: const {
      'camera': 'phone',
      'tags': ['intro', 'outdoor'],
    },
  );
  final mediaImage = MediaSource(
    id: 'm_image',
    name: 'logo.png',
    type: MediaType.image,
    storageMode: MediaStorageMode.reference,
    originalPath: '/storage/emulated/0/Pictures/logo.png',
    sizeBytes: 2048,
    width: 512,
    height: 512,
    hasAudio: false,
    thumbnailPath: 'thumbnails/m_image.jpg',
    codec: 'png',
    importedAt: DateTime.utc(2026, 1, 10, 9, 41),
  );
  final mediaAudio = MediaSource(
    id: 'm_audio',
    name: 'music.mp3',
    type: MediaType.audio,
    storageMode: MediaStorageMode.copy,
    relativePath: 'media/m_audio.mp3',
    sizeBytes: 1048576,
    durationMs: 180000,
    hasAudio: true,
    codec: 'mp3',
    importedAt: DateTime.utc(2026, 1, 10, 9, 42),
  );

  final videoTrack = TimelineTrack(
    id: 't_video',
    type: TrackType.video,
    name: 'Main video',
    volume: 0.8,
    height: 96,
    clips: [
      TimelineClip(
        id: 'c_intro',
        sourceRef: 'm_video',
        label: 'Intro',
        startInSourceMs: 500,
        timelineStartMs: 0,
        durationMs: 4000,
        speed: 1.5,
        volume: 0.9,
        opacity: 0.95,
        transform: const ClipTransform(
          positionX: 0.1,
          positionY: -0.2,
          scaleX: 0.8,
          scaleY: 0.8,
          rotationDeg: 5,
          anchorX: 0.4,
          anchorY: 0.6,
          crop: ClipCrop(left: 0.05, top: 0.1, right: 0.05, bottom: 0),
        ),
        keyframes: const [
          Keyframe(
            id: 'k1',
            timeMs: 0,
            property: 'opacity',
            value: 0,
            interpolation: KeyframeInterpolation.easeInOut,
          ),
          Keyframe(
            id: 'k2',
            timeMs: 500,
            property: 'opacity',
            value: 1,
            interpolation: KeyframeInterpolation.bezier,
            bezier: [0.42, 0, 0.58, 1],
          ),
        ],
        effects: const [
          EffectInstance(
            id: 'e_blur',
            effectType: 'gaussianBlur',
            params: {'radius': 8, 'quality': 'high'},
          ),
        ],
        color: const ColorAdjustments(
          exposure: 0.3,
          contrast: 0.1,
          saturation: 0.2,
          temperature: -0.1,
          tint: 0.05,
          highlights: -0.2,
          shadows: 0.15,
          vibrance: 0.1,
          fade: 0.05,
          vignette: 0.2,
          sharpen: 0.3,
          lutId: 'cinematic_01',
          lutStrength: 0.7,
        ),
        extensions: const {
          'stabilization': {'enabled': true, 'strength': 0.5},
        },
      ),
      TimelineClip(
        id: 'c_main',
        sourceRef: 'm_video',
        startInSourceMs: 6000,
        timelineStartMs: 2667,
        durationMs: 3000,
        speed: 0.5,
      ),
    ],
    effects: const [
      EffectInstance(id: 'e_track', effectType: 'vignette', startMs: 0, endMs: 5000),
    ],
    transitions: const [
      TransitionInstance(
        id: 'tr_1',
        transitionType: 'crossDissolve',
        fromClipId: 'c_intro',
        toClipId: 'c_main',
        durationMs: 500,
      ),
    ],
    keyframes: const [
      Keyframe(id: 'tk1', timeMs: 0, property: 'volume', value: 1),
    ],
    extensions: const {'role': 'primary'},
  );

  final audioTrack = TimelineTrack(
    id: 't_audio',
    type: TrackType.audio,
    name: 'Music',
    muted: false,
    solo: true,
    volume: 0.6,
    clips: const [
      TimelineClip(
        id: 'c_music',
        sourceRef: 'm_audio',
        timelineStartMs: 0,
        durationMs: 180000,
        volume: 0.7,
      ),
    ],
  );

  final textTrack = TimelineTrack(
    id: 't_text',
    type: TrackType.text,
    name: 'Titles',
    clips: const [
      TimelineClip(
        id: 'c_title',
        timelineStartMs: 0,
        durationMs: 2500,
        label: 'Your Vision. AI Production.',
        textStyle: TextStyleSpec(
          fontSize: 48,
          fontWeight: 700,
          color: '#FFFFFFFF',
          backgroundColor: '#99000000',
          alignment: TextAlignment.center,
          lineHeight: 1.1,
          letterSpacing: 1.5,
          uppercase: true,
          strokeColor: '#FF8B5CF6',
          strokeWidth: 2,
        ),
      ),
    ],
  );

  final subtitleTrack = TimelineTrack(
    id: 't_subtitle',
    type: TrackType.subtitle,
    name: 'Subtitles',
    locked: true,
    clips: const [
      TimelineClip(
        id: 'c_sub',
        timelineStartMs: 1000,
        durationMs: 3000,
        label: 'مرحبًا بكم',
        subtitleStyle: SubtitleStyleSpec(
          fontSize: 26,
          position: SubtitlePosition.bottom,
          marginVertical: 0.1,
          maxLines: 3,
          italic: true,
        ),
        extensions: {'text': 'مرحبًا بكم', 'styleId': 'default'},
      ),
    ],
  );

  final overlayTrack = TimelineTrack(
    id: 't_overlay',
    type: TrackType.overlay,
    name: 'Overlay',
    enabled: false,
    clips: const [
      TimelineClip(
        id: 'c_overlay',
        sourceRef: 'm_image',
        timelineStartMs: 1000,
        durationMs: 2000,
        extensions: {'animation': 'slideIn'},
      ),
    ],
  );

  final effectTrack = TimelineTrack(
    id: 't_effect',
    type: TrackType.effect,
    name: 'Adjustments',
    clips: const [
      TimelineClip(
        id: 'c_fx',
        timelineStartMs: 0,
        durationMs: 8000,
        effects: [EffectInstance(id: 'e_fx', effectType: 'filmGrain', params: {'strength': 0.3})],
      ),
    ],
  );

  final pipTrack = TimelineTrack(
    id: 't_pip',
    type: TrackType.pictureInPicture,
    name: 'Picture in picture',
    clips: const [
      TimelineClip(
        id: 'c_pip',
        sourceRef: 'm_video',
        timelineStartMs: 2000,
        durationMs: 4000,
        transform: ClipTransform(scaleX: 0.3, scaleY: 0.3, positionX: 0.6, positionY: -0.6),
      ),
    ],
  );

  final imageTrack = TimelineTrack(
    id: 't_image',
    type: TrackType.image,
    name: 'Stills',
    clips: const [
      TimelineClip(
        id: 'c_still',
        sourceRef: 'm_image',
        timelineStartMs: 5000,
        durationMs: 2000,
      ),
    ],
  );

  return Project(
    id: 'p_rich',
    name: 'مشروع تجريبي / Rich Project',
    createdAt: _created,
    updatedAt: _updated,
    lastOpenedAt: _updated,
    settings: const ProjectSettings(
      aspectRatio: AspectRatioSpec.portrait9x16,
      fps: 30,
      resolution: ResolutionSpec(preset: ResolutionPreset.p1080, width: 1080, height: 1920),
    ),
    exportSettings: const ExportSettings(
      container: ExportContainer.mov,
      videoCodec: VideoCodec.hevc,
      audioCodec: AudioCodec.pcmS16le,
      quality: ExportQuality.maximum,
      width: 1080,
      height: 1920,
      fps: 30,
      videoBitrateKbps: 24000,
      audioBitrateKbps: 320,
      audioSampleRate: 48000,
      audioChannels: 2,
      includeAudio: true,
      fileName: 'rich_export.mov',
    ),
    mediaSources: [mediaVideo, mediaImage, mediaAudio],
    tracks: [videoTrack, imageTrack, audioTrack, textTrack, subtitleTrack, overlayTrack, effectTrack, pipTrack],
    extensions: const ProjectExtensions(
      effects: [EffectInstance(id: 'pe_1', effectType: 'colorVibrance')],
      transitions: [
        TransitionInstance(
          id: 'ptr_1',
          transitionType: 'fadeThroughBlack',
          fromClipId: 'any_a',
          toClipId: 'any_b',
          durationMs: 400,
        ),
      ],
      keyframes: [Keyframe(id: 'pk_1', timeMs: 100, property: 'masterVolume', value: 0.9)],
      color: ProjectColorSettings(
        master: ColorAdjustments(saturation: 0.1, vignette: 0.15),
        workingColorSpace: 'rec.709',
        custom: {'toneMapping': 'none'},
      ),
      audio: ProjectAudioSettings(
        masterVolume: 0.9,
        sampleRate: 48000,
        channels: 2,
        normalize: true,
        targetLufs: -14,
        ducking: true,
        duckingAmountDb: -10,
        noiseReduction: false,
        custom: {'limiter': true},
      ),
      textStyles: {
        'title': TextStyleSpec(fontSize: 48, uppercase: true),
        'lowerThird': TextStyleSpec(fontSize: 24, alignment: TextAlignment.start, strokeWidth: 1),
      },
      subtitleStyles: {
        'default': SubtitleStyleSpec(),
        'bold': SubtitleStyleSpec(fontWeight: 700, fontSize: 30),
      },
      custom: {
        'aiDirector': {
          'lastPlanId': 'plan_42',
          'preferences': ['fast cuts', 'warm colors'],
        },
      },
    ),
  );
}

void main() {
  group('Aspect ratio and resolution', () {
    test('presets map to the expected ratio units', () {
      expect(AspectRatioSpec.fromPreset(AspectRatioPreset.portrait9x16).label, '9:16');
      expect(AspectRatioSpec.fromPreset(AspectRatioPreset.landscape16x9).label, '16:9');
      expect(AspectRatioSpec.fromPreset(AspectRatioPreset.square1x1).label, '1:1');
      expect(AspectRatioSpec.fromPreset(AspectRatioPreset.portrait4x5).label, '4:5');
      expect(AspectRatioSpec.fromPreset(AspectRatioPreset.cinema21x9).label, '21:9');
      expect(() => AspectRatioSpec.fromPreset(AspectRatioPreset.custom), throwsArgumentError);
      expect(const AspectRatioSpec(width: 7, height: 5).preset, AspectRatioPreset.custom);
      expect(const AspectRatioSpec(width: 9, height: 16).preset, AspectRatioPreset.portrait9x16);
    });

    test('resolution follows the aspect ratio with even pixel sizes', () {
      ResolutionSpec compute(AspectRatioPreset preset, ResolutionPreset resolution) {
        return ResolutionSpec.forRatio(AspectRatioSpec.fromPreset(preset), resolution);
      }

      final vertical1080 = compute(AspectRatioPreset.portrait9x16, ResolutionPreset.p1080);
      expect((vertical1080.width, vertical1080.height), (1080, 1920));
      expect(vertical1080.label, '1080p');

      final wide4k = compute(AspectRatioPreset.landscape16x9, ResolutionPreset.p4k);
      expect((wide4k.width, wide4k.height), (3840, 2160));

      final square480 = compute(AspectRatioPreset.square1x1, ResolutionPreset.p480);
      expect((square480.width, square480.height), (480, 480));

      final feed1080 = compute(AspectRatioPreset.portrait4x5, ResolutionPreset.p1080);
      expect((feed1080.width, feed1080.height), (1080, 1350));

      final cinema720 = compute(AspectRatioPreset.cinema21x9, ResolutionPreset.p720);
      expect((cinema720.width, cinema720.height), (1680, 720));

      final custom = ResolutionSpec.forRatio(
        const AspectRatioSpec(width: 7, height: 5),
        ResolutionPreset.p720,
      );
      expect((custom.width, custom.height), (1008, 720));
      expect(custom.preset, ResolutionPreset.p720);
      expect(custom.width.isEven && custom.height.isEven, isTrue);
    });

    test('odd ratios still produce even sizes', () {
      final spec = ResolutionSpec.forRatio(
        const AspectRatioSpec(width: 5, height: 7),
        ResolutionPreset.p480,
      );
      expect(spec.width, 480);
      expect(spec.height.isEven, isTrue);
      expect((spec.height - (480 * 7 / 5)).abs() <= 1, isTrue);
    });

    test('resolution rejects a custom preset and invalid ratios', () {
      expect(
        () => ResolutionSpec.forRatio(AspectRatioSpec.square1x1, ResolutionPreset.custom),
        throwsArgumentError,
      );
      expect(
        () => ResolutionSpec.forRatio(const AspectRatioSpec(width: 0, height: 5), ResolutionPreset.p480),
        throwsArgumentError,
      );
    });
  });

  group('Project draft defaults', () {
    test('fromDraft derives resolution, export settings and empty collections', () {
      final project = Project.fromDraft(
        id: 'p_new',
        draft: const ProjectDraft(
          name: '  حملة الصيف  ',
          aspectRatio: AspectRatioSpec.portrait9x16,
          fps: 25,
          resolutionPreset: ResolutionPreset.p720,
        ),
        now: _created,
      );

      expect(project.name, 'حملة الصيف');
      expect(project.settings.resolution.width, 720);
      expect(project.settings.resolution.height, 1280);
      expect(project.settings.fps, 25);
      expect(project.exportSettings.width, 720);
      expect(project.exportSettings.height, 1280);
      expect(project.exportSettings.fps, 25);
      expect(project.exportSettings.container, ExportContainer.mp4);
      expect(project.exportSettings.videoCodec, VideoCodec.h264);
      expect(project.exportSettings.audioCodec, AudioCodec.aac);
      expect(project.exportSettings.audioBitrateKbps, 192);
      expect(project.mediaSources, isEmpty);
      expect(project.tracks, isEmpty);
      expect(project.durationMs, 0);
      expect(validateProject(project), isEmpty);
    });
  });

  group('JSON round trip', () {
    final codec = ProjectCodec();

    test('rich project survives encode -> decode -> encode unchanged', () {
      final project = buildRichProject();
      expect(validateProject(project), isEmpty);

      final encoded = codec.encode(project);
      final firstMap = jsonDecode(encoded) as Map<String, dynamic>;
      expect(firstMap['schemaVersion'], ProjectCodec.currentSchemaVersion);

      final decoded = codec.decode(encoded);
      final reEncoded = codec.encode(decoded);
      expect(reEncoded, encoded, reason: 'Encoding must be stable');

      // Spot-check values that travel through every nested model.
      expect(decoded.id, 'p_rich');
      expect(decoded.name, 'مشروع تجريبي / Rich Project');
      expect(decoded.createdAt, _created);
      expect(decoded.updatedAt, _updated);
      expect(decoded.lastOpenedAt, _updated);
      expect(decoded.settings.fps, 30);
      expect(decoded.settings.aspectRatio, AspectRatioSpec.portrait9x16);
      expect(decoded.settings.resolution.width, 1080);
      expect(decoded.exportSettings.container, ExportContainer.mov);
      expect(decoded.exportSettings.videoCodec, VideoCodec.hevc);
      expect(decoded.exportSettings.audioCodec, AudioCodec.pcmS16le);
      expect(decoded.exportSettings.quality, ExportQuality.maximum);
      expect(decoded.exportSettings.videoBitrateKbps, 24000);
      expect(decoded.exportSettings.fileName, 'rich_export.mov');

      expect(decoded.mediaSources, hasLength(3));
      final video = decoded.mediaById('m_video')!;
      expect(video.type, MediaType.video);
      expect(video.storageMode, MediaStorageMode.copy);
      expect(video.relativePath, 'media/m_video.mp4');
      expect(video.originalPath, '/storage/emulated/0/DCIM/clip 01.mp4');
      expect(video.sizeBytes, 5242880);
      expect(video.durationMs, 12000);
      expect(video.width, 1920);
      expect(video.height, 1080);
      expect(video.fps, 29.97);
      expect(video.hasAudio, isTrue);
      expect(video.checksum, _hexChecksum);
      expect(video.thumbnailPath, 'thumbnails/m_video.jpg');
      expect(video.codec, 'avc1');
      expect(video.extra, {
        'camera': 'phone',
        'tags': ['intro', 'outdoor'],
      });
      final image = decoded.mediaById('m_image')!;
      expect(image.storageMode, MediaStorageMode.reference);
      expect(image.relativePath, '');
      expect(image.originalPath, '/storage/emulated/0/Pictures/logo.png');
      expect(image.hasThumbnail, isTrue);

      expect(decoded.tracks, hasLength(8));
      expect(decoded.tracks.map((t) => t.type).toSet(), TrackType.values.toSet());

      final videoTrack = decoded.tracks.first;
      expect(videoTrack.type, TrackType.video);
      expect(videoTrack.volume, 0.8);
      expect(videoTrack.height, 96);
      expect(videoTrack.clips, hasLength(2));
      expect(videoTrack.transitions.single.transitionType, 'crossDissolve');
      expect(videoTrack.transitions.single.durationMs, 500);
      expect(videoTrack.effects.single.effectType, 'vignette');
      expect(videoTrack.keyframes.single.property, 'volume');
      expect(videoTrack.extensions, {'role': 'primary'});

      final intro = videoTrack.clips.first;
      expect(intro.sourceRef, 'm_video');
      expect(intro.label, 'Intro');
      expect(intro.startInSourceMs, 500);
      expect(intro.timelineStartMs, 0);
      expect(intro.durationMs, 4000);
      expect(intro.speed, 1.5);
      expect(intro.volume, 0.9);
      expect(intro.opacity, 0.95);
      expect(intro.enabled, isTrue);
      expect(intro.timelineDurationMs, 2667);
      expect(intro.transform.positionX, 0.1);
      expect(intro.transform.positionY, -0.2);
      expect(intro.transform.scaleX, 0.8);
      expect(intro.transform.rotationDeg, 5);
      expect(intro.transform.anchorX, 0.4);
      expect(intro.transform.crop.left, 0.05);
      expect(intro.transform.crop.bottom, 0);
      expect(intro.keyframes, hasLength(2));
      expect(intro.keyframes.last.interpolation, KeyframeInterpolation.bezier);
      expect(intro.keyframes.last.bezier, [0.42, 0, 0.58, 1]);
      expect(intro.effects.single.effectType, 'gaussianBlur');
      expect(intro.effects.single.params, {'radius': 8, 'quality': 'high'});
      expect(intro.color!.exposure, 0.3);
      expect(intro.color!.lutId, 'cinematic_01');
      expect(intro.color!.lutStrength, 0.7);
      expect(intro.extensions, {
        'stabilization': {'enabled': true, 'strength': 0.5},
      });

      final title = decoded.tracks[3].clips.single;
      expect(title.sourceRef, isNull);
      expect(title.textStyle!.fontSize, 48);
      expect(title.textStyle!.uppercase, isTrue);
      expect(title.textStyle!.alignment, TextAlignment.center);
      expect(title.textStyle!.strokeColor, '#FF8B5CF6');

      final subtitle = decoded.tracks[4].clips.single;
      expect(subtitle.label, 'مرحبًا بكم');
      expect(subtitle.subtitleStyle!.maxLines, 3);
      expect(subtitle.subtitleStyle!.position, SubtitlePosition.bottom);
      expect(subtitle.extensions['styleId'], 'default');
      expect(decoded.tracks[4].locked, isTrue);

      final pip = decoded.tracks[7].clips.single;
      expect(pip.transform.scaleX, 0.3);
      expect(decoded.tracks[5].enabled, isFalse);
      expect(decoded.tracks[2].solo, isTrue);

      final ext = decoded.extensions;
      expect(ext.effects.single.effectType, 'colorVibrance');
      expect(ext.transitions.single.transitionType, 'fadeThroughBlack');
      expect(ext.keyframes.single.value, 0.9);
      expect(ext.color.master.saturation, 0.1);
      expect(ext.color.master.vignette, 0.15);
      expect(ext.color.custom, {'toneMapping': 'none'});
      expect(ext.audio.masterVolume, 0.9);
      expect(ext.audio.normalize, isTrue);
      expect(ext.audio.ducking, isTrue);
      expect(ext.audio.custom, {'limiter': true});
      expect(ext.textStyles.keys, containsAll(['title', 'lowerThird']));
      expect(ext.textStyles['lowerThird']!.alignment, TextAlignment.start);
      expect(ext.subtitleStyles['bold']!.fontWeight, 700);
      expect(ext.custom, {
        'aiDirector': {
          'lastPlanId': 'plan_42',
          'preferences': ['fast cuts', 'warm colors'],
        },
      });
    });

    test('project duration is the end of the last clip on any track', () {
      final project = buildRichProject();
      // Music clip: 0 + 180000 ms. PIP clip: 2000 + 4000. Intro: 0 + 2667.
      expect(project.durationMs, 180000);
    });

    test('encode adds null fields for optional values', () {
      final project = Project.fromDraft(
        id: 'p_min',
        draft: const ProjectDraft(
          name: 'Minimal',
          aspectRatio: AspectRatioSpec.square1x1,
          fps: 24,
          resolutionPreset: ResolutionPreset.p480,
        ),
        now: _created,
      );
      final map = jsonDecode(codec.encode(project)) as Map<String, dynamic>;
      expect(map['schemaVersion'], 1);
      expect(map.keys, containsAll(['id', 'name', 'createdAt', 'updatedAt', 'settings', 'exportSettings', 'mediaSources', 'tracks', 'extensions']));
      expect(map['lastOpenedAt'], isNull);
      expect(map['tracks'], isEmpty);
      expect(codec.decode(codec.encode(project)).toJson(), project.toJson());
    });
  });

  group('Schema migrations', () {
    test('older files run through the registered migration chain', () {
      final codec = ProjectCodec(migrations: [_AddVideoTrackMigration()]);
      final legacy = <String, dynamic>{
        'schemaVersion': 0,
        'id': 'p_legacy',
        'name': 'Legacy project',
        'createdAt': _created.toIso8601String(),
        'updatedAt': _created.toIso8601String(),
        'settings': {
          'aspectRatio': {'width': 16, 'height': 9},
          'fps': 24,
          'resolution': {'preset': '720p', 'width': 1280, 'height': 720},
        },
      };

      final project = codec.decodeMap(legacy);
      expect(project.id, 'p_legacy');
      expect(project.exportSettings.width, 1280);
      expect(project.exportSettings.fps, 24);
      expect(project.mediaSources, isEmpty);
      expect(project.tracks, hasLength(1));
      expect(project.tracks.single.type, TrackType.video);
      expect(project.extensions.keyframes, isEmpty);

      final upgraded = codec.migrateToCurrent(legacy);
      expect(upgraded['schemaVersion'], ProjectCodec.currentSchemaVersion);
      // The input map is never modified.
      expect(legacy['schemaVersion'], 0);
    });

    test('a missing migration step is reported', () {
      final codec = ProjectCodec(migrations: const []);
      final legacy = <String, dynamic>{'schemaVersion': 0, 'id': 'p_old'};
      expect(
        () => codec.migrateToCurrent(legacy),
        throwsA(isA<ProjectFormatException>().having((e) => e.message, 'message', contains('No migration'))),
      );
    });

    test('files from a newer app version are rejected', () {
      final codec = ProjectCodec();
      expect(
        () => codec.migrateToCurrent({'schemaVersion': ProjectCodec.currentSchemaVersion + 1}),
        throwsA(isA<ProjectSchemaVersionException>()),
      );
    });

    test('missing or non-integer schema version is a format error', () {
      final codec = ProjectCodec();
      expect(() => codec.migrateToCurrent({'id': 'p'}), throwsA(isA<ProjectFormatException>()));
      expect(() => codec.migrateToCurrent({'schemaVersion': '1'}), throwsA(isA<ProjectFormatException>()));
      expect(() => codec.migrateToCurrent({'schemaVersion': -1}), throwsA(isA<ProjectFormatException>()));
    });
  });

  group('Strict decoding', () {
    final codec = ProjectCodec();
    late Map<String, dynamic> base;

    setUp(() {
      base = jsonDecode(codec.encode(buildRichProject())) as Map<String, dynamic>;
    });

    test('invalid JSON text throws a format error', () {
      expect(() => codec.decode('{not json'), throwsA(isA<ProjectFormatException>()));
      expect(() => codec.decode('[]'), throwsA(isA<ProjectFormatException>()));
    });

    test('missing required object reports its path', () {
      base.remove('settings');
      expect(
        () => codec.decodeMap(base),
        throwsA(
          isA<ProjectFormatException>()
              .having((e) => e.path, 'path', 'project.settings')
              .having((e) => e.message, 'message', contains('Missing object')),
        ),
      );
    });

    test('wrong value types are rejected with a path', () {
      base['settings']['fps'] = 'thirty';
      expect(
        () => codec.decodeMap(base),
        throwsA(
          isA<ProjectFormatException>().having((e) => e.path, 'path', 'project.settings.fps'),
        ),
      );
    });

    test('unknown enum values are rejected', () {
      base['tracks'][0]['type'] = 'hologram';
      expect(
        () => codec.decodeMap(base),
        throwsA(
          isA<ProjectFormatException>().having((e) => e.path, 'path', 'project.tracks[0].type'),
        ),
      );
    });

    test('broken clip entries report their index', () {
      base['tracks'][0]['clips'][1]['durationMs'] = null;
      expect(
        () => codec.decodeMap(base),
        throwsA(
          isA<ProjectFormatException>()
              .having((e) => e.path, 'path', 'project.tracks[0].clips[1].durationMs'),
        ),
      );
    });

    test('optional blocks fall back to defaults when absent', () {
      final minimal = <String, dynamic>{
        'schemaVersion': 1,
        'id': 'p_min',
        'name': 'Minimal',
        'createdAt': _created.toIso8601String(),
        'updatedAt': _created.toIso8601String(),
        'settings': base['settings'],
      };
      final project = codec.decodeMap(minimal);
      expect(project.exportSettings.width, 1080);
      expect(project.exportSettings.fps, 30);
      expect(project.mediaSources, isEmpty);
      expect(project.tracks, isEmpty);
      expect(project.extensions.audio.sampleRate, 48000);
      expect(project.extensions.color.master.isNeutral, isTrue);
    });
  });

  group('Validation', () {
    late Project valid;

    setUp(() {
      valid = buildRichProject();
    });

    List<String> pathsOf(Project project) =>
        validateProject(project).map((issue) => issue.path).toList();

    test('the rich project is valid', () {
      expect(validateProject(valid), isEmpty);
    });

    test('identity and settings rules', () {
      expect(pathsOf(valid.copyWith(name: '   ')), contains('name'));
      expect(pathsOf(valid.copyWith(name: 'x' * (Project.maxNameLength + 1))), contains('name'));
      expect(
        pathsOf(Project.fromJson({...valid.toJson(), 'id': '../escape'})),
        contains('id'),
      );

      final badFps = Project.fromJson({
        ...valid.toJson(),
        'settings': {
          ...valid.settings.toJson(),
          'fps': 500,
        },
      });
      expect(pathsOf(badFps), contains('settings.fps'));

      final mismatchedResolution = Project.fromJson({
        ...valid.toJson(),
        'settings': {
          ...valid.settings.toJson(),
          'resolution': {'preset': '1080p', 'width': 1080, 'height': 1080},
        },
      });
      expect(pathsOf(mismatchedResolution), contains('settings.resolution'));

      final oddResolution = Project.fromJson({
        ...valid.toJson(),
        'settings': {
          ...valid.settings.toJson(),
          'resolution': {'preset': 'custom', 'width': 1081, 'height': 1921},
        },
      });
      expect(pathsOf(oddResolution), contains('settings.resolution'));
    });

    test('export settings rules', () {
      final project = valid.copyWith(
        exportSettings: valid.exportSettings.copyWith(
          width: 1081,
          fps: 0,
          audioBitrateKbps: 9000,
          audioChannels: 0,
          fileName: 'bad/name.mp4',
        ),
      );
      final paths = pathsOf(project);
      expect(paths, containsAll(['exportSettings.width', 'exportSettings.fps', 'exportSettings.audioBitrateKbps', 'exportSettings.audioChannels', 'exportSettings.fileName']));
    });

    test('media rules', () {
      final duplicateIds = valid.copyWith(mediaSources: [valid.mediaSources.first, valid.mediaSources.first]);
      expect(pathsOf(duplicateIds), contains('mediaSources[1].id'));

      final video = valid.mediaSources.first;
      final badCopy = valid.copyWith(
        mediaSources: [video.copyWith(relativePath: '../outside.mp4')],
      );
      expect(pathsOf(badCopy), contains('mediaSources[0].path'));

      final badReference = valid.copyWith(
        mediaSources: [valid.mediaSources[1].copyWith(originalPath: '')],
      );
      expect(pathsOf(badReference), contains('mediaSources[0].originalPath'));

      final badMeta = valid.copyWith(
        mediaSources: [
          video.copyWith(checksum: 'NOT-HEX', durationMs: 0, width: -1, height: 0, fps: 0, sizeBytes: -5),
        ],
      );
      final paths = pathsOf(badMeta);
      expect(paths, containsAll([
        'mediaSources[0].checksum',
        'mediaSources[0].durationMs',
        'mediaSources[0].width',
        'mediaSources[0].height',
        'mediaSources[0].fps',
        'mediaSources[0].sizeBytes',
      ]));
    });

    test('clip rules', () {
      final track = valid.tracks.first;
      final intro = track.clips.first;
      final brokenIntro = intro.copyWith(speed: 0, opacity: 1.4, volume: 3, durationMs: 0, timelineStartMs: -10, enabled: true, sourceRef: 'missing_media');
      final brokenTrack = track.copyWith(clips: [brokenIntro, track.clips[1]]);
      final project = valid.copyWith(tracks: [brokenTrack, ...valid.tracks.skip(1)]);
      final paths = pathsOf(project);
      expect(paths, containsAll([
        'tracks[0].clips[0].speed',
        'tracks[0].clips[0].opacity',
        'tracks[0].clips[0].volume',
        'tracks[0].clips[0].durationMs',
        'tracks[0].clips[0].timelineStartMs',
        'tracks[0].clips[0].sourceRef',
      ]));
    });

    test('duplicate clip ids across tracks are rejected', () {
      final first = valid.tracks.first;
      final second = valid.tracks[1];
      final duplicateClip = second.clips.first.copyWith();
      final project = valid.copyWith(
        tracks: [
          first,
          second.copyWith(clips: [duplicateClip, second.clips.first]),
          ...valid.tracks.skip(2),
        ],
      );
      // Give the duplicate the same id as a clip on another track.
      final cloned = TimelineClip(
        id: first.clips.first.id,
        sourceRef: duplicateClip.sourceRef,
        timelineStartMs: duplicateClip.timelineStartMs,
        durationMs: duplicateClip.durationMs,
      );
      final withClash = valid.copyWith(
        tracks: [first, second.copyWith(clips: [cloned]), ...valid.tracks.skip(2)],
      );
      expect(pathsOf(project), contains('tracks[1].clips[1].id'));
      expect(pathsOf(withClash), contains('tracks[1].clips[0].id'));
    });

    test('transform and crop rules', () {
      final intro = valid.tracks.first.clips.first;
      final broken = intro.copyWith(
        transform: intro.transform.copyWith(
          scaleX: 0,
          anchorX: 1.5,
          crop: const ClipCrop(left: 0.6, right: 0.6, top: 0, bottom: 0.2),
        ),
      );
      final track = valid.tracks.first.copyWith(clips: [broken, valid.tracks.first.clips[1]]);
      final paths = pathsOf(valid.copyWith(tracks: [track, ...valid.tracks.skip(1)]));
      expect(paths, containsAll([
        'tracks[0].clips[0].transform.scale',
        'tracks[0].clips[0].transform.anchor',
        'tracks[0].clips[0].transform.crop',
      ]));
    });

    test('keyframe rules', () {
      final intro = valid.tracks.first.clips.first;
      final broken = intro.copyWith(
        keyframes: [
          const Keyframe(id: 'k', timeMs: -1, property: '', value: 1),
          const Keyframe(id: 'k', timeMs: 0, property: 'opacity', value: 1),
          const Keyframe(
            id: 'kb',
            timeMs: 10,
            property: 'opacity',
            value: 1,
            interpolation: KeyframeInterpolation.bezier,
            bezier: [1.5, 0, 0.5],
          ),
        ],
      );
      final track = valid.tracks.first.copyWith(clips: [broken, valid.tracks.first.clips[1]]);
      final paths = pathsOf(valid.copyWith(tracks: [track, ...valid.tracks.skip(1)]));
      expect(paths, containsAll([
        'tracks[0].clips[0].keyframes[0].timeMs',
        'tracks[0].clips[0].keyframes[0].property',
        'tracks[0].clips[0].keyframes[1].id',
        'tracks[0].clips[0].keyframes[2].bezier',
      ]));
    });

    test('transition rules', () {
      final track = valid.tracks.first.copyWith(
        transitions: const [
          TransitionInstance(id: 'tr', transitionType: 'dissolve', fromClipId: 'c_intro', toClipId: 'ghost', durationMs: 0),
          TransitionInstance(id: 'tr', transitionType: '', fromClipId: 'c_intro', toClipId: 'c_intro', durationMs: 100),
        ],
      );
      final paths = pathsOf(valid.copyWith(tracks: [track, ...valid.tracks.skip(1)]));
      expect(paths, containsAll([
        'tracks[0].transitions[0].toClipId',
        'tracks[0].transitions[0].durationMs',
        'tracks[0].transitions[1].id',
        'tracks[0].transitions[1].type',
        'tracks[0].transitions[1].toClipId',
      ]));
    });

    test('color, text and subtitle style rules', () {
      final intro = valid.tracks.first.clips.first;
      final brokenColor = intro.copyWith(
        color: const ColorAdjustments(exposure: 9, fade: -1, lutId: ''),
      );
      final brokenText = intro.copyWith(
        textStyle: const TextStyleSpec(fontSize: 0, fontWeight: 450, color: 'red', lineHeight: 9),
        subtitleStyle: const SubtitleStyleSpec(fontSize: 0, maxLines: 50, marginVertical: 0.9, color: '#12'),
      );
      final track = valid.tracks.first.copyWith(clips: [brokenColor, brokenText]);
      final paths = pathsOf(valid.copyWith(tracks: [track, ...valid.tracks.skip(1)]));
      expect(paths, containsAll([
        'tracks[0].clips[0].color.exposure',
        'tracks[0].clips[0].color.fade',
        'tracks[0].clips[0].color.lutId',
        'tracks[0].clips[1].textStyle.fontSize',
        'tracks[0].clips[1].textStyle.fontWeight',
        'tracks[0].clips[1].textStyle.color',
        'tracks[0].clips[1].textStyle.lineHeight',
        'tracks[0].clips[1].subtitleStyle.fontSize',
        'tracks[0].clips[1].subtitleStyle.maxLines',
        'tracks[0].clips[1].subtitleStyle.marginVertical',
        'tracks[0].clips[1].subtitleStyle.color',
      ]));
    });

    test('extension audio and style map rules', () {
      final project = valid.copyWith(
        extensions: valid.extensions.copyWith(
          audio: const ProjectAudioSettings(masterVolume: 9, channels: 0, targetLufs: -90),
          textStyles: const {'': TextStyleSpec(), 'bad': TextStyleSpec(fontWeight: 1000)},
        ),
      );
      final paths = pathsOf(project);
      expect(paths, containsAll([
        'extensions.audio.masterVolume',
        'extensions.audio.channels',
        'extensions.audio.targetLufs',
        'extensions.textStyles',
        'extensions.textStyles.bad.fontWeight',
      ]));
    });

    test('ensureValidProject throws with all issues', () {
      final bad = valid.copyWith(name: '');
      expect(
        () => ensureValidProject(bad),
        throwsA(isA<ProjectValidationException>().having((e) => e.issues, 'issues', isNotEmpty)),
      );
      expect(() => ensureValidProject(valid), returnsNormally);
    });
  });

  group('JSON value helpers', () {
    test('deepCopyJson rejects values that cannot be stored', () {
      expect(() => deepCopyJson({'x': double.nan}), throwsA(isA<ProjectFormatException>()));
      expect(() => deepCopyJson({'x': DateTime.now()}), throwsA(isA<ProjectFormatException>()));
      expect(() => deepCopyJson({1: 'numeric key'}), throwsA(isA<ProjectFormatException>()));
      expect(deepCopyJson(const {'a': [1, 2.5, true, null, 'x']}), const {'a': [1, 2.5, true, null, 'x']});
    });

    test('number reader accepts integer literals for double fields', () {
      expect(JsonRead.number({'v': 2}, 'v', 'root'), 2.0);
      expect(JsonRead.integer({'v': 2.0}, 'v', 'root'), 2);
      expect(() => JsonRead.integer({'v': 2.5}, 'v', 'root'), throwsA(isA<ProjectFormatException>()));
    });
  });
}

/// Test migration 0 -> 1: adds an empty video track.
class _AddVideoTrackMigration extends ProjectMigration {
  @override
  int get fromVersion => 0;

  @override
  int get toVersion => 1;

  @override
  JsonMap migrate(JsonMap json) {
    return {
      ...json,
      'tracks': [
        const TimelineTrack(id: 't_v1', type: TrackType.video, name: 'Video 1').toJson(),
      ],
    };
  }
}
