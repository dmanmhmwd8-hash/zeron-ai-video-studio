import 'dart:async';
import 'dart:io';

/// Device the model runs on.
enum ModelDevice { gpu, cpu }

/// Tracks which model is loaded and on which device, so only one model is on
/// the GPU at a time. Falls back to CPU when VRAM is short.
class ModelRuntime {
  ModelRuntime._();
  static final ModelRuntime instance = ModelRuntime._();

  LocalModelProvider? _loaded;
  ModelDevice _device = ModelDevice.cpu;
  bool _gpuAvailable = false;

  LocalModelProvider? get loadedProvider => _loaded;
  ModelDevice get device => _device;
  bool get gpuAvailable => _gpuAvailable;

  /// Sets whether a GPU is available. Honest default is false; the owner or a
  /// platform probe can flip it.
  void setGpuAvailable(bool value) => _gpuAvailable = value;

  /// Loads [provider], unloading any previously loaded model first.
  /// Tries GPU first when available, falls back to CPU on failure.
  Future<bool> load(LocalModelProvider provider) async {
    if (_loaded != null && _loaded != provider) {
      await _loaded!.unload();
      _loaded = null;
    }
    final wantsGpu = _gpuAvailable;
    try {
      if (wantsGpu) {
        _device = ModelDevice.gpu;
        final ok = await provider.load();
        if (ok) {
          _loaded = provider;
          return true;
        }
      }
    } catch (_) {
      // Fall through to CPU.
    }
    _device = ModelDevice.cpu;
    try {
      final ok = await provider.load();
      if (ok) {
        _loaded = provider;
        return true;
      }
    } catch (_) {}
    _loaded = null;
    return false;
  }

  Future<void> unload() async {
    if (_loaded != null) {
      await _loaded!.unload();
      _loaded = null;
    }
  }
}

/// A downloadable Qwen3.5 4B GGUF provider. The model file is never downloaded
/// unless the owner asks. Inference is not wired in this build: when the file
/// is present, [infer] reports that the native runtime is missing instead of
/// guessing.
class QwenModelProvider implements LocalModelProvider {
  QwenModelProvider({
    this.modelName = 'Qwen3.5 4B (GGUF)',
    this.modelSizeBytes = 3 * 1024 * 1024 * 1024,
    this.downloadUrl = '',
    String? modelFilePath,
  }) : modelFilePath = modelFilePath ??
            '${Directory.systemTemp.path}${Platform.pathSeparator}qwen3.5-4b.gguf';

  @override
  final String modelName;

  @override
  final int modelSizeBytes;

  final String downloadUrl;
  final String modelFilePath;

  bool _loaded = false;
  bool _cancelled = false;

  File get _file => File(modelFilePath);

  @override
  Future<bool> isAvailable() async => _file.existsSync();

  @override
  Future<bool> load() async {
    if (!await isAvailable()) return false;
    _loaded = true;
    return true;
  }

  @override
  Future<void> unload() async {
    _loaded = false;
  }

  @override
  Future<String> infer(String prompt, {int maxTokens = 1024}) async {
    if (!_loaded) {
      throw const LocalModelException('model_unavailable', 'No local model loaded.');
    }
    throw const LocalModelException(
      'inference_unavailable',
      'The model file is present but the native GGUF runtime is not bundled in this build, so inference cannot run.',
    );
  }

  @override
  Stream<ModelDownloadProgress> downloadModel() async* {
    _cancelled = false;
    if (downloadUrl.trim().isEmpty) {
      // No URL configured: nothing to download. Stay honest.
      return;
    }
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse(downloadUrl));
      final response = await request.close();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw const LocalModelException('download_failed', 'Download failed.');
      }
      final total = response.contentLength > 0 ? response.contentLength : modelSizeBytes;
      final sink = _file.openWrite();
      var received = 0;
      await for (final chunk in response) {
        if (_cancelled) {
          await sink.close();
          try {
            if (_file.existsSync()) await _file.delete();
          } catch (_) {}
          return;
        }
        sink.add(chunk);
        received += chunk.length;
        yield ModelDownloadProgress(
          receivedBytes: received,
          totalBytes: total,
          fraction: total > 0 ? (received / total).clamp(0.0, 1.0) : 0,
        );
      }
      await sink.flush();
      await sink.close();
      yield ModelDownloadProgress(
        receivedBytes: total,
        totalBytes: total,
        fraction: 1,
        stage: 'complete',
      );
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<void> cancelDownload() async {
    _cancelled = true;
  }
}


class ModelDownloadProgress {
  const ModelDownloadProgress({
    required this.receivedBytes,
    required this.totalBytes,
    required this.fraction,
    this.stage = 'downloading',
  });

  final int receivedBytes;
  final int totalBytes;
  final double fraction;
  final String stage;

  bool get isComplete => totalBytes > 0 && receivedBytes >= totalBytes;
}

/// Abstraction over a local llama.cpp-style runtime. Implementations load a
/// GGUF model from disk, run inference, and report whether they are ready.
///
/// The default implementation is a no-op stub: the model file is never
/// downloaded automatically. The owner must explicitly request a download
/// (with consent) before [isAvailable] becomes true.
abstract interface class LocalModelProvider {
  /// Human-readable model name, e.g. "Qwen3.5 4B (GGUF)".
  String get modelName;

  /// Approximate size in bytes.
  int get modelSizeBytes;

  /// Whether the model file is present on disk and loadable.
  Future<bool> isAvailable();

  /// Loads the model into memory. Returns true on success.
  Future<bool> load();

  /// Unloads the model to free VRAM/RAM.
  Future<void> unload();

  /// Runs inference with the given prompt and returns the raw text.
  /// Throws on OOM / timeout.
  Future<String> infer(String prompt, {int maxTokens = 1024});

  /// Downloads the model with consent. Yields progress. Caller must obtain
  /// explicit owner consent before calling.
  Stream<ModelDownloadProgress> downloadModel();

  /// Cancels an in-flight download.
  Future<void> cancelDownload();
}

/// A no-op provider used when no model runtime is wired up (tests, CI).
/// Always reports unavailable; never downloads.
class UnavailableModelProvider implements LocalModelProvider {
  const UnavailableModelProvider({this.modelName = 'Qwen3.5 4B (GGUF)'});

  @override
  final String modelName;

  @override
  int get modelSizeBytes => 3 * 1024 * 1024 * 1024;

  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<bool> load() async => false;

  @override
  Future<void> unload() async {}

  @override
  Future<String> infer(String prompt, {int maxTokens = 1024}) async {
    throw const LocalModelException('model_unavailable', 'No local model available.');
  }

  @override
  Stream<ModelDownloadProgress> downloadModel() async* {
    // No-op: never downloads without a real runtime.
  }

  @override
  Future<void> cancelDownload() async {}
}

class LocalModelException implements Exception {
  const LocalModelException(this.code, this.message);
  final String code;
  final String message;
  @override
  String toString() => 'LocalModelException($code): $message';
}