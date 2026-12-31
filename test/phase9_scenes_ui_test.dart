import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:zeron_ai_video_studio/features/scenes/presentation/scenes_screen.dart';

void main() {
  testWidgets('ScenesScreen renders run button', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: ScenesScreen(projectId: 'p1')),
    );
    expect(find.byKey(const ValueKey('scenesRun')), findsOneWidget);
  });
}
