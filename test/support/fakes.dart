import 'dart:io';
import 'dart:typed_data';

import 'package:zeron_ai_video_studio/features/media/data/media_permission_gate.dart';
import 'package:zeron_ai_video_studio/features/media/data/media_picker.dart';
import 'package:zeron_ai_video_studio/features/media/domain/picked_media_file.dart';
import 'package:zeron_ai_video_studio/features/media/probe/media_prober.dart';
import 'package:zeron_ai_video_studio/features/media/thumbnails/thumbnail_generator.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';

/// Scriptable permission gate.
class FakePermissionGate implements MediaPermissionGate {
  FakePermissionGate({
    this.requestResult = MediaAccessStatus.granted,
    Map<MediaType, MediaAccessStatus>? checkResults,
  }) : _checkResults = checkResults ?? {};

  MediaAccessStatus requestResult;
  final Map<MediaType, MediaAccessStatus> _checkResults;
  final List<MediaType> requestedTypes = [];
  int openSettingsCalls = 0;

  @override
  Future<MediaAccessStatus> checkAccess(MediaType type) async =>
      _checkResults[type] ?? MediaAccessStatus.granted;

  @override
  Future<MediaAccessStatus> requestAccess(MediaType type) async {
    requestedTypes.add(type);
    return requestResult;
  }

  @override
  Future<bool> openSystemSettings() async {
    openSettingsCalls++;
    return true;
  }
}

/// Scriptable media picker.
class FakeMediaPicker implements MediaPicker {
  final Map<MediaType, List<PickedMediaFile>> results = {};
  final Map<MediaType, Object> errors = {};
  final List<MediaType> calls = [];

  @override
  Future<List<PickedMediaFile>> pick(MediaType type) async {
    calls.add(type);
    final error = errors[type];
    if (error != null) throw error;
    return results[type] ?? const [];
  }
}

/// Prober that returns canned metadata based on the file extension.
class FakeMediaProber implements MediaProber {
  FakeMediaProber({
    Map<String, MediaProbeResult>? results,
    this.defaultResult = const MediaProbeResult(),
    this.throwForExtensions = const {},
  }) : results = results ?? {};

  final Map<String, MediaProbeResult> results;
  final MediaProbeResult defaultResult;
  final Set<String> throwForExtensions;
  final List<String> probedPaths = [];

  @override
  Future<MediaProbeResult> probe(String filePath, MediaType type) async {
    probedPaths.add(filePath);
    final extension = filePath.contains('.') ? filePath.split('.').last.toLowerCase() : '';
    if (throwForExtensions.contains(extension)) {
      throw const FormatException('probe failed');
    }
    return results[extension] ?? defaultResult;
  }
}

/// Thumbnail generator that writes a tiny valid PNG (so the UI can decode it)
/// for the types in [supportedTypes].
class FakeThumbnailGenerator implements ThumbnailGenerator {
  FakeThumbnailGenerator({this.supportedTypes = const {MediaType.video, MediaType.image}});

  final Set<MediaType> supportedTypes;
  final List<String> calls = [];

  @override
  Future<File?> generate({
    required String sourcePath,
    required MediaType type,
    required File destination,
  }) async {
    calls.add(sourcePath);
    if (!supportedTypes.contains(type)) return null;
    await destination.parent.create(recursive: true);
    await destination.writeAsBytes(onePixelPng, flush: true);
    return destination;
  }
}

/// A valid 1x1 transparent PNG.
final Uint8List onePixelPng = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, //
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, //
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, //
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, //
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, //
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, //
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, //
  0x42, 0x60, 0x82,
]);

/// Picked file backed by a real temporary file.
PickedMediaFile pickedFromFile(File file, {String? name}) {
  return PickedMediaFile(
    name: name ?? file.uri.pathSegments.last,
    localPath: file.path,
    sizeBytes: file.lengthSync(),
    openRead: file.openRead,
  );
}

/// Picked file that only exposes a byte stream, like an Android content URI.
PickedMediaFile pickedFromStream(String name, List<int> bytes) {
  return PickedMediaFile(
    name: name,
    sizeBytes: bytes.length,
    openRead: () => Stream<List<int>>.value(bytes),
  );
}
