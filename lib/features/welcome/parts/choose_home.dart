import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/state/transfer_run.dart';
import '../../../words/words.dart';
import 'hero_text.dart';
import 'stage.dart';

/// What this app is, and the way to begin. An agent that lives elsewhere is
/// the rare case.
class ChooseHomeView extends StatelessWidget {
  const ChooseHomeView({
    required this.onPhone,
    required this.onOther,
    required this.onLookAround,
    required this.onBringBack,
    required this.onPrivacy,
    this.connecting,
    this.restore = const TransferIdle(),
    super.key,
  });

  final VoidCallback onPhone;

  /// The user has a server already, on another machine.
  final VoidCallback onOther;
  final VoidCallback onLookAround;

  /// A backup of another phone, or of this one before it was erased.
  final VoidCallback onBringBack;
  final VoidCallback onPrivacy;

  /// Name of the machine that was just connected and has not yet said which
  /// agents it has.
  final String? connecting;

  /// How far the backup is.
  final TransferState restore;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final type = context.type;
    final colors = context.colors;
    final connecting = this.connecting;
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
        if (connecting != null)
          Padding(
            padding: const EdgeInsets.all(FcSpace.x6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const FcSpinner(),
                const SizedBox(width: FcSpace.x3),
                Flexible(
                  child: Semantics(
                    liveRegion: true,
                    child: WholeWords(
                      words.welcomeConnecting(connecting),
                      style: type.body.copyWith(color: colors.textSecondary),
                    ),
                  ),
                ),
              ],
            ),
          )
        else ...[
          Appearing(
            index: 4,
            child: FcButton(
              label: words.welcomeSetUp,
              size: FcButtonSize.large,
              expand: true,
              onPressed: onPhone,
            ),
          ),
          const SizedBox(height: FcSpace.x2),
          Appearing(
            index: 4,
            child: WholeWords(
              words.welcomeSetUpAbout,
              textAlign: TextAlign.center,
              style: type.footnote.copyWith(color: colors.textSecondary),
            ),
          ),
          const SizedBox(height: FcSpace.x5),
          Appearing(
            index: 5,
            // Next to each other where there is room, so that the line below them
            // stays on the screen.
            child: Wrap(
              alignment: WrapAlignment.center,
              // Several ways, and not one sentence.
              spacing: FcSpace.x5,
              children: [
                FcButton(
                  label: switch (restore) {
                    TransferRunning(:final done) =>
                      words.settingsStorageRestoring(words.percent(done)),
                    _ => words.settingsStorageBringBack,
                  },
                  kind: FcButtonKind.plain,
                  size: FcButtonSize.small,
                  onPressed: restore is TransferRunning ? null : onBringBack,
                ),
                FcButton(
                  label: words.welcomeLookAround,
                  kind: FcButtonKind.plain,
                  size: FcButtonSize.small,
                  onPressed: onLookAround,
                ),
                FcButton(
                  label: words.welcomeHaveServer,
                  kind: FcButtonKind.plain,
                  size: FcButtonSize.small,
                  onPressed: onOther,
                ),
              ],
            ),
          ),
          const SizedBox(height: FcSpace.x2),
          Appearing(index: 6, child: _Privacy(onTap: onPrivacy)),
        ],
      ],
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
