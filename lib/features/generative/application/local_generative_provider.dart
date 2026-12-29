import 'package:zeron_ai_video_studio/features/generative/application/cloud_generative_adapter.dart';
import 'package:zeron_ai_video_studio/features/generative/domain/generative_models.dart';

/// Local fallback for generative AI: returns deterministic placeholder media
/// so the editor can be exercised without a network key.
class LocalGenerativeProvider implements GenerativeProvider {
  const LocalGenerativeProvider();

  @override
  Future<GeneratedMedia> generate(GenerativeRequest request) async {
    return GeneratedMedia(
      id: request.id,
      source: 'local',
      label: request.prompt,
      durationMs: request.durationMs,
      width: request.width,
      height: request.height,
    );
  }
}
