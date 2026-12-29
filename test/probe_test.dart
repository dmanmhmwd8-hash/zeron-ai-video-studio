import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:zeron_ai_video_studio/features/media/probe/image_header_probe.dart';
import 'package:zeron_ai_video_studio/features/media/probe/iso_bmff_probe.dart';
import 'package:zeron_ai_video_studio/features/media/probe/media_prober.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';

String _fixture(String name) => '${Directory.current.path}/test/fixtures/$name';

final bool _hasSampleVideo = File(_fixture('sample_video.mp4')).existsSync();
final bool _hasSampleImageJpg = File(_fixture('sample_image.jpg')).existsSync();

void main() {
  group('IsoBmffProbe', () {
    const probe = IsoBmffProbe();

    test('reads duration, size, fps, codec and audio presence from a real MP4', () async {
      final result = await probe.probe(_fixture('sample_video.mp4'), MediaType.video);

      // The fixture was encoded with ffmpeg: 30 frames at 25 fps, 1.2 s,
      // 160x120 H.264 video with AAC audio.
      expect(result.durationMs, closeTo(1200, 2));
      expect(result.width, 160);
      expect(result.height, 120);
      expect(result.fps, closeTo(25.0, 0.01));
      expect(result.hasAudio, isTrue);
      expect(result.codec, 'avc1');
      expect(result.hasUsefulData, isTrue);
    }, skip: _hasSampleVideo ? null : 'sample_video.mp4 missing');

    test('reads an audio-only M4A file', () async {
      final result = await probe.probe(_fixture('sample_audio.m4a'), MediaType.audio);

      expect(result.durationMs, closeTo(800, 40));
      expect(result.hasAudio, isTrue);
      expect(result.codec, 'mp4a');
      expect(result.width, isNull);
      expect(result.height, isNull);
      expect(result.fps, isNull);
    });

    test('the audio view of a video file exposes only audio fields', () async {
      final result = await probe.probe(_fixture('sample_video.mp4'), MediaType.audio);

      expect(result.width, isNull);
      expect(result.height, isNull);
      expect(result.fps, isNull);
      expect(result.hasAudio, isTrue);
      expect(result.codec, 'mp4a');
      expect(result.durationMs, closeTo(1200, 25));
    }, skip: _hasSampleVideo ? null : 'sample_video.mp4 missing');

    test('a file without a moov box throws FormatException', () async {
      final tempDir = await Directory.systemTemp.createTemp('zeron_probe_test_');
      addTearDown(() => tempDir.delete(recursive: true));
      final fake = File('${tempDir.path}/fake.mp4');
      await fake.writeAsString('this is not a video file at all, just text');

      expect(() => probe.probe(fake.path, MediaType.video), throwsFormatException);
    });

    test('supported file detection', () {
      expect(IsoBmffProbe.supportsFile('clip.MP4'), isTrue);
      expect(IsoBmffProbe.supportsFile('clip.mov'), isTrue);
      expect(IsoBmffProbe.supportsFile('audio.m4a'), isTrue);
      expect(IsoBmffProbe.supportsFile('clip.mkv'), isFalse);
      expect(IsoBmffProbe.supportsFile('noextension'), isFalse);
    });
  });

  group('ImageHeaderProbe', () {
    const probe = ImageHeaderProbe();

    test('reads JPEG dimensions from the fixture', () async {
      final result = await probe.probe(_fixture('sample_image.jpg'), MediaType.image);

      expect(result.width, 320);
      expect(result.height, 200);
      expect(result.codec, 'jpeg');
      expect(result.hasAudio, isFalse);
      expect(result.durationMs, isNull);
    }, skip: _hasSampleImageJpg ? null : 'sample_image.jpg missing');

    test('reads PNG dimensions from the fixture', () async {
      final result = await probe.probe(_fixture('sample_image.png'), MediaType.image);

      expect(result.width, 300);
      expect(result.height, 180);
      expect(result.codec, 'png');
      expect(result.hasAudio, isFalse);
    });

    test('parses GIF headers', () {
      final bytes = Uint8List.fromList([
        ...'GIF89a'.codeUnits,
        0x40, 0x01, // width 320 (little endian)
        0xF0, 0x00, // height 240
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
      ]);
      final dimensions = ImageHeaderProbe.parse(bytes);
      expect(dimensions?.width, 320);
      expect(dimensions?.height, 240);
      expect(dimensions?.format, 'gif');
    });

    test('parses BMP headers including top-down (negative height) files', () {
      final bytes = Uint8List(30);
      bytes[0] = 0x42; // B
      bytes[1] = 0x4D; // M
      ByteData.sublistView(bytes).setUint32(18, 200, Endian.little);
      ByteData.sublistView(bytes).setInt32(22, -100, Endian.little);
      final dimensions = ImageHeaderProbe.parse(bytes);
      expect(dimensions?.width, 200);
      expect(dimensions?.height, 100);
      expect(dimensions?.format, 'bmp');
    });

    test('parses extended WebP (VP8X) headers', () {
      final bytes = Uint8List(30);
      bytes.setRange(0, 4, 'RIFF'.codeUnits);
      bytes.setRange(8, 12, 'WEBP'.codeUnits);
      bytes.setRange(12, 16, 'VP8X'.codeUnits);
      // Canvas width minus one: 639 -> 640 px. Height minus one: 359 -> 360 px.
      bytes[24] = 639 & 0xFF;
      bytes[25] = (639 >> 8) & 0xFF;
      bytes[26] = (639 >> 16) & 0xFF;
      bytes[27] = 359 & 0xFF;
      bytes[28] = (359 >> 8) & 0xFF;
      bytes[29] = (359 >> 16) & 0xFF;
      final dimensions = ImageHeaderProbe.parse(bytes);
      expect(dimensions?.width, 640);
      expect(dimensions?.height, 360);
      expect(dimensions?.format, 'webp');
    });

    test('returns null for unknown or truncated data', () {
      expect(ImageHeaderProbe.parse(Uint8List(64)), isNull);
      expect(ImageHeaderProbe.parse(Uint8List.fromList('not an image at all'.codeUnits)), isNull);
      expect(ImageHeaderProbe.parse(Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])), isNull);
    });

    test('an unrecognized file returns empty metadata instead of throwing', () async {
      final tempDir = await Directory.systemTemp.createTemp('zeron_probe_test_');
      addTearDown(() => tempDir.delete(recursive: true));
      final file = File('${tempDir.path}/mystery.jpg');
      await file.writeAsBytes(List<int>.filled(128, 0));

      final result = await probe.probe(file.path, MediaType.image);
      expect(result.hasUsefulData, isFalse);
      expect(result.hasAudio, isFalse);
    });
  });

  group('CompositeMediaProber', () {
    test('routes images to the header probe and ISO media to the box probe', () async {
      final iso = _RecordingProber(
        const MediaProbeResult(durationMs: 5000, width: 1920, height: 1080, fps: 23.976, hasAudio: true, codec: 'hvc1'),
      );
      final header = _RecordingProber(const MediaProbeResult(width: 100, height: 50, hasAudio: false, codec: 'png'));
      final fallback = _RecordingProber(const MediaProbeResult(durationMs: 9999, hasAudio: true));
      final composite = CompositeMediaProber(isoBmffProbe: iso, imageHeaderProbe: header, fallbackProber: fallback);

      final imageResult = await composite.probe('/tmp/pic.png', MediaType.image);
      expect(imageResult.width, 100);
      expect(header.calls, hasLength(1));
      expect(iso.calls, isEmpty);

      final videoResult = await composite.probe('/tmp/movie.mp4', MediaType.video);
      expect(videoResult.durationMs, 5000);
      expect(videoResult.fps, 23.976);
      expect(iso.calls, hasLength(1));
      expect(fallback.calls, isEmpty);
    });

    test('falls back to the platform prober when the ISO probe has no data', () async {
      final iso = _ThrowingProber();
      final header = _RecordingProber(MediaProbeResult.empty);
      final fallback = _RecordingProber(const MediaProbeResult(durationMs: 4200, width: 640, height: 360, hasAudio: null));
      final composite = CompositeMediaProber(isoBmffProbe: iso, imageHeaderProbe: header, fallbackProber: fallback);

      final result = await composite.probe('/tmp/movie.mkv', MediaType.video);

      expect(fallback.calls, ['/tmp/movie.mkv']);
      expect(result.durationMs, 4200);
      expect(result.fps, isNull);
      // Unknown audio presence is assumed true for video.
      expect(result.hasAudio, isTrue);
    });

    test('returns an empty result with a safe audio guess when every prober fails', () async {
      final composite = CompositeMediaProber(
        isoBmffProbe: _ThrowingProber(),
        imageHeaderProbe: _ThrowingProber(),
        fallbackProber: _ThrowingProber(),
      );

      final audio = await composite.probe('/tmp/voice.ogg', MediaType.audio);
      expect(audio.hasUsefulData, isFalse);
      expect(audio.hasAudio, isTrue);

      final image = await composite.probe('/tmp/pic.webp', MediaType.image);
      expect(image.hasAudio, isFalse);
    });
  });
}

class _RecordingProber implements MediaProber {
  _RecordingProber(this.result);

  final MediaProbeResult result;
  final List<String> calls = [];

  @override
  Future<MediaProbeResult> probe(String filePath, MediaType type) async {
    calls.add(filePath);
    return result;
  }
}

class _ThrowingProber implements MediaProber {
  @override
  Future<MediaProbeResult> probe(String filePath, MediaType type) async {
    throw const FormatException('unsupported');
  }
}
