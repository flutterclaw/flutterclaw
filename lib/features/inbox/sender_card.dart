import 'package:fc_core/fc_core.dart' show revealed;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'outside_parts.dart';

/// Somebody wrote to an agent of this phone for the first time.
class SenderCard extends ConsumerStatefulWidget {
  const SenderCard(this.request, {super.key});

  final SenderRequest request;

  @override
  ConsumerState<SenderCard> createState() => _SenderCardState();
}

class _SenderCardState extends ConsumerState<SenderCard> with Outlives {
  @override
  String get cardId => 'sender ${widget.request.id}';

  Future<void> _decide({required bool allow}) async {
    final words = context.words;
    final page = this.page;
    final request = widget.request;
    final worked = await answer(
      allow ? FcDecision.allow : FcDecision.deny,
      () =>
          ref.read(thisPhoneProvider).channels.decide(request.id, allow: allow),
      // Members of a group get nothing that is private.
      givesAccess: allow && !request.isGroup,
    );
    if (worked && allow && page.mounted) {
      showFcNotice(
        page,
        request.isGroup
            ? words.inboxGroupDone
            : words.inboxSenderDone(senderName(request)),
        icon: FcIcon.check,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final request = widget.request;
    final isGroup = request.isGroup;
    final channel = channelName(
      ref.watch(thisPhoneProvider).channels.all.watch(context),
      request.channel,
    );
    final preview = words.revealed(request.preview.trim());
    return CardFrame(
      id: cardId,
      symbol: isGroup ? FcIcon.agents : FcIcon.message,
      title: senderTitle(words, request),
      state: decision,
      body: [
        PreviewView(
          FcFactsPreview([
            (words.inboxSenderVia, channel),
            (
              isGroup ? words.inboxGroupId : words.inboxSenderId,
              words.revealed(request.senderId),
            ),
            (words.inboxSenderCode, words.revealed(request.code)),
          ]),
        ),
        if (preview.isNotEmpty) _Wrote(preview),
        CardText(isGroup ? words.inboxGroupWho : words.inboxSenderWho),
      ],
      answers: (context, _) => CardAnswers(
        no: isGroup ? words.inboxGroupNo : words.inboxSenderNo,
        yes: isGroup ? words.inboxGroupYes : words.inboxSenderYes,
        answering: answering,
        onYes: () => _decide(allow: true),
        onNo: () => _decide(allow: false),
      ),
    );
  }
}

String channelName(List<ChannelView> channels, String id) =>
    channels.where((channel) => channel.id == id).firstOrNull?.name ??
    revealed(id);

/// The name a stranger gave themselves, or their account.
String senderName(SenderRequest request) {
  final name = revealed(request.senderName?.trim() ?? '');
  return name.isEmpty ? revealed(request.senderId) : name;
}

String senderTitle(Words words, SenderRequest request) {
  if (!request.isGroup) return words.inboxSender(senderName(request));
  return (request.senderName ?? '').trim().isEmpty
      ? words.inboxGroupUnnamed
      : words.inboxGroup(senderName(request));
}

/// The beginning of a message of a stranger, as a quotation.
class _Wrote extends StatelessWidget {
  const _Wrote(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      container: true,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: FcSpace.x3,
          children: [
            DecoratedBox(
              decoration: ShapeDecoration(
                color: colors.outline,
                shape: const StadiumBorder(),
              ),
              child: const SizedBox(width: 3),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.words.inboxSenderWrote,
                    style: context.type.footnote.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                  Text(
                    text,
                    maxLines: 6,
                    overflow: TextOverflow.ellipsis,
                    style: context.type.body.copyWith(color: colors.text),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
