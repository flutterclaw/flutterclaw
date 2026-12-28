import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/look/node_offers.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'outside_parts.dart';

/// A device offers its abilities to the agents of this phone.
class HelperCard extends ConsumerStatefulWidget {
  const HelperCard(this.helper, {super.key});

  final NodeSummary helper;

  @override
  ConsumerState<HelperCard> createState() => _HelperCardState();
}

class _HelperCardState extends ConsumerState<HelperCard> with Outlives {
  @override
  String get cardId => 'helper ${widget.helper.nodeId}';

  Future<void> _decide({required bool allow}) async {
    final requestId = widget.helper.pendingRequestId;
    if (requestId == null) return;
    final words = context.words;
    final page = this.page;
    final name = words.revealed(widget.helper.name);
    final worked = await answer(
      allow ? FcDecision.allow : FcDecision.deny,
      () => ref
          .read(thisPhoneProvider)
          .connections
          .decideHelper(requestId, allow: allow),
    );
    if (worked && allow && page.mounted) {
      showFcNotice(page, words.inboxHelperDone(name), icon: FcIcon.check);
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final helper = widget.helper;
    final name = words.revealed(helper.name);
    final platform = words.revealed(helper.platform ?? '');
    return CardFrame(
      id: cardId,
      symbol: FcIcon.connection,
      title: helper.commands.isEmpty
          ? words.inboxHelperAsks(name)
          : words.inboxHelperAsksMore(name),
      state: decision,
      body: [
        PreviewView(
          FcFactsPreview([
            if (platform.isNotEmpty) (words.inboxDevice, platform),
            (
              words.inboxHelperOffers,
              words.row(offersOf(words, helper.pendingCommands)),
            ),
          ]),
        ),
        CardText(words.inboxHelperWho),
        if (offersCommandLine(helper.pendingCommands))
          CardText(words.inboxHelperCommands, tone: FcTone.danger),
      ],
      answers: (context, _) => CardAnswers(
        no: words.inboxDontAllow,
        yes: words.inboxAllow,
        answering: answering,
        onYes: () => _decide(allow: true),
        onNo: () => _decide(allow: false),
      ),
    );
  }
}
