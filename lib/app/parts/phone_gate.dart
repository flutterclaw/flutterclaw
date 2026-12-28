import 'package:fc_client/fc_client.dart' show MachineKind;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../local/this_phone.dart';
import '../../words/words.dart';
import '../services/app_services.dart';
import '../state/live_watch.dart';
import 'attempt.dart';

/// The id under which this phone is one of the machines.
String phoneMachineId(WidgetRef ref) =>
    ref
        .read(fleetProvider)
        .machines
        .value
        .where((machine) => machine.kind == MachineKind.phone)
        .firstOrNull
        ?.id ??
    'phone';

/// Shows [child] once the agents of this phone can be administered. While the
/// phone is starting nothing is known yet, which must not look like nothing
/// being there.
class PhoneGate extends ConsumerWidget {
  const PhoneGate({required this.title, required this.child, super.key});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final phone = ref.watch(thisPhoneProvider);
    final state = phone.state.watch(context);
    final words = context.words;
    return switch (state) {
      PhoneReady() => child,
      PhoneStarting() || PhoneMovingIn() => FcPage(
        title: title,
        grouped: true,
        slivers: const [SliverToBoxAdapter(child: FcSkeleton.rows(4))],
      ),
      PhoneBroken(:final isStorageFull, :final missingBytes) => FcPage(
        title: title,
        grouped: true,
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: FcEmpty(
                icon: FcIcon.warning,
                title: words.accountsPhoneBroken,
                text: isStorageFull
                    ? words.storageFull(missingBytes)
                    : words.accountsPhoneBrokenText,
                action: words.appTryAgain,
                onAction: () => attempt(context, phone.restart),
              ),
            ),
          ),
        ],
      ),
    };
  }
}
