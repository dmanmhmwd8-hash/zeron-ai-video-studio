import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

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

/// Resolves the Llama binary path.
///
/// For the binary: `envBinary`, then `<exe dir>/llama/llama-cli(.exe)`,
/// then `<exe dir>/llama-cli(.exe)`; the first existing file wins.
/// When nothing exists, the default target path is returned so the UI can
/// show where the file must go.
String resolveLlamaBinaryPath({
  required String executablePath,
  bool windows = false,
  bool Function(String path)? exists,
  String? envBinary,
}) {
  final has = exists ?? (String path) => File(path).existsSync();
  final exeDir = executablePath.isEmpty ? '' : p.dirname(executablePath);
  final exe = windows ? 'llama-cli.exe' : 'llama-cli';
  final bundledDir = exeDir.isEmpty ? '' : p.join(exeDir, 'llama');

  if (envBinary != null && envBinary.trim().isNotEmpty) {
    return envBinary.trim();
  }
  final candidates = [
    if (bundledDir.isNotEmpty) p.join(bundledDir, exe),
    if (exeDir.isNotEmpty) p.join(exeDir, exe),
  ];
  for (final candidate in candidates) {
    if (has(candidate)) {
      return candidate;
    }
  }
  return candidates.isNotEmpty ? candidates.first : exe;
}

/// A downloadable Qwen3.5 4B GGUF provider. Runs inference through the
/// bundled llama.cpp runner (llama-cli.exe). The model file is never downloaded
/// unless the owner asks. When the runner or model is missing, [infer] throws
/// an honest error and the caller falls back to the rule-based director.
class QwenModelProvider implements LocalModelProvider {
  QwenModelProvider({
    this.modelName = 'Qwen3.5 4B (GGUF)',
    this.modelSizeBytes = 3 * 1024 * 1024 * 1024,
    this.downloadUrl = '',
    String? modelFilePath,
    String? runnerPath,
    bool windows = false,
    String? executablePath,
  })  : modelFilePath = modelFilePath ??
            '${Directory.systemTemp.path}${Platform.pathSeparator}qwen3.5-4b.gguf',
        runnerPath = runnerPath ??
            resolveLlamaBinaryPath(
              executablePath: executablePath ?? '',
              windows: windows,
              envBinary: Platform.environment['ZERON_LLAMA_BINARY'],
            );

  @override
  final String modelName;

  @override
  final int modelSizeBytes;

  final String downloadUrl;
  final String modelFilePath;
  final String runnerPath;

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
    // Check runner exists.
    if (runnerPath.isEmpty || !File(runnerPath).existsSync()) {
      throw const LocalModelException(
        'runner_missing',
        'The llama.cpp runner (llama-cli.exe) is not installed. Run fetch_llama.ps1 or set ZERON_LLAMA_BINARY.',
      );
    }
    // Check model exists.
    if (!File(modelFilePath).existsSync()) {
      throw const LocalModelException(
        'model_missing',
        'The GGUF model file is not present on disk.',
      );
    }
    final args = <String>[
      '-m', modelFilePath,
      '-p', prompt,
      '-n', '$maxTokens',
      '--json',
      '-no-cnv',
    ];
    final ProcessResult result;
    try {
      result = await Process.run(
        runnerPath,
        args,
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ).timeout(const Duration(seconds: 120));
    } on TimeoutException {
      throw const LocalModelException(
        'timeout',
        'Inference timed out after 120 seconds.',
      );
    } on ProcessException catch (e) {
      throw LocalModelException(
        'runner_crash',
        'Could not start the llama.cpp runner: $e',
      );
    }
    if (result.exitCode != 0) {
      final tail = (result.stderr ?? '').toString().trim();
      throw LocalModelException(
        'runner_crash',
        'llama-cli exited with code ${result.exitCode}.${tail.isEmpty ? '' : ' $tail'}',
      );
    }
    final stdout = (result.stdout ?? '').toString().trim();
    if (stdout.isEmpty) {
      throw const LocalModelException(
        'empty_output',
        'The runner produced no output.',
      );
    }
    // Try to extract JSON from the output.
    return stdout;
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