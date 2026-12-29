import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../app/state/screen_waking.dart';
import '../../../words/words.dart';

/// What happens while the phone sleeps, and that its lock stays as it is.
class WakingSection extends ConsumerWidget {
  const WakingSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final phone = ref.watch(thisPhoneProvider);
    phone.settings.all.watch(context);
    final wish = ScreenWaking.wish(ref.watch(preferencesProvider));
    final isWanted = wish.watch(context);
    final isPossible = ScreenWaking.isPossible(phone);
    return FcSection(
      header: words.appsAway,
      footer: words.appsWakeLock,
      children: [
        FcSwitchRow(
          title: words.appsWake,
          subtitle: isPossible ? words.appsWakeMore : words.appsWakeOffMore,
          value: isPossible && isWanted,
          onChanged: isPossible ? (value) => wish.value = value : null,
        ),
      ],
    );
  }
}
