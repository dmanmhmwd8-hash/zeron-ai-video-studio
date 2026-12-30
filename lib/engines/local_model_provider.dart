import 'dart:async';
import 'dart:io';

enum ModelDevice { gpu, cpu }

class ModelRuntime {
  ModelRuntime._();
  static final ModelRuntime instance = ModelRuntime._();

  LocalModelProvider? _loaded;
  ModelDevice _device = ModelDevice.cpu;
  bool _gpuAvailable = false;

  LocalModelProvider? get loadedProvider => _loaded;
  ModelDevice get device => _device;
  bool get gpuAvailable => _gpuAvailable;

  void setGpuAvailable(bool value) => _gpuAvailable = value;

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
    } catch (_) {}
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

abstract interface class LocalModelProvider {
  String get modelName;
  int get modelSizeBytes;
  Future<bool> isAvailable();
  Future<bool> load();
  Future<void> unload();
  Future<String> infer(String prompt, {int maxTokens = 1024});
  Stream<ModelDownloadProgress> downloadModel();
  Future<void> cancelDownload();
}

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
  Stream<ModelDownloadProgress> downloadModel() async* {}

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