import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:zeron_ai_video_studio/features/scenes/application/scene_job_controller.dart';

void main() {
  test('cancel sets cancelled state and cleanup removes partial files', () async {
    final job = SceneJobController();
    final partial = '${Directory.systemTemp.path}/partial_cancel_test.bin';
    await File(partial).writeAsBytes(const [1, 2, 3]);

    final started = Completer<void>();
    final jobFuture = job.run((j) async {
      started.complete();
      // Simulate a long-running step.
      for (var i = 0; i < 50; i++) {
        if (j.isCancelled) {
          await j.cleanupPartial([partial]);
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });

    await started.future;
    // Cancel promptly.
    job.cancel();
    await jobFuture;

    expect(job.isCancelled, isTrue);
    expect(job.isRunning, isFalse);
    expect(File(partial).existsSync(), isFalse);
  });
}
