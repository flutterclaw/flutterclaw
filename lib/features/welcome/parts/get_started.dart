import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/state/transfer_run.dart';
import '../../../words/words.dart';
import 'appearing.dart';
import 'hero_text.dart';

/// What this app is good for.
class GetStartedView extends StatelessWidget {
  const GetStartedView({required this.onPrivacy, this.connecting, super.key});

  final VoidCallback onPrivacy;

  /// Name of the machine that was just connected and has not yet said which
  /// agents it has.
  final String? connecting;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final type = context.type;
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Appearing(
          index: 2,
          child: Semantics(
            header: true,
            child: FcBalancedText(words.welcomeTitle, style: heroOf(context)),
          ),
        ),
        const SizedBox(height: FcSpace.x3),
        Appearing(
          index: 3,
          child: FcBalancedText(
            words.welcomeAbout,
            style: type.body.copyWith(color: colors.textSecondary),
          ),
        ),
        const SizedBox(height: FcSpace.x6),
        if (connecting case final machine?)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const FcSpinner(),
              const SizedBox(width: FcSpace.x3),
              Flexible(
                child: Semantics(
                  liveRegion: true,
                  child: WholeWords(
                    words.welcomeConnecting(machine),
                    style: type.body.copyWith(color: colors.textSecondary),
                  ),
                ),
              ),
            ],
          )
        else ...[
          if (_isTight(context)) ...[
            const Appearing(index: 4, child: _NeedsAccount()),
            const SizedBox(height: FcSpace.x2),
          ],
          Appearing(index: 4, child: _Privacy(onTap: onPrivacy)),
        ],
      ],
    );
  }
}

/// Whether the buttons have to leave the room to what stands above them: the line
/// about the account scrolls then.
bool _isTight(BuildContext context) =>
    MediaQuery.heightOf(context) < 640 ||
    MediaQuery.textScalerOf(context).scale(1) > 1.3;

class _NeedsAccount extends StatelessWidget {
  const _NeedsAccount();

  @override
  Widget build(BuildContext context) => WholeWords(
    context.words.welcomeNeedsAccount,
    textAlign: TextAlign.center,
    style: context.type.footnote.copyWith(color: context.colors.textSecondary),
  );
}

/// The one way that suits almost everybody, and below it the door to the others.
class GetStartedActions extends StatelessWidget {
  const GetStartedActions({
    required this.onStart,
    required this.onOther,
    this.restore = const TransferIdle(),
    super.key,
  });

  final VoidCallback onStart;
  final VoidCallback onOther;

  /// How far a backup is that is being restored.
  final TransferState restore;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Appearing(
          index: 5,
          child: FcButton(
            label: words.welcomeStart,
            size: FcButtonSize.large,
            expand: true,
            onPressed: onStart,
          ),
        ),
        if (!_isTight(context)) ...[
          const SizedBox(height: FcSpace.x2),
          const Appearing(index: 5, child: _NeedsAccount()),
        ],
        const SizedBox(height: FcSpace.x2),
        Appearing(
          index: 6,
          child: switch (restore) {
            TransferRunning(:final done) => _Restoring(done),
            _ => FcButton(
              label: words.welcomeOtherWays,
              kind: FcButtonKind.plain,
              onPressed: onOther,
            ),
          },
        ),
      ],
    );
  }
}

/// A backup is on its way while its sheet is closed.
class _Restoring extends StatelessWidget {
  const _Restoring(this.done);

  final double done;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: FcSpace.x2),
      child: Column(
        spacing: FcSpace.x2,
        children: [
          ExcludeSemantics(
            child: WholeWords(
              words.settingsStorageRestoring(words.percent(done)),
              textAlign: TextAlign.center,
              style: context.type.callout,
            ),
          ),
          FcProgress(value: done, label: words.settingsStorageBringBack),
        ],
      ),
    );
  }
}

class _Privacy extends StatelessWidget {
  const _Privacy({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final colors = context.colors;
    // The link can stand anywhere in the sentence.
    const mark = '\u0000';
    final [before, after] = words.welcomePrivacy(mark).split(mark);
    final link = words.welcomePrivacyLink;
    final style = context.type.footnote.copyWith(color: colors.textSecondary);
    return Semantics(
      container: true,
      link: true,
      label: words.welcomePrivacy(link),
      onTap: onTap,
      excludeSemantics: true,
      child: Pressable(
        onTap: onTap,
        builder: (context, state) => FocusRing(
          visible: state.focused,
          radius: context.fc.shape.well,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: context.fc.target),
            child: Text.rich(
              TextSpan(
                children: [
                  wholeWordsIn(context, style, before),
                  wholeWordsIn(
                    context,
                    style,
                    link,
                    style: TextStyle(color: colors.accent),
                  ),
                  wholeWordsIn(context, style, after),
                ],
              ),
              textAlign: TextAlign.center,
              style: style,
            ),
          ),
        ),
      ),
    );
  }
}
