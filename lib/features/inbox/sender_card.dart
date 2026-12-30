import 'dart:async';

import 'package:fc_core/fc_core.dart' show revealed;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/answering.dart';
import '../../app/parts/who_is_you.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'outside_parts.dart';

/// Somebody wrote to an agent of this phone for the first time, or it may be the
/// owner whom the agent does not know there.
class SenderCard extends ConsumerStatefulWidget {
  const SenderCard(this.request, {super.key});

  final SenderRequest request;

  @override
  ConsumerState<SenderCard> createState() => _SenderCardState();
}

class _SenderCardState extends ConsumerState<SenderCard> with Outlives {
  /// The user has said that it is not them. Whether that person may write at all
  /// is the next question.
  bool _isSomebodyElse = false;

  /// Until the owner has said which account is theirs, it can be this one. Then
  /// that is what matters first.
  bool get _asksWho => widget.request.mayBeOwner && !_isSomebodyElse;

  // The second question must not get a tap that was meant for the first.
  @override
  String get cardId =>
      'sender ${widget.request.id}${_isSomebodyElse ? ' other' : ''}';

  Future<void> _itIsMe() async {
    final words = context.words;
    final page = this.page;
    final channels = ref.read(thisPhoneProvider).channels;
    final request = widget.request;
    final messenger = channelName(channels.all.value, request.channel);
    // It also asks who holds the phone.
    if (answering != null ||
        !ref.read(answerGuardProvider).accepts(cardId) ||
        !await confirmIsMe(
          context,
          ref,
          messenger: messenger,
          name: request.senderName,
          id: request.senderId,
          request: request,
        ) ||
        !mounted) {
      return;
    }
    final worked = await answer(
      FcDecision.allow,
      () => channels.decide(request.id, allow: true, isOwner: true),
    );
    if (worked && page.mounted) {
      showFcNotice(
        page,
        words.inboxSenderMeDone(messenger),
        icon: FcIcon.check,
      );
    }
  }

  void _itIsNotMe() {
    // Whoever gets answers already goes on getting them.
    if (widget.request.isAnswered) return unawaited(_decide(allow: false));
    if (!ref.read(answerGuardProvider).accepts(cardId)) return;
    setState(() => _isSomebodyElse = true);
  }

  Future<void> _decide({required bool allow}) async {
    final words = context.words;
    final page = this.page;
    final request = widget.request;
    final worked = await answer(
      allow ? FcDecision.allow : FcDecision.deny,
      () => ref
          .read(thisPhoneProvider)
          .channels
          .decide(
            request.id,
            allow: allow,
            isOwner: request.mayBeOwner ? false : null,
          ),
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
    final channels = ref.watch(thisPhoneProvider).channels;
    final channel = channelName(channels.all.watch(context), request.channel);
    // The user may be one more, who gets neither a card nor an answer.
    final isFull =
        _asksWho &&
        !request.isAnswered &&
        channels.requests
                .watch(context)
                .where((it) => it.channel == request.channel && !it.isAnswered)
                .length >=
            SenderRequest.maxWaiting;
    final preview = words.revealed(request.preview.trim());
    return CardFrame(
      id: cardId,
      symbol: isGroup ? FcIcon.agents : FcIcon.message,
      title: _isSomebodyElse
          ? words.inboxSender(senderName(request))
          : senderTitle(words, request),
      state: decision,
      body: [
        PreviewView(
          FcFactsPreview([
            if (_asksWho) (words.inboxSenderName, senderName(request)),
            (words.inboxSenderVia, channel),
            (
              isGroup ? words.inboxGroupId : words.inboxSenderId,
              words.channelPerson(request.senderHandle, request.senderId),
            ),
            if (!request.isAnswered)
              (words.inboxSenderCode, words.revealed(request.code))
            else if (_asksWho)
              (
                words.inboxSenderSent,
                When.of(context).full(request.sentAt ?? request.createdAt),
              ),
          ]),
        ),
        if (preview.isNotEmpty) _Wrote(preview),
        CardText(
          _asksWho
              ? words.inboxSenderMeWho
              : isGroup
              ? words.inboxGroupWho
              : words.inboxSenderWho,
        ),
        if (_asksWho) CardText(proofOfMe(context, request)),
        if (isFull)
          CardText(
            words.inboxSenderFull(SenderRequest.maxWaiting),
            isQuiet: true,
          ),
      ],
      answers: (context, _) => _asksWho
          ? CardAnswers(
              no: words.inboxSenderOther,
              yes: words.channelsMe,
              answering: answering,
              onYes: _itIsMe,
              onNo: _itIsNotMe,
            )
          : CardAnswers(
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
  if (request.mayBeOwner) return words.channelsMeTitle;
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
                  WholeWords(
                    context.words.inboxSenderWrote,
                    style: context.type.footnote.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                  NaturalText(
                    text,
                    maxLines: 6,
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
