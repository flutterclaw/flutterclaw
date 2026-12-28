import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'outside_parts.dart';

/// Somebody signs in from a browser on another device. The user picks the number
/// that is shown there.
class SignInCard extends ConsumerStatefulWidget {
  const SignInCard(this.request, {super.key});

  final SignInRequest request;

  @override
  ConsumerState<SignInCard> createState() => _SignInCardState();
}

class _SignInCardState extends ConsumerState<SignInCard> with Outlives {
  @override
  String get cardId => 'sign-in ${widget.request.id}';

  Powers _powers = const Powers();

  Future<void> _pick(String number) async {
    final words = context.words;
    final page = this.page;
    final browser = words.revealed(widget.request.browser);
    var isIn = false;
    final worked = await answer(number, () async {
      isIn = await ref
          .read(thisPhoneProvider)
          .connections
          .approveSignIn(
            widget.request.id,
            number,
            canApprove: _powers.canApprove,
            canAdminister: _powers.canAdminister,
          );
    }, givesAccess: true);
    if (!worked || !page.mounted) return;
    if (isIn) {
      showFcNotice(
        page,
        browser.isEmpty
            ? words.inboxSignInDoneUnknown
            : words.inboxSignInDone(browser),
        icon: FcIcon.check,
      );
    } else {
      FcHaptics.failed();
      await showFcAlert(
        page,
        title: words.inboxSignInWrong,
        message: words.inboxSignInWrongText,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final request = widget.request;
    final browser = words.revealed(request.browser);
    return CardFrame(
      id: cardId,
      symbol: FcIcon.computer,
      title: browser.isEmpty
          ? words.inboxSignInUnknown
          : words.inboxSignIn(browser),
      state: decision,
      expiresAt: request.expiresAt,
      endsPlain: true,
      body: [
        PreviewView(whereFrom(words, request.address)),
        CardText(words.inboxSignInWho),
        PowersPart(
          powers: _powers,
          onChanged: answering == null
              ? (powers) => setState(() => _powers = powers)
              : null,
        ),
      ],
      answers: (context, enabled) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: FcSpace.x2,
        children: [
          Semantics(
            header: true,
            child: WholeWords(
              words.inboxSignInAsk,
              style: context.type.headline.copyWith(color: context.colors.text),
            ),
          ),
          Row(
            spacing: FcSpace.x2,
            children: [
              for (final number in request.choices)
                Expanded(
                  child: _Number(
                    number,
                    isBusy: answering == number,
                    onPressed: enabled ? () => _pick(number) : null,
                  ),
                ),
            ],
          ),
          FcButton(
            label: words.inboxSignInNotMe,
            kind: FcButtonKind.plain,
            destructive: true,
            expand: true,
            busy: answering == FcDecision.deny,
            onPressed: enabled
                ? () => answer(
                    FcDecision.deny,
                    () => ref
                        .read(thisPhoneProvider)
                        .connections
                        .denySignIn(request.id),
                  )
                : null,
          ),
        ],
      ),
    );
  }
}

/// One of the numbers to choose from. All look the same: none is the default.
class _Number extends StatelessWidget {
  const _Number(this.number, {required this.isBusy, required this.onPressed});

  final String number;
  final bool isBusy;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: onPressed != null,
    label: context.words.inboxSignInNumber(number),
    excludeSemantics: true,
    onTap: onPressed,
    child: TappableSurface(
      color: context.colors.fill,
      radius: context.fc.shape.card,
      onTap: onPressed,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: FcSpace.x4),
        child: Center(
          child: isBusy
              ? SizedBox.square(
                  dimension: MediaQuery.textScalerOf(context)
                      .scale(context.type.title.fontSize!),
                  child: const FcSpinner(),
                )
              : WholeWords(
                  number,
                  style: context.type.title.copyWith(
                    color: onPressed == null
                        ? context.colors.textTertiary
                        : context.colors.text,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
        ),
      ),
    ),
  );
}
