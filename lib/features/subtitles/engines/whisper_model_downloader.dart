import 'dart:io';

import 'package:path/path.dart' as p;

/// Downloads the Whisper ggml model file from Hugging Face. Returns the
/// absolute path of the model file once it is on disk.
///
/// The download is best-effort: a missing network or a blocked host leaves
/// the model unavailable and the app continues without speech-to-text.
class WhisperModelDownloader {
  const WhisperModelDownloader({this.modelUrl, this.targetDirectory});

  final String? modelUrl;
  final String? targetDirectory;

  static const String defaultModelUrl =
      'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.en.bin';

  String resolveTargetPath() {
    final dir = targetDirectory ?? p.join(Directory.current.path, 'whisper');
    return p.join(dir, 'ggml-base.en.bin');
  }

  Future<String?> download({void Function(double progress)? onProgress}) async {
    // Best-effort download; returns null on any failure.
    try {
      final client = HttpClient();
      final url = modelUrl ?? defaultModelUrl;
      final request = await client.getUrl(Uri.parse(url));
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) return null;
      final targetPath = resolveTargetPath();
      await Directory(p.dirname(targetPath)).create(recursive: true);
      final file = File(targetPath);
      final sink = file.openWrite();
      var received = 0;
      final total = response.contentLength;
      await for (final chunk in response) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) onProgress?.call(received / total);
      }
      await sink.close();
      client.close();
      return targetPath;
    } catch (_) {
      return null;
    }
  }
}
