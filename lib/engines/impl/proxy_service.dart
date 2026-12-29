import 'dart:io';

import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/impl/transcode_job.dart';
import 'package:zeron_ai_video_studio/engines/media_processing_engine.dart';
import 'package:zeron_ai_video_studio/engines/preview/proxy_policy.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';

/// Which file the preview player should open for one media source.
class ProxyResolution {
  const ProxyResolution({required this.path, required this.isProxy});

  /// Absolute path of the file to play: the proxy or the original.
  final String path;

  /// True when [path] is the generated low-resolution proxy.
  final bool isProxy;
}

/// Creates and caches low-resolution preview proxies for heavy sources.
///
/// A proxy is generated once, stored in the project folder (the path comes
/// from [proxyPathFor]) and reused afterwards. Sources that are not above the
/// [ProxyPolicy] thresholds play from the original file. Concurrent requests
/// for the same source share one generation job.
class ProxyService {
  ProxyService({
    required this.processing,
    required this.proxyPathFor,
    this.policy = const ProxyPolicy(),
  });

  final MediaProcessingEngine processing;
  final String Function(String projectId, String mediaId) proxyPathFor;
  final ProxyPolicy policy;

  final Map<String, Future<ProxyResolution>> _inFlight = {};
  final Map<String, ProxyResolution> _resolved = {};

  /// True when the source will play from a proxy (or must generate one).
  bool needsProxy(MediaSource source) => policy.sourceNeedsProxy(source);

  /// Returns the resolution found by the last [resolve] call, if any.
  ProxyResolution? lastResolution(String projectId, MediaSource source) =>
      _resolved['$projectId|${source.id}'];

  /// Resolves the preview file for [source].
  ///
  /// * Not above the policy thresholds: returns [originalPath] with
  ///   `isProxy: false`.
  /// * A proxy already exists in the project folder: returns it.
  /// * Otherwise generates the proxy (one job per source), then returns it.
  ///
  /// Throws [EngineException] with code `proxy_failed` when generation fails;
  /// callers should fall back to [originalPath] and may retry later.
  Future<ProxyResolution> resolve({
    required String projectId,
    required MediaSource source,
    required String originalPath,
  }) {
    final key = '$projectId|${source.id}';
    final running = _inFlight[key];
    if (running != null) return running;
    final future = _resolve(key, projectId, source, originalPath);
    _inFlight[key] = future;
    future.whenComplete(() => _inFlight.remove(key));
    return future;
  }

  Future<ProxyResolution> _resolve(
    String key,
    String projectId,
    MediaSource source,
    String originalPath,
  ) async {
    if (!policy.sourceNeedsProxy(source)) {
      final resolution = ProxyResolution(path: originalPath, isProxy: false);
      _resolved[key] = resolution;
      return resolution;
    }
    final proxyPath = proxyPathFor(projectId, source.id);
    final file = File(proxyPath);
    if (await file.exists() && await file.length() > 0) {
      final resolution = ProxyResolution(path: proxyPath, isProxy: true);
      _resolved[key] = resolution;
      return resolution;
    }
    final TranscodeJob job = processing.startTranscode(
      TranscodeRequest(
        inputPath: originalPath,
        outputPath: proxyPath,
        includeVideo: true,
        includeAudio: source.hasAudio,
        hasAudio: source.hasAudio,
        maxEdge: policy.proxyMaxEdge,
        videoBitrateKbps: policy.proxyVideoBitrateKbps,
        audioBitrateKbps: policy.proxyAudioBitrateKbps,
        crf: 28,
      ),
    );
    final result = await job.done;
    if (result.isSuccess && await file.exists() && await file.length() > 0) {
      final resolution = ProxyResolution(path: proxyPath, isProxy: true);
      _resolved[key] = resolution;
      return resolution;
    }
    throw EngineException('proxy_failed', result.errorMessage ?? 'Proxy generation failed.');
  }

  /// Forgets the cached resolution and deletes the proxy file, for example
  /// when the media is removed from the project.
  Future<void> invalidate(String projectId, String mediaId) async {
    final key = '$projectId|$mediaId';
    _resolved.remove(key);
    final path = proxyPathFor(projectId, mediaId);
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Best effort cleanup.
    }
  }

  /// Forgets all in-memory resolutions (files on disk stay).
  void resetCache() {
    _resolved.clear();
  }
}
