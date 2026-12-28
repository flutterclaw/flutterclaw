import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/state/transfer_run.dart';
import '../../../words/words.dart';
import 'hero_text.dart';
import 'stage.dart';

/// "Where does your agent live?", with three answers.
class ChooseHomeView extends StatelessWidget {
  const ChooseHomeView({
    required this.onPhone,
    required this.onComputer,
    required this.onLookAround,
    required this.onBringBack,
    required this.onPrivacy,
    this.connecting,
    this.restore = const TransferIdle(),
    super.key,
  });

  final VoidCallback onPhone;
  final VoidCallback onComputer;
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
            child: _Home(
              icon: FcIcon.phone,
              title: words.welcomeOnPhone,
              about: words.welcomeOnPhoneAbout,
              onTap: onPhone,
            ),
          ),
          const SizedBox(height: FcSpace.x3),
          Appearing(
            index: 5,
            child: _Home(
              icon: FcIcon.computer,
              title: words.welcomeOnComputer,
              about: words.welcomeOnComputerAbout,
              onTap: onComputer,
            ),
          ),
          const SizedBox(height: FcSpace.x3),
          Appearing(
            index: 6,
            // Next to each other where there is room, so that the line below them
            // stays on the screen.
            child: Wrap(
              alignment: WrapAlignment.center,
              // Two ways, and not one sentence.
              spacing: FcSpace.x5,
              children: [
                FcButton(
                  label: words.welcomeLookAround,
                  kind: FcButtonKind.plain,
                  size: FcButtonSize.small,
                  onPressed: onLookAround,
                ),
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
              ],
            ),
          ),
          const SizedBox(height: FcSpace.x2),
          Appearing(index: 7, child: _Privacy(onTap: onPrivacy)),
        ],
      ],
    );
  }
}

/// One place where an agent can live. The whole card is the button.
class _Home extends StatelessWidget {
  const _Home({
    required this.icon,
    required this.title,
    required this.about,
    required this.onTap,
  });

  final FcIcon icon;
  final String title;
  final String about;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final colors = fc.colors;
    final symbol = DecoratedBox(
      decoration: BoxDecoration(
        color: colors.accentContainer,
        shape: BoxShape.circle,
      ),
      child: Padding(
        padding: const EdgeInsets.all(FcSpace.x3),
        child: FcIconView(
          icon,
          size: symbolSize(context, 24),
          color: colors.onAccentContainer,
        ),
      ),
    );
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        WholeWords(title, style: fc.type.headline.copyWith(color: colors.text)),
        const SizedBox(height: 2),
        WholeWords(
          about,
          style: fc.type.callout.copyWith(color: colors.textSecondary),
        ),
      ],
    );
    return FcCard(
      onTap: onTap,
      semanticLabel: '$title. $about',
      // One word can need the whole width.
      child: hasHugeText(context)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: FcSpace.x3,
              children: [symbol, text],
            )
          : Row(
              children: [
                symbol,
                const SizedBox(width: FcSpace.x4),
                Expanded(child: text),
                if (fc.isApple) ...[
                  const SizedBox(width: FcSpace.x2),
                  FcIconView(
                    FcIcon.next,
                    size: symbolSize(context, 16),
                    color: colors.textTertiary,
                  ),
                ],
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
