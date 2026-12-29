import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/core/utils/id_generator.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_autosaver.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/json_utils.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_codec.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_validation.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';

import 'support/fakes.dart';

const ProjectDraft _draft = ProjectDraft(
  name: 'Summer campaign',
  aspectRatio: AspectRatioSpec.portrait9x16,
  fps: 30,
  resolutionPreset: ResolutionPreset.p1080,
);

void main() {
  late Directory tempDir;
  late StorageManager storage;
  late JsonProjectRepository repository;
  late DateTime now;

  JsonProjectRepository buildRepository({ProjectCodec? codec}) {
    return JsonProjectRepository(
      storage: storage,
      codec: codec,
      idGenerator: IdGenerator(random: Random(7)),
      clock: () => now,
    );
  }

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('zeron_repo_test_');
    storage = StorageManager(baseDirectory: Directory(p.join(tempDir.path, 'zeron_studio')));
    now = DateTime.utc(2026, 3, 1, 10, 0);
    repository = buildRepository();
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  group('create', () {
    test('writes a real, valid project document inside the storage root', () async {
      final project = await repository.create(_draft);

      expect(project.id, startsWith('p_'));
      expect(StorageManager.isSafeProjectId(project.id), isTrue);
      expect(project.name, 'Summer campaign');
      expect(project.settings.resolution.width, 1080);
      expect(project.settings.resolution.height, 1920);
      expect(project.createdAt, now);
      expect(project.updatedAt, now);

      final file = storage.projectFile(project.id);
      expect(await file.exists(), isTrue);
      expect(file.path, startsWith(storage.projectsDirectory.path));
      expect(await storage.mediaDirectory(project.id).exists(), isTrue);
      expect(await storage.thumbnailsDirectory(project.id).exists(), isTrue);
      // No temporary files stay behind after the atomic write.
      final leftovers = storage.projectDirectory(project.id).listSync().where((e) => e.path.endsWith('.tmp'));
      expect(leftovers, isEmpty);

      final map = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      expect(map['schemaVersion'], ProjectCodec.currentSchemaVersion);
      expect(map['id'], project.id);
      expect(map['tracks'], isEmpty);
      expect(map['mediaSources'], isEmpty);

      final loaded = await repository.load(project.id);
      expect(loaded.toJson(), project.toJson());
      expect(await repository.exists(project.id), isTrue);
    });

    test('creates unique ids for projects with the same name', () async {
      final a = await repository.create(_draft);
      final b = await repository.create(_draft);
      expect(a.id, isNot(b.id));
      final listed = await repository.list();
      expect(listed.map((p) => p.id).toSet(), {a.id, b.id});
    });
  });

  group('load', () {
    test('missing project throws ProjectNotFoundException', () async {
      expect(() => repository.load('p_missing'), throwsA(isA<ProjectNotFoundException>()));
    });

    test('unsafe ids are rejected before touching the file system', () async {
      expect(() => repository.load('../outside'), throwsArgumentError);
      expect(() => storage.projectFile('a/b'), throwsArgumentError);
    });

    test('damaged JSON throws a format error', () async {
      final project = await repository.create(_draft);
      await storage.projectFile(project.id).writeAsString('{oops');
      expect(
        () => repository.load(project.id),
        throwsA(isA<ProjectFormatException>().having((e) => e.message, 'message', contains('Invalid JSON'))),
      );
    });
  });

  group('save', () {
    test('stamps updatedAt and writes atomically without temp files', () async {
      final created = await repository.create(_draft);
      now = DateTime.utc(2026, 3, 2, 8, 15);

      final renamed = created.copyWith(name: 'Renamed campaign');
      final saved = await repository.save(renamed);

      expect(saved.name, 'Renamed campaign');
      expect(saved.updatedAt, now);
      expect(saved.createdAt, created.createdAt);
      final loaded = await repository.load(created.id);
      expect(loaded.name, 'Renamed campaign');
      expect(loaded.updatedAt, now);

      final dirEntries = storage.projectDirectory(created.id).listSync().map((e) => e.path).toList();
      expect(dirEntries.where((path) => path.endsWith('.tmp')), isEmpty);
    });

    test('an invalid project is rejected and the file on disk stays intact', () async {
      final created = await repository.create(_draft);
      final before = await storage.projectFile(created.id).readAsString();

      expect(
        () => repository.save(created.copyWith(name: '   ')),
        throwsA(isA<ProjectValidationException>()),
      );
      expect(await storage.projectFile(created.id).readAsString(), before);
    });

    test('a stale temp file from a crashed write is replaced', () async {
      final created = await repository.create(_draft);
      final temp = File('${storage.projectFile(created.id).path}.tmp');
      await temp.writeAsString('half written');

      final saved = await repository.save(created.copyWith(name: 'Recovered'));
      expect(await temp.exists(), isFalse);
      expect((await repository.load(created.id)).name, 'Recovered');
      expect(saved.name, 'Recovered');
    });
  });

  group('list', () {
    test('returns summaries newest first with counts, sizes and cover thumbnail', () async {
      final first = await repository.create(_draft);
      now = DateTime.utc(2026, 3, 1, 11, 0);
      final second = await repository.create(_draft.copyWith(name: 'Second'));

      // Add one copied media file with a thumbnail to the first project.
      final mediaFile = File(p.join(storage.mediaDirectory(first.id).path, 'm_test.mp4'));
      await mediaFile.writeAsBytes(List<int>.filled(2048, 7));
      final thumbFile = File(p.join(storage.thumbnailsDirectory(first.id).path, 'm_test.jpg'));
      await thumbFile.writeAsBytes(onePixelPng);
      now = DateTime.utc(2026, 3, 1, 12, 0);
      await repository.save(
        first.copyWith(
          mediaSources: [
            _mediaSource(
              id: 'm_test',
              relativePath: 'media/m_test.mp4',
              thumbnailPath: 'thumbnails/m_test.jpg',
              sizeBytes: 2048,
            ),
          ],
        ),
      );

      final summaries = await repository.list();
      expect(summaries.map((s) => s.id).toList(), [first.id, second.id]);

      final newest = summaries.first;
      expect(newest.name, 'Summer campaign');
      expect(newest.mediaCount, 1);
      expect(newest.totalMediaBytes, 2048);
      expect(newest.thumbnailAbsolutePath, thumbFile.path);
      expect(newest.fps, 30);
      expect(newest.resolution?.width, 1080);
      expect(newest.aspectRatio, AspectRatioSpec.portrait9x16);
      expect(newest.isCorrupted, isFalse);

      final older = summaries.last;
      expect(older.mediaCount, 0);
      expect(older.thumbnailAbsolutePath, isNull);
    });

    test('an unreadable project stays visible as a corrupted summary', () async {
      final healthy = await repository.create(_draft);
      final brokenDir = Directory(p.join(storage.projectsDirectory.path, 'p_broken'));
      await brokenDir.create(recursive: true);
      await File(p.join(brokenDir.path, 'project.json')).writeAsString('{"schemaVersion": 1, "id": "p_broken"}');
      // A folder without project.json is ignored.
      await Directory(p.join(storage.projectsDirectory.path, 'junk')).create();

      final summaries = await repository.list();
      expect(summaries, hasLength(2));
      final corrupted = summaries.firstWhere((s) => s.id == 'p_broken');
      expect(corrupted.isCorrupted, isTrue);
      expect(corrupted.errorMessage, isNotNull);
      expect(summaries.any((s) => s.id == healthy.id && !s.isCorrupted), isTrue);
    });

    test('projects from a newer schema version are reported as corrupted', () async {
      final dir = Directory(p.join(storage.projectsDirectory.path, 'p_future'));
      await dir.create(recursive: true);
      await File(p.join(dir.path, 'project.json')).writeAsString('{"schemaVersion": 99, "id": "p_future"}');

      final summaries = await repository.list();
      expect(summaries.single.isCorrupted, isTrue);
      expect(summaries.single.errorMessage, contains('schema version 99'));
    });
  });

  group('delete', () {
    test('removes the project folder with its media and thumbnails', () async {
      final project = await repository.create(_draft);
      await File('${storage.mediaDirectory(project.id).path}/m_x.mp4').writeAsBytes([1, 2, 3]);
      await File('${storage.thumbnailsDirectory(project.id).path}/m_x.jpg').writeAsBytes([1]);

      await repository.delete(project.id);

      expect(await storage.projectDirectory(project.id).exists(), isFalse);
      expect(await repository.exists(project.id), isFalse);
      expect(await repository.list(), isEmpty);
    });
  });

  group('duplicate', () {
    test('copies JSON, media and thumbnails under a new id and name', () async {
      final source = await repository.create(_draft);
      final mediaFile = File('${storage.mediaDirectory(source.id).path}/m_a.mp4');
      await mediaFile.writeAsBytes(List<int>.generate(4096, (i) => i % 251));
      final thumbFile = File('${storage.thumbnailsDirectory(source.id).path}/m_a.jpg');
      await thumbFile.writeAsBytes(onePixelPng);
      now = DateTime.utc(2026, 3, 1, 10, 5);
      await repository.save(
        source.copyWith(
          mediaSources: [
            _mediaSource(
              id: 'm_a',
              relativePath: 'media/m_a.mp4',
              thumbnailPath: 'thumbnails/m_a.jpg',
              sizeBytes: 4096,
            ),
          ],
        ),
      );

      now = DateTime.utc(2026, 3, 3, 16, 0);
      final copy = await repository.duplicate(source.id, newName: 'Summer campaign (copy)');

      expect(copy.id, isNot(source.id));
      expect(copy.name, 'Summer campaign (copy)');
      expect(copy.createdAt, now);
      expect(copy.updatedAt, now);
      expect(copy.mediaSources.single.id, 'm_a');
      expect(copy.exportSettings.width, source.exportSettings.width);

      final copiedMedia = File('${storage.mediaDirectory(copy.id).path}/m_a.mp4');
      final copiedThumb = File('${storage.thumbnailsDirectory(copy.id).path}/m_a.jpg');
      expect(await copiedMedia.readAsBytes(), await mediaFile.readAsBytes());
      expect(await copiedThumb.exists(), isTrue);

      // Deleting the original leaves the copy complete.
      await repository.delete(source.id);
      final loadedCopy = await repository.load(copy.id);
      expect(loadedCopy.name, 'Summer campaign (copy)');
      expect(await copiedMedia.exists(), isTrue);
      expect(await copiedThumb.exists(), isTrue);
    });

    test('duplicating a missing project throws', () async {
      expect(() => repository.duplicate('p_none', newName: 'x'), throwsA(isA<ProjectNotFoundException>()));
    });
  });

  group('atomic writes', () {
    test('existing valid document is never replaced by partial content on validation failure', () async {
      final project = await repository.create(_draft);
      final file = storage.projectFile(project.id);
      final good = await file.readAsString();

      // Simulate a failing save: invalid project name after fields were edited.
      await expectLater(repository.save(project.copyWith(name: '')), throwsA(isA<ProjectValidationException>()));
      expect(await file.readAsString(), good);
      expect(ProjectCodec().decode(await file.readAsString()).name, 'Summer campaign');
    });
  });

  group('ProjectAutosaver', () {
    test('saves only the newest project after the debounce window', () {
      fakeAsync((async) {
        final savedNames = <String>[];
        final autosaver = ProjectAutosaver(
          repository: _RecordingRepository(onSave: (project) => savedNames.add(project.name)),
          debounce: const Duration(milliseconds: 500),
        );
        final base = _fakeProject('v0');

        autosaver.schedule(base.copyWith(name: 'v1'));
        async.elapse(const Duration(milliseconds: 200));
        autosaver.schedule(base.copyWith(name: 'v2'));
        async.elapse(const Duration(milliseconds: 200));
        autosaver.schedule(base.copyWith(name: 'v3'));
        async.elapse(const Duration(milliseconds: 499));

        expect(savedNames, isEmpty);
        expect(autosaver.hasPendingWork, isTrue);

        async.elapse(const Duration(milliseconds: 1));
        expect(savedNames, ['v3']);
        expect(autosaver.hasPendingWork, isFalse);

        async.elapse(const Duration(seconds: 5));
        expect(savedNames, ['v3']);
      });
    });

    test('flush writes immediately and later timers do nothing', () {
      fakeAsync((async) {
        final savedNames = <String>[];
        final autosaver = ProjectAutosaver(
          repository: _RecordingRepository(onSave: (project) => savedNames.add(project.name)),
          debounce: const Duration(milliseconds: 500),
        );
        autosaver.schedule(_fakeProject('pending'));

        autosaver.flush();
        async.flushMicrotasks();

        expect(savedNames, ['pending']);
        async.elapse(const Duration(seconds: 2));
        expect(savedNames, ['pending']);
      });
    });

    test('save errors are reported and do not stop later saves', () {
      fakeAsync((async) {
        final errors = <Object>[];
        var failNext = true;
        final savedNames = <String>[];
        final autosaver = ProjectAutosaver(
          repository: _RecordingRepository(
            onSave: (project) {
              if (failNext) {
                failNext = false;
                throw StateError('disk full');
              }
              savedNames.add(project.name);
            },
          ),
          debounce: const Duration(milliseconds: 100),
          onError: errors.add,
        );

        autosaver.schedule(_fakeProject('first'));
        async.elapse(const Duration(milliseconds: 100));
        expect(errors, hasLength(1));
        expect(savedNames, isEmpty);

        autosaver.schedule(_fakeProject('second'));
        async.elapse(const Duration(milliseconds: 100));
        expect(savedNames, ['second']);
      });
    });

    test('dispose cancels timers and drops pending work', () {
      fakeAsync((async) {
        final savedNames = <String>[];
        final autosaver = ProjectAutosaver(
          repository: _RecordingRepository(onSave: (project) => savedNames.add(project.name)),
          debounce: const Duration(milliseconds: 100),
        );
        autosaver.schedule(_fakeProject('dropped'));
        autosaver.dispose();
        async.elapse(const Duration(seconds: 1));
        expect(savedNames, isEmpty);
      });
    });
  });
}

Project _fakeProject(String name) {
  return Project.fromDraft(
    id: 'p_fake',
    draft: ProjectDraft(
      name: name,
      aspectRatio: AspectRatioSpec.square1x1,
      fps: 30,
      resolutionPreset: ResolutionPreset.p480,
    ),
    now: DateTime.utc(2026, 1, 1),
  );
}

/// Repository stub that records saves. Only [save] is used by the autosaver.
class _RecordingRepository implements ProjectRepository {
  _RecordingRepository({required this.onSave});

  final void Function(Project project) onSave;

  @override
  Future<Project> save(Project project) async {
    onSave(project);
    return project;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

MediaSource _mediaSource({
  required String id,
  required String relativePath,
  String? thumbnailPath,
  required int sizeBytes,
}) {
  return MediaSource(
    id: id,
    name: 'clip.mp4',
    type: MediaType.video,
    storageMode: MediaStorageMode.copy,
    relativePath: relativePath,
    sizeBytes: sizeBytes,
    thumbnailPath: thumbnailPath,
    importedAt: DateTime.utc(2026, 3, 1),
  );
}
