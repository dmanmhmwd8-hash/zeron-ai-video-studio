import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/features/generative/domain/generative_models.dart';

/// Optional cloud adapter. It stays off and makes no network call until the
/// owner connects a key (endpoint + key from the environment or the settings
/// later). Even when connected it never receives media files: a request with
/// `mediaPath` set is rejected before any socket is opened, and only the text
/// prompt and capability name are sent as JSON.
class CloudGenerativeProvider implements GenerativeProvider {
  CloudGenerativeProvider({
    required this.id,
    required this.name,
    this.endpoint = '',
    this.apiKey = '',
    List<GenerativeCapability>? capabilities,
    HttpClient Function()? clientFactory,
  }) : capabilities = capabilities ?? const [GenerativeCapability.textToColorBackground],
       _clientFactory = clientFactory ?? HttpClient.new;

  @override
  final String id;

  @override
  final String name;

  final String endpoint;

  /// Secret key. Empty means the adapter is disconnected.
  final String apiKey;

  @override
  final List<GenerativeCapability> capabilities;

  final HttpClient Function() _clientFactory;

  @override
  bool get isLocal => false;

  bool get isConnected => endpoint.trim().isNotEmpty && apiKey.trim().isNotEmpty;

  @override
  GenerativeProviderStatus status() {
    if (!isConnected) {
      return const GenerativeProviderStatus(
        configured: false,
        available: false,
        reason: 'Not connected. No provider key is set, so the provider is off and makes no network call.',
      );
    }
    return const GenerativeProviderStatus(
      configured: true,
      available: true,
      reason: 'Connected. Only the prompt text is sent. Media files are never uploaded.',
    );
  }

  @override
  Future<GenerativeResult> generate(GenerativeRequest request) async {
    if (!isConnected) {
      throw EngineException('provider_disabled', '$name is not connected. No network call was made.');
    }
    if (!capabilities.contains(request.capability)) {
      throw EngineException('unsupported_generation', '$name does not offer ${request.capability.name}.');
    }
    if (request.mediaPath != null) {
      throw EngineException(
        'cloud_media_blocked',
        '$name never receives media files. Choose an on-device tool for media analysis.',
      );
    }
    final client = _clientFactory();
    try {
      final uri = Uri.parse(endpoint);
      final httpRequest = await client.postUrl(uri);
      httpRequest.headers.contentType = ContentType.json;
      httpRequest.headers.set(HttpHeaders.authorizationHeader, 'Bearer $apiKey');
      httpRequest.write(jsonEncode({'capability': request.capability.name, 'prompt': request.prompt}));
      final response = await httpRequest.close().timeout(const Duration(seconds: 30));
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw EngineException('generation_failed', '$name returned HTTP ${response.statusCode}.');
      }
      final decoded = jsonDecode(body);
      final map = decoded is Map ? decoded : const {};
      final summary = (map['summary'] is String ? map['summary'] as String : '').trim();
      final colors = <String>[
        if (map['colors'] is List)
          for (final c in map['colors'] as List)
            if (c is String) c,
      ];
      return GenerativeResult(
        providerId: id,
        capability: request.capability,
        summary: summary.isEmpty ? '$name finished the request.' : summary,
        colors: colors,
        data: {'cloud': true},
      );
    } on EngineException {
      rethrow;
    } on TimeoutException {
      throw EngineException('generation_failed', '$name did not answer in time.');
    } catch (error) {
      throw EngineException('generation_failed', '$name request failed: $error');
    } finally {
      client.close(force: true);
    }
  }
}

/// Builds cloud adapters from the environment. Without `ZERON_CLOUD_GENERATIVE_KEY`
/// and `ZERON_CLOUD_GENERATIVE_ENDPOINT` the adapter exists but stays disabled.
List<CloudGenerativeProvider> cloudProvidersFromEnvironment([Map<String, String>? environment]) {
  final env = environment ?? Platform.environment;
  return [
    CloudGenerativeProvider(
      id: 'cloud',
      name: 'Cloud provider (optional)',
      endpoint: env['ZERON_CLOUD_GENERATIVE_ENDPOINT'] ?? '',
      apiKey: env['ZERON_CLOUD_GENERATIVE_KEY'] ?? '',
    ),
  ];
}
