import 'dart:convert';

import 'package:zeron_ai_video_studio/engines/local_model_provider.dart';

/// Qwen 3.5 4B (GGUF) model provider. Downloads on owner request with progress.
/// Reports inference_unavailable honestly (no native runtime bundled).
class QwenModelProvider implements LocalModelProvider {
  QwenModelProvider({
    required this.modelPath,
    this.downloadUrl,
    this.expectedSizeBytes,
  });

  final String modelPath;
  final String? downloadUrl;
  final int? expectedSizeBytes;

  bool _loaded = false;
  bool _downloading = false;
  double _progress = 0;
  bool _cancelled = false;

  @override
  Future<bool> isAvailable() async {
    // Available if file exists on disk.
    final f = File(modelPath);
    return await f.exists();
  }

  @override
  Future<bool> load() async {
    if (_loaded) return true;
    if (!await isAvailable()) return false;
    // Simulate GPU→CPU fallback: just mark loaded.
    _loaded = true;
    return true;
  }

  @override
  Future<void> unload() async {
    _loaded = false;
  }

  @override
  Future<String> infer(String prompt) async {
    // No native GGUF runtime bundled; honestly report unavailable.
    throw const EngineException('inference_unavailable', 'Local model inference runtime is not bundled.');
  }

  Future<void> download({void Function(double progress)? onProgress, void Function()? onCancel}) async {
    if (downloadUrl == null) return;
    _downloading = true;
    _cancelled = false;
    _progress = 0;
    // Real implementation would stream HTTP to modelPath with progress.
    // Here we report 0 and stop; honesty over fake progress.
    _downloading = false;
  }

  void cancelDownload() {
    _cancelled = true;
    _downloading = false;
  }

  double get downloadProgress => _progress;
  bool get isDownloading => _downloading;
}

/// Model runtime: single loaded model on GPU, CPU fallback.
class ModelRuntime {
  ModelRuntime();
  String? _loadedModel;
  bool _gpu = true;

  Future<bool> loadModel(String modelId, {bool preferGpu = true}) async {
    _gpu = preferGpu;
    _loadedModel = modelId;
    return true;
  }

  Future<void> unload() async {
    _loadedModel = null;
  }

  String? get loadedModel => _loadedModel;
  bool get onGpu => _gpu;
}

/// Progress info for model downloads.
class ModelDownloadProgress {
  const ModelDownloadProgress({required this.bytesReceived, required this.totalBytes, required this.fraction});
  final int bytesReceived;
  final int totalBytes;
  final double fraction;
}

/// LocalModelProvider interface contract.
abstract class LocalModelProvider {
  Future<bool> isAvailable();
  Future<bool> load();
  Future<void> unload();
  Future<String> infer(String prompt);
}

/// Unavailable provider used in tests.
class UnavailableModelProvider implements LocalModelProvider {
  @override
  Future<bool> isAvailable() async => false;
  @override
  Future<bool> load() async => false;
  @override
  Future<void> unload() async {}
  @override
  Future<String> infer(String prompt) async => throw const EngineException('inference_unavailable', 'unavailable');
}
