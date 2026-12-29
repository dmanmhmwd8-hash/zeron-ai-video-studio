import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:zeron_ai_video_studio/engines/cache/preview_cache.dart';

Uint8List bytes(int length, [int fill = 1]) => Uint8List.fromList(List<int>.filled(length, fill));

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('zeron_cache_test');
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  PreviewCache cache({int maxBytes = 1024, DateTime Function()? clock}) =>
      PreviewCache(directory: Directory('${root.path}/cache'), maxBytes: maxBytes, clock: clock);

  test('stores and returns bytes; a missing key returns null', () async {
    final c = cache();
    expect(await c.get('missing'), isNull);
    await c.put('frame|video.bin|1000|80x60', [1, 2, 3, 4]);
    expect(await c.get('frame|video.bin|1000|80x60'), [1, 2, 3, 4]);
    expect(await c.entryCount(), 1);
    expect(await c.sizeBytes(), 4);
  });

  test('keys with paths, colons and unicode map to safe file names', () async {
    final c = cache();
    const key = r'C:\Users\علي\Videos\clip: 01|1500|160x90';
    await c.put(key, [9, 8, 7]);
    final files = Directory('${root.path}/cache').listSync().whereType<File>().toList();
    expect(files, hasLength(1));
    expect(files.single.path.split(Platform.pathSeparator).last, PreviewCache.fileNameForKey(key));
    expect(await c.get(key), [9, 8, 7]);
  });

  test('writing the same key replaces the bytes', () async {
    final c = cache();
    await c.put('k', [1, 1, 1]);
    await c.put('k', [2, 2]);
    expect(await c.get('k'), [2, 2]);
    expect(await c.sizeBytes(), 2);
  });

  test('evicts the least recently used entry when the limit is exceeded', () async {
    var now = DateTime.utc(2026, 1, 1, 12);
    final c = cache(maxBytes: 250, clock: () => now);

    await c.put('a', bytes(100));
    now = now.add(const Duration(seconds: 1));
    await c.put('b', bytes(100));
    now = now.add(const Duration(seconds: 1));
    // Reading "a" makes it the most recently used entry.
    expect(await c.get('a'), isNotNull);
    now = now.add(const Duration(seconds: 1));
    await c.put('c', bytes(100));

    expect(await c.get('b'), isNull, reason: 'b was the oldest and 300 > 250 bytes');
    expect(await c.get('a'), isNotNull);
    expect(await c.get('c'), isNotNull);
    expect(await c.sizeBytes(), 200);
    expect(await c.sizeBytes() <= 250, isTrue);
  });

  test('evicts several old entries down to 90% of the limit', () async {
    var now = DateTime.utc(2026, 1, 1, 12);
    final c = cache(maxBytes: 1000, clock: () => now);
    for (var i = 0; i < 9; i++) {
      now = now.add(const Duration(seconds: 1));
      await c.put('k$i', bytes(100));
    }
    expect(await c.sizeBytes(), 900);
    now = now.add(const Duration(seconds: 1));
    await c.put('k9', bytes(500));
    // 900 + 500 = 1400 > 1000: evict oldest (k0, k1, k2, k3 = 400 bytes) -> 1000 <= 1000? 1000 exactly fits; evict until <= 900: k4 as well -> 900.
    expect(await c.sizeBytes() <= 900, isTrue);
    expect(await c.get('k0'), isNull);
    expect(await c.get('k9'), isNotNull);
    expect(await c.get('k5'), isNotNull);
  });

  test('does not store an entry larger than 90% of the cache', () async {
    final c = cache(maxBytes: 100);
    await c.put('big', bytes(95));
    expect(await c.get('big'), isNull);
    await c.put('fits', bytes(90));
    expect(await c.get('fits'), isNotNull);
  });

  test('remove, clear and size reporting', () async {
    final c = cache();
    await c.put('a', bytes(10));
    await c.put('b', bytes(20));
    await c.remove('a');
    expect(await c.get('a'), isNull);
    expect(await c.get('b'), isNotNull);
    expect(await c.sizeBytes(), 20);
    await c.clear();
    expect(await c.get('b'), isNull);
    expect(await c.entryCount(), 0);
    expect(await c.sizeBytes(), 0);
    // The cache works again after clear.
    await c.put('c', bytes(5));
    expect(await c.get('c'), isNotNull);
  });

  test('concurrent puts are serialized and all land on disk', () async {
    final c = cache(maxBytes: 64 * 1024);
    await Future.wait([
      for (var i = 0; i < 30; i++) c.put('k$i', bytes(100, i)),
    ]);
    expect(await c.entryCount(), 30);
    expect(await c.get('k17'), bytes(100, 17));
    expect(await c.sizeBytes(), 3000);
  });

  test('leftover temporary files are cleaned during eviction', () async {
    final c = cache(maxBytes: 60);
    final dir = Directory('${root.path}/cache')..createSync(recursive: true);
    File('${dir.path}/stale.bin.tmp').writeAsBytesSync([1, 2, 3]);
    await c.put('a', bytes(50));
    await c.put('b', bytes(50));
    expect(File('${dir.path}/stale.bin.tmp').existsSync(), isFalse);
  });
}
