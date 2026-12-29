import 'dart:io';

import 'package:zeron_ai_video_studio/engines/engine_types.dart';

/// Downloads a Whisper model file from [url] to [destination].
///
/// This runs only when the user presses the explicit "download model" action
/// in the subtitle screen. The file is written to `<destination>.part` first
/// and renamed when complete, so a broken download never looks installed.
Future<void> downloadWhisperModel({
  required String url,
  required String destination,
  void Function(int receivedBytes, int totalBytes)? onProgress,
  HttpClient Function()? clientFactory,
}) async {
  final client = (clientFactory ?? HttpClient.new)();
  try {
    final HttpClientResponse response;
    try {
      final request = await client.getUrl(Uri.parse(url));
      response = await request.close();
    } on Exception catch (error) {
      throw EngineException('model_download_failed', 'Could not download the model: $error', cause: error);
    }
    if (response.statusCode != HttpStatus.ok) {
      throw EngineException('model_download_failed', 'The model server answered HTTP ${response.statusCode}.');
    }
    final total = response.contentLength;
    final part = File('$destination.part');
    await part.parent.create(recursive: true);
    final sink = part.openWrite();
    var received = 0;
    try {
      await for (final chunk in response) {
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
      await sink.flush();
      await sink.close();
    } catch (error) {
      try {
        await sink.close();
      } catch (_) {}
      throw EngineException('model_download_failed', 'The download stopped early: $error', cause: error);
    }
    if (total > 0 && received < total) {
      throw EngineException('model_download_failed', 'The download stopped early ($received of $total bytes).');
    }
    final target = File(destination);
    if (await target.exists()) await target.delete();
    await part.rename(destination);
  } finally {
    client.close(force: true);
  }
}
