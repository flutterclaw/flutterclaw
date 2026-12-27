import 'package:fc_core/fc_core.dart' show revealed;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'outside_parts.dart';

/// An OpenClaw app wants to use the agents of this phone.
class PairingCard extends ConsumerStatefulWidget {
  const PairingCard(this.request, {super.key});

  final PairingRequest request;

  @override
  ConsumerState<PairingCard> createState() => _PairingCardState();
}

class _PairingCardState extends ConsumerState<PairingCard> with Outlives {
  /// More than answering requests is never given by itself, whatever was asked.
  late Powers _powers = Powers(canApprove: widget.request.canApprove);

  Future<void> _allow() async {
    final words = context.words;
    final page = this.page;
    final request = widget.request;
    final name = revealed(request.label);
    final worked = await answer(
      FcDecision.allow,
      () => ref
          .read(thisPhoneProvider)
          .connections
          .decidePairing(
            request.id,
            allow: true,
            canApprove: _powers.canApprove,
            canAdminister: _powers.canAdminister,
          ),
    );
    if (worked && page.mounted) {
      showFcNotice(page, words.inboxPairingDone(name), icon: FcIcon.check);
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final request = widget.request;
    final name = revealed(request.label);
    final device = request.device;
    final isNode = request.role == 'node';
    final kind = [
      ?(device.model ?? device.family),
      ?device.platform,
    ].map(revealed).join(' · ');
    return CardFrame(
      id: 'pairing ${request.id}',
      symbol: FcIcon.phone,
      title: isNode ? words.inboxPairingNode(name) : words.inboxPairing(name),
      state: decision,
      expiresAt: request.expiresAt,
      body: [
        PreviewView(
          whereFrom(words, request.address, [
            if (kind.isNotEmpty) (words.inboxDevice, kind),
            (words.inboxRequestCode, revealed(request.id)),
          ]),
        ),
        CardText(switch (request.reason) {
          PairingReason.metadataUpgrade => words.inboxPairingChanged,
          PairingReason.roleUpgrade ||
          PairingReason.scopeUpgrade => words.inboxPairingAgain,
          PairingReason.notPaired => words.inboxPairingWho,
        }),
        if (isNode)
          CardText(words.inboxPairingNodeText)
        else ...[
          if ((request.wantsToAdminister || request.canAdminister) &&
              !_powers.canAdminister)
            CardText(words.inboxPairingWantsMore),
          PowersPart(
            powers: _powers,
            onChanged: answering == null
                ? (powers) => setState(() => _powers = powers)
                : null,
          ),
        ],
      ],
      answers: (context, _) => CardAnswers(
        no: words.inboxDontAllow,
        yes: words.inboxAllow,
        answering: answering,
        onYes: _allow,
        onNo: () => answer(
          FcDecision.deny,
          () => ref
              .read(thisPhoneProvider)
              .connections
              .decidePairing(request.id, allow: false),
        ),
      ),
    );
  }
}
