import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart'
    show LengthLimitingTextInputFormatter, TextCapitalization, TextInputAction;
import 'package:flutter/widgets.dart';

import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import '../../agents/parts/hues.dart';
import 'first_agent.dart';
import 'moving.dart' show WelcomeHeading;

/// What the first agent is called. Everything has a good default, so that one
/// tap is enough, and what hardly anybody changes here is folded.
class NameAssistantView extends StatefulWidget {
  const NameAssistantView({
    required this.name,
    required this.hue,
    required this.onHue,
    required this.character,
    required this.onCharacter,
    required this.provider,
    required this.onProvider,
    super.key,
  });

  final TextEditingController name;
  final AgentHue hue;
  final ValueChanged<AgentHue> onHue;
  final Character character;
  final ValueChanged<Character> onCharacter;

  /// The company whose models it uses. Null when the phone does not say.
  final String? provider;
  final VoidCallback onProvider;

  @override
  State<NameAssistantView> createState() => _NameAssistantViewState();
}

class _NameAssistantViewState extends State<NameAssistantView> {
  final _typing = FocusNode();
  final _customize = GlobalKey();
  bool _isOpen = false;

  @override
  void dispose() {
    _typing.dispose();
    super.dispose();
  }

  void _fold() {
    _typing.unfocus();
    setState(() => _isOpen = !_isOpen);
    if (!_isOpen) return;
    // What has opened would lie below the button of the page.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _customize.currentContext;
      if (row == null || !row.mounted) return;
      final motion = row.fc.motion;
      unawaited(
        Scrollable.ensureVisible(
          row,
          duration: motion.reduced
              ? Duration.zero
              : motion.duration(FcMove.large),
          curve: motion.curve,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    const gap = EdgeInsets.only(top: FcSpace.x5);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WelcomeHeading(
          title: words.welcomeNameTitle,
          text: words.welcomeNameAbout,
        ),
        FcSection(
          margin: const EdgeInsets.only(top: FcSpace.x6),
          children: [
            FcFieldRow(
              label: words.welcomeName,
              controller: widget.name,
              focusNode: _typing,
              inputFormatters: [
                LengthLimitingTextInputFormatter(mostLettersOfName),
              ],
              hint: words.welcomeDefaultName,
              hintCounts: true,
              autocorrect: false,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.done,
            ),
          ],
        ),
        const SizedBox(height: FcSpace.x3),
        _Ideas(widget.name),
        Padding(
          key: _customize,
          // Where the last row is not seen through the shade above the button.
          padding: const EdgeInsets.only(bottom: FcSpace.x6),
          child: FcSection(
            margin: gap,
            children: [
              FcRow(
                title: words.welcomeCustomize,
                subtitle: _isOpen ? null : words.welcomeCustomizeAbout,
                trailing: FcRowArrow.fold(isOpen: _isOpen),
                disclosure: false,
                onTap: _fold,
              ),
              if (_isOpen) ..._choices(context),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _choices(BuildContext context) {
    final words = context.words;
    final NameAssistantView(:name, :hue, :character, :provider) = widget;
    return [
      _Titled(
        title: words.agentsColor,
        child: HuePicker(value: hue, onChanged: widget.onHue),
      ),
      _Titled(
        title: words.welcomeCharacter,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: FcSpace.x3,
          children: [
            FcChoice(
              label: words.welcomeCharacter,
              options: {
                for (final character in Character.values)
                  character: words.character(character),
              },
              value: character,
              onChanged: widget.onCharacter,
            ),
            ListenableBuilder(
              listenable: Listenable.merge([name, _typing]),
              builder: (context, _) => _Hello(
                words.hello(character, nameOrUsual(name.text, words)),
                // Otherwise it would be read out after every letter.
                isLive: !_typing.hasFocus,
              ),
            ),
          ],
        ),
      ),
      if (provider case final provider?)
        FcRow(
          title: words.welcomeAccount,
          value: provider,
          onTap: widget.onProvider,
        ),
    ];
  }
}

/// Names for those who cannot think of one. The one in the field is marked, and
/// a second tap takes it out again.
class _Ideas extends StatelessWidget {
  const _Ideas(this.name);

  final TextEditingController name;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: name,
    builder: (context, _) => Wrap(
      alignment: WrapAlignment.center,
      spacing: FcSpace.x2,
      runSpacing: FcSpace.x2,
      children: [
        for (final idea in context.words.nameIdeas)
          FcChip(
            label: idea,
            selected: name.text.trim() == idea,
            onTap: () {
              FcHaptics.selection();
              final text = name.text.trim() == idea ? '' : idea;
              name.value = TextEditingValue(
                text: text,
                selection: TextSelection.collapsed(offset: text.length),
              );
            },
          ),
      ],
    ),
  );
}

/// Something to choose, in a row of its own below what it is about.
class _Titled extends StatelessWidget {
  const _Titled({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => FcRowSurface(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: FcSpace.x2,
      children: [
        WholeWords(title, style: context.type.body),
        child,
      ],
    ),
  );
}

/// The company of the model that answers, or the one that could.
String? providerInUse(BuildContext context, Accounts accounts) {
  final id = accounts.models.watch(context).model?.provider;
  final connected = accounts.all.watch(context).where((a) => a.isConfigured);
  return (connected.where((a) => a.id == id).firstOrNull ??
          connected.firstOrNull)
      ?.name;
}

/// Longer names are cut in every list.
const int mostLettersOfName = 40;

/// An empty field stands for the name in its hint.
String nameOrUsual(String text, Words words) =>
    text.trim().isEmpty ? words.welcomeDefaultName : text.trim();

/// What the agent says, in its own voice. Answers every change at once.
class _Hello extends StatelessWidget {
  const _Hello(this.text, {required this.isLive});

  final String text;

  /// Whether a screen reader says it when it changes.
  final bool isLive;

  @override
  Widget build(BuildContext context) => SoftSize(
    child: Semantics(
      container: true,
      liveRegion: isLive,
      child: WholeWords(
        text,
        style: context.type.callout.copyWith(
          color: context.colors.textSecondary,
        ),
      ),
    ),
  );
}
