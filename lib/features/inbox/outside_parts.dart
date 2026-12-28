import 'package:fc_client/fc_client.dart' show TroubleKind;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/answering.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/owner.dart';
import '../../app/services/app_services.dart';
import '../../words/words.dart';
import 'network_way.dart';

/// For a card that disappears with its request, and has something to say then.
mixin Outlives<W extends ConsumerStatefulWidget> on ConsumerState<W> {
  /// Tells the request of this card from all others.
  String get cardId;

  /// The page around the card, which stays.
  BuildContext get page {
    var found = context;
    context.visitAncestorElements((element) {
      if (element.widget is! FcPage) return true;
      found = element;
      return false;
    });
    return found;
  }

  /// The answer that is on its way, one of those of [FcDecision].
  String? answering;

  FcDecision get decision => switch (answering) {
    final answer? => FcDecision.sending(answer),
    null => const FcDecision.waiting(),
  };

  /// Sends [answer] with [action]. A second answer does nothing, and neither
  /// does a tap that was meant for the card before this one. One that
  /// [givesAccess] lasts, so only the owner can give it.
  Future<bool> answer(
    String answer,
    Future<void> Function() action, {
    bool givesAccess = false,
  }) async {
    if (answering != null) return false;
    if (!ref.read(answerGuardProvider).accepts(cardId)) return false;
    setState(() => answering = answer);
    if (givesAccess &&
        !await isOwner(context, ref, reason: context.words.appOwnerAccess)) {
      if (mounted) setState(() => answering = null);
      return false;
    }
    if (!mounted) return false;
    FcHaptics.answered();
    const Answering(isSent: true).dispatch(context);
    final words = context.words;
    var isOver = false;
    final worked = await attempt(
      page,
      action,
      say: (trouble) {
        isOver = trouble.kind == TroubleKind.notFound;
        return isOver ? words.askTooLate : words.trouble(trouble);
      },
    );
    if (worked || !mounted) return worked;
    setState(() => answering = null);
    if (!isOver) const Answering(isSent: false).dispatch(context);
    return false;
  }
}

/// A sentence on a card. Everything on these cards has to be read, so none of it
/// is small.
class CardText extends StatelessWidget {
  const CardText(this.text, {this.isQuiet = false, this.tone, super.key});

  final String text;
  final bool isQuiet;
  final FcTone? tone;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return WholeWords(
      text,
      style: context.type.callout.copyWith(
        color: switch (tone) {
          final tone? => colors.tone(tone).ink,
          null => isQuiet ? colors.textSecondary : colors.text,
        },
      ),
    );
  }
}

/// No on the left, yes on the right, as on all cards that ask.
class CardAnswers extends StatelessWidget {
  const CardAnswers({
    required this.no,
    required this.onNo,
    required this.yes,
    required this.onYes,
    required this.answering,
    super.key,
  });

  final String no;
  final VoidCallback? onNo;
  final String yes;
  final VoidCallback? onYes;

  /// The answer that is on its way.
  final String? answering;

  @override
  Widget build(BuildContext context) => ButtonRow(
    children: [
      FcButton(
        label: no,
        kind: FcButtonKind.secondary,
        tint: quietTint(context.colors),
        size: answerSize(context),
        expand: true,
        busy: answering == FcDecision.deny,
        onPressed: answering == null ? onNo : null,
      ),
      FcButton(
        label: yes,
        size: answerSize(context),
        expand: true,
        busy: answering == FcDecision.allow,
        onPressed: answering == null ? onYes : null,
      ),
    ],
  );
}

/// What somebody with access can do. The sentence is always there; the switches
/// are behind *More options*, because the usual choice fits nearly always.
final class Powers {
  const Powers({this.canApprove = true, this.canAdminister = false});

  final bool canApprove;
  final bool canAdminister;

  String sentenceIn(Words words) => switch ((canApprove, canAdminister)) {
    (true, true) => words.inboxPowersAll,
    (true, false) => words.inboxPowersApprove,
    (false, true) => words.inboxPowersChange,
    (false, false) => words.inboxPowers,
  };
}

class PowersPart extends StatefulWidget {
  const PowersPart({required this.powers, required this.onChanged, super.key});

  final Powers powers;

  /// Null while an answer is on its way.
  final ValueChanged<Powers>? onChanged;

  @override
  State<PowersPart> createState() => _PowersPartState();
}

class _PowersPartState extends State<PowersPart> {
  bool _isOpen = false;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final powers = widget.powers;
    final onChanged = widget.onChanged;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CardText(
          powers.sentenceIn(words),
          tone: powers.canAdminister ? FcTone.danger : null,
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: _More(
            isOpen: _isOpen,
            onTap: () => setState(() => _isOpen = !_isOpen),
          ),
        ),
        if (_isOpen) ...[
          _Power(
            words.inboxMayApprove,
            value: powers.canApprove,
            onChanged: onChanged == null
                ? null
                : (value) => onChanged(
                    Powers(
                      canApprove: value,
                      canAdminister: powers.canAdminister,
                    ),
                  ),
          ),
          _Power(
            words.inboxMayAdminister,
            value: powers.canAdminister,
            onChanged: onChanged == null
                ? null
                : (value) => onChanged(
                    Powers(canApprove: powers.canApprove, canAdminister: value),
                  ),
          ),
        ],
      ],
    );
  }
}

/// Opens the switches. Stands in line with the text above it.
class _More extends StatelessWidget {
  const _More({required this.isOpen, required this.onTap});

  final bool isOpen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = context.colors.accent;
    return Semantics(
      button: true,
      expanded: isOpen,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: FcSpace.x1,
            children: [
              Flexible(
                child: Text(
                  isOpen
                      ? context.words.inboxFewerOptions
                      : context.words.inboxMoreOptions,
                  style: context.type.button.copyWith(color: color),
                ),
              ),
              FcIconView(
                isOpen ? FcIcon.up : FcIcon.down,
                size: FcSpace.x4,
                color: color,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Power extends StatelessWidget {
  const _Power(this.label, {required this.value, required this.onChanged});

  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: onChanged == null ? null : () => onChanged!(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: FcSpace.x1),
        child: Row(
          spacing: FcSpace.x3,
          children: [
            Expanded(
              child: Text(
                label,
                style: context.type.body.copyWith(color: context.colors.text),
              ),
            ),
            FcSwitch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    ),
  );
}

/// Where a request comes from, in words and as it is.
FcFactsPreview whereFrom(
  Words words,
  String address, [
  List<(String, String)> more = const [],
]) => FcFactsPreview([
  ...more,
  (words.inboxNetwork, NetworkWay.of(address).nameIn(words)),
  (words.inboxAddress, words.revealed(address)),
]);
