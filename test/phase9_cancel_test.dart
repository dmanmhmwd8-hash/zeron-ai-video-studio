import 'package:flutter_test/flutter_test.dart';

import 'package:zeron_ai_video_studio/features/scenes/application/scene_job_controller.dart';

void main() {
  test('cancel leaves no output and state cancelled', () async {
    final job = SceneJobController();
    final future = job.run('p1');
    job.cancel();
    await future;
    expect(job.running, isFalse);
    expect(job.shots, isEmpty);
  });
}
