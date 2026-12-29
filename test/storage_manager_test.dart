import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';

void main() {
  late Directory tempDir;
  late StorageManager storage;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('zeron_storage_test_');
    storage = StorageManager.inAppDocuments(tempDir);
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

  group('layout', () {
    test('root lives in a zeron_studio folder inside the app documents folder', () {
      expect(storage.rootDirectory.path, p.join(tempDir.path, 'zeron_studio'));
      expect(storage.projectsDirectory.path, p.join(tempDir.path, 'zeron_studio', 'projects'));
    });

    test('a project owns project.json, media/ and thumbnails/', () async {
      await storage.ensureProjectLayout('p_demo');

      expect(await storage.projectDirectory('p_demo').exists(), isTrue);
      expect(await storage.mediaDirectory('p_demo').exists(), isTrue);
      expect(await storage.thumbnailsDirectory('p_demo').exists(), isTrue);
      expect(storage.projectFile('p_demo').path, endsWith(p.join('p_demo', 'project.json')));
      expect(await storage.projectDirectory('p_demo').exists(), isTrue);
      expect(await storage.projectExists('p_demo'), isFalse);
    });

    test('unsafe project ids are rejected', () {
      for (final unsafe in ['', '../escape', 'a/b', r'a\b', 'with space', 'dot.name', 'x' * 81]) {
        expect(StorageManager.isSafeProjectId(unsafe), isFalse, reason: unsafe);
        expect(() => storage.projectDirectory(unsafe), throwsArgumentError, reason: unsafe);
        expect(() => storage.projectFile(unsafe), throwsArgumentError, reason: unsafe);
      }
      for (final safe in ['p_1', 'P-2', 'abc_DEF-123', 'x' * 80]) {
        expect(StorageManager.isSafeProjectId(safe), isTrue, reason: safe);
      }
    });

    test('resolveProjectPath keeps paths inside the project folder', () {
      expect(
        storage.resolveProjectPath('p_demo', 'media/m_1.mp4'),
        p.join(storage.projectDirectory('p_demo').path, 'media', 'm_1.mp4'),
      );
      expect(storage.resolveProjectPath('p_demo', '../other/project.json'), isNull);
      expect(storage.resolveProjectPath('p_demo', 'media/../../escape.mp4'), isNull);
      expect(storage.resolveProjectPath('p_demo', '/etc/passwd'), isNull);
      expect(storage.resolveProjectPath('p_demo', ''), isNull);
    });
  });

  group('listProjectIds', () {
    test('returns only safe folders that contain a project.json', () async {
      await storage.ensureProjectLayout('p_real');
      await storage.projectFile('p_real').writeAsString('{}');
      // Folder without a project file.
      await storage.ensureProjectLayout('p_empty');
      // Folder with an unsafe name (can only be created outside the API).
      final unsafeDir = Directory(p.join(storage.projectsDirectory.path, 'bad.name'));
      await unsafeDir.create(recursive: true);
      await File(p.join(unsafeDir.path, 'project.json')).writeAsString('{}');
      // A loose file in the projects folder.
      await File(p.join(storage.projectsDirectory.path, 'notes.txt')).writeAsString('x');

      final ids = await storage.listProjectIds();
      expect(ids, ['p_real']);
    });

    test('returns an empty list before the root exists', () async {
      expect(await storage.listProjectIds(), isEmpty);
      expect(await storage.computeUsage(), StorageUsage.empty);
    });
  });

  group('computeUsage', () {
    test('sums project, media and thumbnail bytes without reading contents', () async {
      await storage.ensureProjectLayout('p_one');
      await storage.projectFile('p_one').writeAsString('{"a":1}'); // 7 bytes
      await File(p.join(storage.mediaDirectory('p_one').path, 'm_1.mp4')).writeAsBytes(List<int>.filled(1000, 1));
      await File(p.join(storage.mediaDirectory('p_one').path, 'm_2.jpg')).writeAsBytes(List<int>.filled(200, 2));
      await File(p.join(storage.thumbnailsDirectory('p_one').path, 'm_1.jpg')).writeAsBytes(List<int>.filled(50, 3));

      await storage.ensureProjectLayout('p_two');
      await storage.projectFile('p_two').writeAsString('{}'); // 2 bytes
      await File(p.join(storage.mediaDirectory('p_two').path, 'm_3.mp3')).writeAsBytes(List<int>.filled(500, 4));

      final usage = await storage.computeUsage();
      expect(usage.projectCount, 2);
      expect(usage.mediaFileCount, 3);
      expect(usage.mediaBytes, 1700);
      expect(usage.thumbnailFileCount, 1);
      expect(usage.thumbnailBytes, 50);
      expect(usage.projectsDirectoryBytes, 7 + 1000 + 200 + 50 + 2 + 500);

      final single = await storage.computeUsage(projectId: 'p_one');
      expect(single.projectCount, 1);
      expect(single.mediaFileCount, 2);
      expect(single.mediaBytes, 1200);
      expect(single.thumbnailBytes, 50);
      expect(single.projectsDirectoryBytes, 7 + 1000 + 200 + 50);

      expect(await storage.computeUsage(projectId: 'p_missing'), StorageUsage.empty);
    });

    test('ignores subfolders that are empty', () async {
      await storage.ensureProjectLayout('p_empty');
      final usage = await storage.computeUsage();
      expect(usage.projectCount, 1);
      expect(usage.projectsDirectoryBytes, 0);
      expect(usage.mediaFileCount, 0);
    });
  });

  group('deletion', () {
    test('deleteProject removes one project and leaves the others', () async {
      await storage.ensureProjectLayout('p_keep');
      await storage.ensureProjectLayout('p_drop');
      await File(p.join(storage.mediaDirectory('p_drop').path, 'm.mp4')).writeAsBytes([1, 2, 3]);

      await storage.deleteProject('p_drop');

      expect(await storage.projectDirectory('p_drop').exists(), isFalse);
      expect(await storage.projectDirectory('p_keep').exists(), isTrue);
      // Deleting a project that is already gone is not an error.
      await storage.deleteProject('p_drop');
    });

    test('deleteAll wipes every project folder but keeps the root', () async {
      await storage.ensureProjectLayout('p_a');
      await storage.ensureProjectLayout('p_b');
      await File(p.join(storage.mediaDirectory('p_a').path, 'm.mp4')).writeAsBytes([1]);

      await storage.deleteAll();

      expect(await storage.rootDirectory.exists(), isTrue);
      expect(await storage.projectsDirectory.exists(), isFalse);
      expect(await storage.listProjectIds(), isEmpty);
      expect((await storage.computeUsage()).projectsDirectoryBytes, 0);

      // Storage is usable again right after a wipe.
      await storage.ensureProjectLayout('p_new');
      expect(await storage.projectDirectory('p_new').exists(), isTrue);
    });
  });
}
