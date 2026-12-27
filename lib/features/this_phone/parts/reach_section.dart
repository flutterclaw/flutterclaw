import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/attempt.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';

/// Who can find this phone, as a choice, with what each answer means.
class ReachSection extends ConsumerStatefulWidget {
  const ReachSection({super.key});

  @override
  ConsumerState<ReachSection> createState() => _ReachSectionState();
}

class _ReachSectionState extends ConsumerState<ReachSection>
    with Acting<ReachSection> {
  /// What the user has tapped, while it is being done.
  GatewayReach? _next;

  Future<void> _choose(GatewayReach reach) async {
    if (isBusy()) return;
    final connections = ref.read(thisPhoneProvider).connections;
    _next = reach;
    await act(() => connections.setReach(reach));
    if (mounted) setState(() => _next = null);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final phone = ref.watch(thisPhoneProvider);
    final now = phone.connections.status.watch(context).reach;
    // Nothing is chosen while nothing is known.
    final isReady = phone.state.watch(context) is PhoneReady;
    final isAndroid = ref.watch(factsProvider).isAndroid;
    Widget option(
      GatewayReach reach, {
      required String title,
      required String subtitle,
      required FcIcon icon,
    }) => FcCheckRow.single(
      icon: icon,
      title: title,
      subtitle: _next == reach ? words.phoneChanging : subtitle,
      selected: isReady && now == reach,
      onTap: !isReady || isBusy() ? null : () => _choose(reach),
    );
    return FcSection(
      footer: isAndroid ? words.phoneReachNote : words.phoneReachNoteIos,
      children: [
        // A choice for those who edit the settings by hand. It is not offered,
        // but it is not hidden either.
        if (isReady && now == GatewayReach.off)
          option(
            GatewayReach.off,
            icon: FcIcon.lock,
            title: words.phoneReachOff,
            subtitle: words.phoneReachOffWhy,
          ),
        option(
          GatewayReach.loopback,
          icon: FcIcon.phone,
          title: words.phoneReachHere,
          subtitle: words.phoneReachHereWhy,
        ),
        option(
          GatewayReach.network,
          icon: FcIcon.network,
          title: words.phoneReachNetwork,
          subtitle: words.phoneReachNetworkWhy,
        ),
      ],
    );
  }
}
