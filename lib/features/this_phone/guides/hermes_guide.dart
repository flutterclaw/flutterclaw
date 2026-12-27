import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/needs_you.dart';
import '../../../app/parts/need_card.dart';
import '../../../app/parts/steps.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import 'guide_frame.dart';

/// Hermes Desktop, or the same in a browser: both add this phone as a remote
/// machine and sign in with a number that is chosen here.
class HermesGuide extends ConsumerStatefulWidget {
  const HermesGuide({required this.isBrowser, super.key});

  final bool isBrowser;

  @override
  ConsumerState<HermesGuide> createState() => _HermesGuideState();
}

class _HermesGuideState extends ConsumerState<HermesGuide> {
  late final Set<String> _before = {
    for (final client in ref.read(thisPhoneProvider).connections.clients.value)
      client.id,
  };

  @override
  void initState() {
    super.initState();
    // Read now, not when somebody has already come in.
    _before;
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final connections = ref.watch(thisPhoneProvider).connections;
    final newcomer = connections.clients
        .watch(context)
        .where(
          (client) =>
              client.kind == ClientKind.login && !_before.contains(client.id),
        )
        .firstOrNull;
    if (newcomer != null) {
      return GotIn(newcomer.label, next: words.phoneDesktopSave);
    }
    final signIns = connections.signIns.watch(context);
    return Steps([
      if (widget.isBrowser)
        StepItem(words.phoneBrowserOpen, const CopyLine('hermes webapp')),
      StepItem(
        widget.isBrowser ? words.phoneBrowserAdd : words.phoneDesktopAdd,
      ),
      StepItem(
        words.phoneDesktopRemote,
        CopyLine(
          addressIn(context, ref, GatewayPort.hermes),
          label: words.phoneMachineUrl,
        ),
      ),
      StepItem(words.phoneDesktopSignIn),
      StepItem(
        words.phoneDesktopNumber,
        signIns.isEmpty
            ? null
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: FcSpace.x3,
                children: [
                  for (final request in signIns)
                    NeedCard(SignInNeed(request), key: ValueKey(request.id)),
                ],
              ),
      ),
    ]);
  }
}
