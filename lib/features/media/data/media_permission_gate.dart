import 'dart:io';

import 'package:permission_handler/permission_handler.dart';

import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';

/// Normalized access state for a media permission.
enum MediaAccessStatus {
  granted,
  limited,
  denied,
  permanentlyDenied,
  restricted,
  notDetermined,
}

extension MediaAccessStatusX on MediaAccessStatus {
  /// True when files of this type can be imported right now.
  bool get allowsImport =>
      this == MediaAccessStatus.granted || this == MediaAccessStatus.limited;
}

/// Asks the operating system for access to media libraries and reports the
/// current state. Kept behind an interface so the UI and tests do not depend
/// on the `permission_handler` plugin.
abstract interface class MediaPermissionGate {
  Future<MediaAccessStatus> checkAccess(MediaType type);

  /// Shows the system permission dialog when the OS allows it.
  Future<MediaAccessStatus> requestAccess(MediaType type);

  /// Opens this app's page in the system settings.
  Future<bool> openSystemSettings();
}

/// Real gate backed by `permission_handler`.
///
/// * Android 13+: READ_MEDIA_VIDEO / READ_MEDIA_IMAGES / READ_MEDIA_AUDIO.
/// * Android 12 and older: the plugin maps the same calls to
///   READ_EXTERNAL_STORAGE, declared with `maxSdkVersion="32"`.
/// * iOS: photo library access for videos and images, media library access
///   for audio. Both usage texts are in `Info.plist`.
class PermissionHandlerMediaPermissionGate implements MediaPermissionGate {
  const PermissionHandlerMediaPermissionGate();

  Permission _permissionFor(MediaType type) {
    if (Platform.isAndroid) {
      return switch (type) {
        MediaType.video => Permission.videos,
        MediaType.image => Permission.photos,
        MediaType.audio => Permission.audio,
      };
    }
    return switch (type) {
      MediaType.video || MediaType.image => Permission.photos,
      MediaType.audio => Permission.audio,
    };
  }

  MediaAccessStatus _map(PermissionStatus status) {
    return switch (status) {
      PermissionStatus.granted => MediaAccessStatus.granted,
      PermissionStatus.limited => MediaAccessStatus.limited,
      PermissionStatus.denied => MediaAccessStatus.denied,
      PermissionStatus.permanentlyDenied => MediaAccessStatus.permanentlyDenied,
      PermissionStatus.restricted => MediaAccessStatus.restricted,
      _ => MediaAccessStatus.denied,
    };
  }

  @override
  Future<MediaAccessStatus> requestAccess(MediaType type) async {
    // Desktop platforms (Windows, Linux, macOS) have no runtime media
    // permission: the file picker itself mediates access. Going through
    // permission_handler there can report "denied" and block imports even
    // though the user picked a file, so grant access directly on desktop.
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      return MediaAccessStatus.granted;
    }
    try {
      return _map(await _permissionFor(type).request());
    } catch (_) {
      return MediaAccessStatus.denied;
    }
  }

  @override
  Future<MediaAccessStatus> checkAccess(MediaType type) async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      return MediaAccessStatus.granted;
    }
    try {
      return _map(await _permissionFor(type).status);
    } catch (_) {
      return MediaAccessStatus.notDetermined;
    }
  }

  @override
  Future<bool> openSystemSettings() async {
    try {
      return await openAppSettings();
    } catch (_) {
      return false;
    }
  }
}
