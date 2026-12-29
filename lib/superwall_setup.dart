import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:superwallkit_flutter/superwallkit_flutter.dart';

/// True only after Superwall reports its configuration as ready.
final ValueNotifier<bool> superwallReady = ValueNotifier<bool>(false);

/// Configures Superwall once at startup on Android and iOS.
///
/// Reads the public keys from Dart defines (`SUPERWALL_IOS_API_KEY` and
/// `SUPERWALL_ANDROID_API_KEY`). Web and non-mobile platforms are skipped.
void configureSuperwall() {
  if (kIsWeb) return;
  if (defaultTargetPlatform != TargetPlatform.iOS &&
      defaultTargetPlatform != TargetPlatform.android) {
    return;
  }

  const iosKey = String.fromEnvironment('SUPERWALL_IOS_API_KEY');
  const androidKey = String.fromEnvironment('SUPERWALL_ANDROID_API_KEY');
  final key = defaultTargetPlatform == TargetPlatform.iOS ? iosKey : androidKey;
  if (!key.startsWith('pk_')) return;

  try {
    final options = SuperwallOptions();
    if (kDebugMode) {
      options.testModeBehavior = TestModeBehavior.always;
    }
    Superwall.configure(key, options: options, completion: () async {
      try {
        superwallReady.value = await Superwall.shared.getConfigurationStatus() == ConfigurationStatus.configured;
      } catch (_) {}
    });
  } catch (_) {
    superwallReady.value = false;
  }
}

/// Optional Upgrade entry point that opens the Superwall paywall for the
/// `campaign_trigger` placement. It gates nothing in the app.
class SuperwallUpgradeButton extends StatelessWidget {
  const SuperwallUpgradeButton({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: superwallReady,
      builder: (context, ready, _) {
        return FilledButton.icon(
          onPressed: ready
              ? () async {
                  try {
                    await Superwall.shared.registerPlacement('campaign_trigger');
                  } catch (_) {}
                }
              : null,
          icon: const Icon(Symbols.workspace_premium_rounded, size: 18),
          label: const Text('Upgrade'),
        );
      },
    );
  }
}
