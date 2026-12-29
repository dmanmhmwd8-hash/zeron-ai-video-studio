import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'package:zeron_ai_video_studio/engines/cache/preview_cache.dart';
import 'package:zeron_ai_video_studio/engines/media_processing_engine.dart';

/// Size of one timeline filmstrip tile in the cache, in pixels.
const int tileRequestWidth = 96;
const int tileRequestHeight = 54;

/// Time bucket for tile cache keys. Source times are rounded down to this
/// step so neighbouring tiles and zoom levels share cached frames.
const int tileSourceBucketMs = 250;

/// Cache key of one filmstrip tile.
String tileKeyFor({required String mediaId, required int sourceBucketMs, required int width, required int height}) =>
    'tile|$mediaId|$sourceBucketMs|${width}x$height';

/// Rounds a raw source time to the tile cache bucket. Still images always use
/// bucket 0. [maxSourceMs] clamps the time into the source (the last usable
/// millisecond of the clip's source range).
int tileSourceBucket(int rawSourceMs, {required bool stillImage, int? maxSourceMs}) {
  if (stillImage) return 0;
  var t = rawSourceMs < 0 ? 0 : rawSourceMs;
  if (maxSourceMs != null && maxSourceMs >= 0 && t > maxSourceMs) t = maxSourceMs;
  return (t ~/ tileSourceBucketMs) * tileSourceBucketMs;
}

/// Holds decoded filmstrip tiles and waveform peaks for the timeline.
///
/// * Tiles: encoded JPEG bytes come from the disk [PreviewCache] (keyed by
///   media, source time bucket and size). On a miss, FFmpeg extracts the frame
///   off the UI isolate and the bytes are cached. Decoded `ui.Image`s are kept
///   in a bounded in-memory LRU so scrolling does not decode again.
/// * Waveforms: peaks are computed by FFmpeg and the peak-reduction isolate,
///   then stored as JSON in the waveform [PreviewCache] and kept in memory per
///   media id.
///
/// Listeners are notified when new tiles or waveforms become ready, so the
/// timeline painter can repaint without rebuilding the widget tree.
class EditorMediaCache extends ChangeNotifier {
  EditorMediaCache({
    required this.processing,
    required this.previewCache,
    required this.waveformCache,
    this.maxDecodedImages = 96,
    this.waveformBuckets = 160,
  });

  final MediaProcessingEngine processing;

  /// Disk cache for encoded tile frames.
  final PreviewCache previewCache;

  /// Disk cache for waveform peak JSON.
  final PreviewCache waveformCache;
  final int maxDecodedImages;
  final int waveformBuckets;

  final LinkedHashMap<String, ui.Image> _images = LinkedHashMap();
  final Map<String, List<double>> _waveforms = {};
  final Map<String, int> _waveformDurationMs = {};
  final Set<String> _loadingTiles = {};
  final Set<String> _failedTiles = {};
  final Set<String> _loadingWaveforms = {};
  final Set<String> _failedWaveforms = {};
  bool _disposed = false;

  /// Decoded tile for [key], or null while it is loading. A hit refreshes the
  /// LRU position. The caller must not dispose the returned image.
  ui.Image? imageFor(String key) {
    final image = _images.remove(key);
    if (image == null) return null;
    _images[key] = image;
    return image;
  }

  /// Peaks for [mediaId] in 0..1, or null while loading or unavailable.
  List<double>? waveformFor(String mediaId) => _waveforms[mediaId];

  bool hasWaveform(String mediaId) => _waveforms.containsKey(mediaId);

  int? waveformDurationMsFor(String mediaId) => _waveformDurationMs[mediaId];

  /// Number of decoded images currently held in memory.
  int get decodedImageCount => _images.length;

  /// Number of waveforms held in memory.
  int get waveformCount => _waveforms.length;

  /// Requests one filmstrip tile. Safe to call on every build: cached,
  /// loading and failed keys return immediately.
  Future<void> requestTile({
    required String mediaId,
    required String filePath,
    required int rawSourceMs,
    int? maxSourceMs,
    required bool stillImage,
    int width = tileRequestWidth,
    int height = tileRequestHeight,
  }) async {
    if (_disposed) return;
    final bucket = tileSourceBucket(rawSourceMs, stillImage: stillImage, maxSourceMs: maxSourceMs);
    final key = tileKeyFor(mediaId: mediaId, sourceBucketMs: bucket, width: width, height: height);
    if (_images.containsKey(key) || _loadingTiles.contains(key) || _failedTiles.contains(key)) return;
    _loadingTiles.add(key);
    try {
      Uint8List? bytes = await previewCache.get(key);
      if (bytes == null || bytes.isEmpty) {
        final frame = await processing.extractFrame(
          filePath: filePath,
          // FFmpeg cannot seek an image input; still images always decode
          // from the beginning, which is the same picture at any time.
          timeMs: stillImage ? 0 : bucket,
          width: width,
          height: height,
        );
        bytes = frame.bytes;
        await previewCache.put(key, bytes);
      }
      if (_disposed) return;
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: width, targetHeight: height);
      final frameInfo = await codec.getNextFrame();
      codec.dispose();
      if (_disposed) {
        frameInfo.image.dispose();
        return;
      }
      _storeImage(key, frameInfo.image);
      _safeNotify();
    } catch (_) {
      _failedTiles.add(key);
    } finally {
      _loadingTiles.remove(key);
    }
  }

  void _storeImage(String key, ui.Image image) {
    _images.remove(key)?.dispose();
    _images[key] = image;
    while (_images.length > maxDecodedImages) {
      final oldest = _images.keys.first;
      _images.remove(oldest)?.dispose();
    }
  }

  /// Requests waveform peaks for one audio or video source.
  Future<void> requestWaveform({
    required String mediaId,
    required String filePath,
    int? durationMs,
  }) async {
    if (_disposed) return;
    if (_waveforms.containsKey(mediaId) || _loadingWaveforms.contains(mediaId) || _failedWaveforms.contains(mediaId)) {
      return;
    }
    _loadingWaveforms.add(mediaId);
    final cacheKey = 'waveform|$mediaId|${durationMs ?? 0}|$waveformBuckets';
    try {
      final cached = await waveformCache.get(cacheKey);
      if (cached != null && cached.isNotEmpty) {
        final decoded = jsonDecode(utf8.decode(cached));
        if (decoded is Map && decoded['peaks'] is List) {
          final peaks = <double>[
            for (final value in decoded['peaks'] as List)
              if (value is num) value.toDouble().clamp(0.0, 1.0),
          ];
          if (peaks.isNotEmpty) {
            if (_disposed) return;
            _waveforms[mediaId] = peaks;
            _waveformDurationMs[mediaId] = (decoded['durationMs'] as num?)?.round() ?? durationMs ?? 0;
            _safeNotify();
            return;
          }
        }
      }
      final result = await processing.extractWaveform(filePath: filePath, buckets: waveformBuckets);
      if (_disposed) return;
      _waveforms[mediaId] = List<double>.from(result.peaks);
      _waveformDurationMs[mediaId] = result.durationMs;
      await waveformCache.put(
        cacheKey,
        utf8.encode(
          jsonEncode({'durationMs': result.durationMs, 'sampleRate': result.sampleRate, 'peaks': result.peaks}),
        ),
      );
      _safeNotify();
    } catch (_) {
      _failedWaveforms.add(mediaId);
    } finally {
      _loadingWaveforms.remove(mediaId);
    }
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final image in _images.values) {
      image.dispose();
    }
    _images.clear();
    super.dispose();
  }
}
