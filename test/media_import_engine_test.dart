import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/core/utils/id_generator.dart';
import 'package:zeron_ai_video_studio/features/media/application/media_import_engine.dart';
import 'package:zeron_ai_video_studio/features/media/domain/picked_media_file.dart';
import 'package:zeron_ai_video_studio/features/media/probe/media_prober.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';

import 'support/fakes.dart';

const String _projectId = 'p_import_test';
final DateTime _importTime = DateTime.utc(2026, 4, 5, 12, 0);

void main() {
  late Directory tempDir;
  late Directory inbox;
  late StorageManager storage;
  late FakeMediaProber prober;
  late FakeThumbnailGenerator thumbnails;
  late IdGenerator ids;
  late MediaImportEngine engine;

  MediaImportEngine buildEngine({int maxChecksumBytes = MediaImportEngine.defaultMaxChecksumBytes}) {
    return MediaImportEngine(
      storage: storage,
      prober: prober,
      thumbnailGenerator: thumbnails,
      idGenerator: ids,
      clock: () => _importTime,
      maxChecksumBytes: maxChecksumBytes,
    );
  }

  Future<File> sourceFile(String name, List<int> bytes) async {
    final file = File(p.join(inbox.path, name));
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('zeron_import_test_');
    inbox = Directory(p.join(tempDir.path, 'inbox'));
    await inbox.create();
    storage = StorageManager.inAppDocuments(Directory(p.join(tempDir.path, 'documents')));
    await storage.ensureProjectLayout(_projectId);
    prober = FakeMediaProber(
      results: {
        'mp4': const MediaProbeResult(
          durationMs: 1200,
          width: 160,
          height: 120,
          fps: 25,
          hasAudio: true,
          codec: 'avc1',
        ),
        'jpg': const MediaProbeResult(width: 320, height: 200, hasAudio: false, codec: 'jpeg'),
        'png': const MediaProbeResult(width: 300, height: 180, hasAudio: false, codec: 'png'),
        'mp3': const MediaProbeResult(durationMs: 90000, hasAudio: true, codec: 'mp3'),
      },
    );
    thumbnails = FakeThumbnailGenerator();
    ids = IdGenerator(random: Random(11));
    engine = buildEngine();
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      try {
        await tempDir.delete(recursive: true);
      } on FileSystemException {
        // Windows may keep file handles open briefly; ignore cleanup failures.
      }
    }
  });

  group('copy mode', () {
    test('copies files into media/ and registers real metadata', () async {
      final videoBytes = List<int>.generate(3000, (i) => i % 251);
      final videoFile = await sourceFile('clip.mp4', videoBytes);
      final imageFile = await sourceFile('photo.jpg', List<int>.filled(500, 3));
      final audioFile = await sourceFile('music.mp3', List<int>.filled(1200, 4));

      final result = await engine.importFiles(
        projectId: _projectId,
        files: [pickedFromFile(videoFile), pickedFromFile(imageFile), pickedFromFile(audioFile)],
      );

      expect(result.failures, isEmpty);
      expect(result.notices, isEmpty);
      expect(result.imported, hasLength(3));

      // Video.
      final video = result.imported[0];
      expect(video.id, startsWith('m_'));
      expect(video.name, 'clip.mp4');
      expect(video.type, MediaType.video);
      expect(video.storageMode, MediaStorageMode.copy);
      expect(video.relativePath, 'media/${video.id}.mp4');
      expect(video.originalPath, videoFile.path);
      expect(video.sizeBytes, 3000);
      expect(video.durationMs, 1200);
      expect(video.width, 160);
      expect(video.height, 120);
      expect(video.fps, 25);
      expect(video.hasAudio, isTrue);
      expect(video.codec, 'avc1');
      expect(video.checksum, sha256.convert(videoBytes).toString());
      expect(video.thumbnailPath, 'thumbnails/${video.id}.jpg');
      expect(video.importedAt, _importTime);

      final copiedVideo = File(storage.resolveProjectPath(_projectId, video.relativePath)!);
      expect(await copiedVideo.exists(), isTrue);
      expect(await copiedVideo.readAsBytes(), videoBytes);
      final videoThumb = File(storage.resolveProjectPath(_projectId, video.thumbnailPath!)!);
      expect(await videoThumb.exists(), isTrue);
      expect(await videoThumb.length(), onePixelPng.length);

      // Image.
      final image = result.imported[1];
      expect(image.type, MediaType.image);
      expect(image.relativePath, 'media/${image.id}.jpg');
      expect(image.width, 320);
      expect(image.height, 200);
      expect(image.durationMs, isNull);
      expect(image.fps, isNull);
      expect(image.hasAudio, isFalse);
      expect(image.checksum, sha256.convert(List<int>.filled(500, 3)).toString());
      expect(image.thumbnailPath, 'thumbnails/${image.id}.jpg');

      // Audio.
      final audio = result.imported[2];
      expect(audio.type, MediaType.audio);
      expect(audio.relativePath, 'media/${audio.id}.mp3');
      expect(audio.durationMs, 90000);
      expect(audio.hasAudio, isTrue);
      expect(audio.width, isNull);
      expect(audio.thumbnailPath, isNull);
      expect(File(p.join(storage.thumbnailDirectoryForTest(_projectId), '${audio.id}.jpg')).existsSync(), isFalse);

      // Thumbnail generator was only asked for visual media.
      expect(thumbnails.calls, hasLength(2));
      // The prober read the stored copies (not the originals).
      expect(prober.probedPaths.map(p.normalize), [
        p.normalize(copiedVideo.path),
        p.normalize(File(storage.resolveProjectPath(_projectId, image.relativePath)!).path),
        p.normalize(File(storage.resolveProjectPath(_projectId, audio.relativePath)!).path),
      ]);
    });

    test('identical file names get unique ids and unique stored files', () async {
      final first = await sourceFile('clip.mp4', List<int>.filled(100, 1));
      final second = await sourceFile('clip_alt.mp4', List<int>.filled(150, 2));

      final result = await engine.importFiles(
        projectId: _projectId,
        files: [
          pickedFromFile(first, name: 'clip.mp4'),
          pickedFromFile(second, name: 'clip.mp4'),
        ],
      );

      expect(result.imported, hasLength(2));
      final a = result.imported[0];
      final b = result.imported[1];
      expect(a.id, isNot(b.id));
      expect(a.relativePath, isNot(b.relativePath));
      expect(a.name, 'clip.mp4');
      expect(b.name, 'clip.mp4');
      expect(File(storage.resolveProjectPath(_projectId, a.relativePath)!).existsSync(), isTrue);
      expect(File(storage.resolveProjectPath(_projectId, b.relativePath)!).existsSync(), isTrue);

      final storedNames = storage.mediaDirectory(_projectId).listSync().map((e) => e.uri.pathSegments.last).toList();
      expect(storedNames, hasLength(2));
      expect(storedNames.toSet(), hasLength(2));
    });

    test('a source without a local path is copied from its byte stream', () async {
      final bytes = List<int>.generate(777, (i) => i % 256);
      final result = await engine.importFiles(
        projectId: _projectId,
        files: [pickedFromStream('uri_clip.mp4', bytes)],
      );

      expect(result.failures, isEmpty);
      final media = result.imported.single;
      expect(media.storageMode, MediaStorageMode.copy);
      expect(media.originalPath, isNull);
      expect(media.sizeBytes, 777);
      expect(media.checksum, sha256.convert(bytes).toString());
      final copied = File(storage.resolveProjectPath(_projectId, media.relativePath)!);
      expect(await copied.readAsBytes(), bytes);
      expect(media.durationMs, 1200);
    });

    test('an empty file is copied with size 0 and no checksum', () async {
      final empty = await sourceFile('empty.mp4', const []);
      final result = await engine.importFiles(
        projectId: _projectId,
        files: [pickedFromFile(empty)],
      );

      final media = result.imported.single;
      expect(media.sizeBytes, 0);
      expect(media.checksum, isNull);
      expect(await File(storage.resolveProjectPath(_projectId, media.relativePath)!).length(), 0);
    });
  });

  group('reference mode', () {
    test('keeps the original file in place and still makes a thumbnail', () async {
      final bytes = List<int>.filled(2048, 9);
      final original = await sourceFile('ref_clip.mp4', bytes);

      final result = await engine.importFiles(
        projectId: _projectId,
        files: [pickedFromFile(original)],
        mode: MediaStorageMode.reference,
      );

      expect(result.failures, isEmpty);
      expect(result.notices, isEmpty);
      final media = result.imported.single;
      expect(media.storageMode, MediaStorageMode.reference);
      expect(media.relativePath, '');
      expect(media.originalPath, original.path);
      expect(media.sizeBytes, 2048);
      expect(media.checksum, sha256.convert(bytes).toString());
      expect(media.thumbnailPath, 'thumbnails/${media.id}.jpg');

      // Nothing was copied into media/.
      expect(storage.mediaDirectory(_projectId).listSync(), isEmpty);
      expect(await original.exists(), isTrue);
      expect(await original.length(), 2048);
      // The prober and thumbnail generator worked on the original file.
      expect(prober.probedPaths, [original.path]);
      expect(thumbnails.calls, [original.path]);
      expect(File(storage.resolveProjectPath(_projectId, media.thumbnailPath!)!).existsSync(), isTrue);
    });

    test('a stream-only source falls back to copying and reports a notice', () async {
      final result = await engine.importFiles(
        projectId: _projectId,
        files: [pickedFromStream('stream_clip.mp4', List<int>.filled(64, 5))],
        mode: MediaStorageMode.reference,
      );

      expect(result.failures, isEmpty);
      final media = result.imported.single;
      expect(media.storageMode, MediaStorageMode.copy);
      expect(media.relativePath, 'media/${media.id}.mp4');
      expect(media.originalPath, isNull);
      expect(result.notices, hasLength(1));
      expect(result.notices.single.fileName, 'stream_clip.mp4');
      expect(result.notices.single.kind, ImportNoticeKind.referencedSourceCopied);
    });
  });

  group('failures', () {
    test('unsupported extension fails without touching the disk', () async {
      final text = await sourceFile('notes.txt', utf8.encode('hello'));

      final result = await engine.importFiles(
        projectId: _projectId,
        files: [pickedFromFile(text), pickedFromStream('README', [1, 2, 3])],
      );

      expect(result.imported, isEmpty);
      expect(result.failures, hasLength(2));
      expect(result.failures.every((f) => f.reason == ImportFailureReason.unsupportedType), isTrue);
      expect(result.failures.map((f) => f.fileName), ['notes.txt', 'README']);
      expect(storage.mediaDirectory(_projectId).listSync(), isEmpty);
      expect(prober.probedPaths, isEmpty);
      expect(thumbnails.calls, isEmpty);
    });

    test('a missing local source is reported as sourceMissing', () async {
      final result = await engine.importFiles(
        projectId: _projectId,
        files: [
          PickedMediaFile(
            name: 'gone.mp4',
            localPath: '${inbox.path}/does_not_exist.mp4',
            sizeBytes: 100,
            openRead: () => const Stream<List<int>>.empty(),
          ),
        ],
      );

      expect(result.imported, isEmpty);
      expect(result.failures.single.reason, ImportFailureReason.sourceMissing);
      expect(storage.mediaDirectory(_projectId).listSync(), isEmpty);
    });

    test('a failing read leaves no partial file behind', () async {
      Stream<List<int>> failingStream() async* {
        yield List<int>.filled(1024, 1);
        yield List<int>.filled(1024, 2);
        throw const FileSystemException('read failed at 2048 bytes');
      }

      final result = await engine.importFiles(
        projectId: _projectId,
        files: [PickedMediaFile(name: 'broken.mp4', sizeBytes: 4096, openRead: failingStream)],
      );

      expect(result.imported, isEmpty);
      expect(result.failures.single.reason, ImportFailureReason.readFailed);
      expect(storage.mediaDirectory(_projectId).listSync(), isEmpty);
      expect(storage.thumbnailsDirectory(_projectId).listSync(), isEmpty);
    });

    test('a batch keeps good files when one file fails', () async {
      final good = await sourceFile('good.mp4', List<int>.filled(100, 1));

      final result = await engine.importFiles(
        projectId: _projectId,
        files: [
          pickedFromFile(good),
          PickedMediaFile(name: 'secret.exe', sizeBytes: 10, openRead: () => Stream.value([1, 2, 3])),
        ],
      );

      expect(result.imported.single.name, 'good.mp4');
      expect(result.failures.single.reason, ImportFailureReason.unsupportedType);
      expect(result.hasFailures, isTrue);
    });
  });

  group('metadata fallbacks', () {
    test('a failing prober still imports the file with unknown metadata', () async {
      prober = FakeMediaProber(throwForExtensions: {'mp4'});
      engine = buildEngine();
      final file = await sourceFile('mystery.mp4', List<int>.filled(128, 1));

      final result = await engine.importFiles(projectId: _projectId, files: [pickedFromFile(file)]);

      final media = result.imported.single;
      expect(media.durationMs, isNull);
      expect(media.width, isNull);
      expect(media.height, isNull);
      expect(media.fps, isNull);
      expect(media.codec, isNull);
      // Video and audio are assumed to carry sound when the container cannot tell.
      expect(media.hasAudio, isTrue);
      expect(media.thumbnailPath, isNotNull);
    });

    test('a failing thumbnail generator does not fail the import', () async {
      thumbnails = FakeThumbnailGenerator(supportedTypes: const {});
      engine = buildEngine();
      final file = await sourceFile('no_thumb.mp4', List<int>.filled(64, 1));

      final result = await engine.importFiles(projectId: _projectId, files: [pickedFromFile(file)]);

      final media = result.imported.single;
      expect(media.thumbnailPath, isNull);
      expect(media.durationMs, 1200);
    });

    test('checksum is skipped above the size limit but the exact size is kept', () async {
      engine = buildEngine(maxChecksumBytes: 100);
      final file = await sourceFile('big.mp4', List<int>.filled(3000, 1));
      final small = await sourceFile('small.mp4', List<int>.filled(50, 1));

      final result = await engine.importFiles(
        projectId: _projectId,
        files: [pickedFromFile(file), pickedFromFile(small)],
      );

      expect(result.imported[0].checksum, isNull);
      expect(result.imported[0].sizeBytes, 3000);
      expect(result.imported[1].checksum, sha256.convert(List<int>.filled(50, 1)).toString());
    });
  });

  group('progress', () {
    test('reports ordered progress for each file and finishes at 100 percent', () async {
      final video = await sourceFile('a.mp4', List<int>.filled(4096, 1));
      final image = await sourceFile('b.jpg', List<int>.filled(512, 2));
      final events = <ImportProgress>[];

      await engine.importFiles(
        projectId: _projectId,
        files: [pickedFromFile(video), pickedFromFile(image)],
        onProgress: events.add,
      );

      expect(events, isNotEmpty);
      expect(events.every((e) => e.totalFiles == 2), isTrue);
      expect(events.map((e) => e.fileIndex).toSet(), {0, 1});
      expect(events.any((e) => e.fileName == 'a.mp4' && e.stage == ImportStage.copying), isTrue);
      expect(events.any((e) => e.stage == ImportStage.analyzing), isTrue);
      expect(events.any((e) => e.stage == ImportStage.thumbnail), isTrue);
      expect(events.any((e) => e.stage == ImportStage.checksum), isTrue);
      expect(events.last.stage, ImportStage.finalizing);
      expect(events.last.overallFraction, 1.0);

      var previous = 0.0;
      for (final event in events) {
        expect(event.overallFraction, greaterThanOrEqualTo(previous));
        expect(event.overallFraction, inInclusiveRange(0, 1));
        previous = event.overallFraction;
      }
    });
  });

  group('checksum helper', () {
    test('streams SHA-256 in chunks and matches the crypto package', () async {
      final bytes = List<int>.generate(50000, (i) => (i * 31) % 256);
      final file = await sourceFile('hash_me.bin', bytes);

      final digest = await computeFileSha256(file.path);

      expect(digest, sha256.convert(bytes).toString());
      expect(digest, matches(RegExp(r'^[0-9a-f]{64}$')));
    });
  });
}

extension on StorageManager {
  /// Path of a project's thumbnail folder, for assertions only.
  String thumbnailDirectoryForTest(String projectId) => thumbnailsDirectory(projectId).path;
}
