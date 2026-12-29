import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/services/app_services.dart';
import '../../../words/words.dart';

/// What to do before a phone is left alone with server mode. An iPhone needs
/// more of it, because there the agents answer only while this app is in front.
Future<void> showServerModeSetup(BuildContext context) => showFcSheet<void>(
  context,
  title: context.words.serverModeSetup,
  initial: 0.8,
  builder: (context) => const _Setup(),
);

class _Setup extends ConsumerWidget {
  const _Setup();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final isAndroid = ref.watch(factsProvider).isAndroid;
    return SingleChildScrollView(
      child: SafeArea(
        top: false,
        child: FcSection(
          children: [
            for (final (title, text) in [
              (words.serverSetupCharger, words.serverSetupChargerWhy),
              if (isAndroid) ...[
                (words.serverSetupAlone, words.serverSetupAloneWhy),
                (words.serverSetupPin, words.serverSetupPinWhy),
              ] else ...[
                (words.serverSetupStay, words.serverSetupStayWhy),
                (words.serverSetupLock, words.serverSetupLockWhy),
                (words.serverSetupGuided, words.serverSetupGuidedWhy),
                (words.serverSetupGuidedLock, words.serverSetupGuidedLockWhy),
              ],
            ])
              FcRow(title: title, subtitle: text),
          ],
        ),
      ),
    );
  }
}
