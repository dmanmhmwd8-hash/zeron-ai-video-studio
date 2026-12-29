import 'dart:async';

/// A chunk of download progress reported by [LocalModelProvider.downloadModel].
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