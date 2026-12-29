import 'package:flutter/widgets.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:zeron_ai_video_studio/app.dart';
import 'package:zeron_ai_video_studio/core/platform/window_channel.dart';
import 'package:zeron_ai_video_studio/bootstrap.dart';
import 'package:zeron_ai_video_studio/superwall_setup.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  configureSuperwall();
  // Windows runner: receives files dropped onto the window. No-op elsewhere.
  DesktopWindowChannel.ensureDropHandler();
  // Loads month and weekday names for Arabic and English dates.
  await initializeDateFormatting();
  final dependencies = await createProductionDependencies();
  runApp(ZeronAppScope(dependencies: dependencies));
}
