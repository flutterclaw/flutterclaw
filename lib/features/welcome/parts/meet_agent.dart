import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart'
    show LengthLimitingTextInputFormatter, TextCapitalization, TextInputAction;
import 'package:flutter/widgets.dart';

import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import '../../agents/parts/hues.dart';
import 'first_agent.dart';

/// Who the first agent is. Everything has a good default, so that one tap is
/// enough.
class MeetAgentView extends StatefulWidget {
  const MeetAgentView({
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
  State<MeetAgentView> createState() => _MeetAgentViewState();
}

class _MeetAgentViewState extends State<MeetAgentView> {
  final _typing = FocusNode();

  @override
  void dispose() {
    _typing.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final MeetAgentView(:name, :hue, :character, :provider) = widget;
    const gap = EdgeInsets.only(top: FcSpace.x5);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListenableBuilder(
          listenable: Listenable.merge([name, _typing]),
          builder: (context, _) => _Hello(
            words.hello(character, nameOrUsual(name.text, words)),
            // Otherwise it would be read out after every letter.
            isLive: !_typing.hasFocus,
          ),
        ),
        FcSection(
          margin: gap,
          children: [
            FcFieldRow(
              label: words.welcomeName,
              controller: name,
              focusNode: _typing,
              inputFormatters: [
                LengthLimitingTextInputFormatter(mostLettersOfName),
              ],
              hint: words.welcomeDefaultName,
              autocorrect: false,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.done,
            ),
            FcRowSurface(
              child: _Hues(chosen: hue, onChosen: widget.onHue),
            ),
          ],
        ),
        Padding(
          padding: gap,
          child: FcChoice(
            label: words.welcomeCharacter,
            options: {
              for (final character in Character.values)
                character: words.character(character),
            },
            value: character,
            onChanged: widget.onCharacter,
          ),
        ),
        if (provider case final provider?)
          FcSection(
            margin: gap,
            children: [
              FcRow(
                title: words.welcomeAccount,
                value: provider,
                onTap: widget.onProvider,
              ),
            ],
          ),
      ],
    );
  }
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
  Widget build(BuildContext context) {
    final fc = context.fc;
    return SoftSize(
      alignment: Alignment.topCenter,
      child: Semantics(
        header: true,
        liveRegion: isLive,
        child: FcBalancedText(
          text,
          style: fc.type.title.copyWith(color: fc.colors.text),
        ),
      ),
    );
  }
}

class _Hues extends StatelessWidget {
  const _Hues({required this.chosen, required this.onChosen});

  final AgentHue chosen;
  final ValueChanged<AgentHue> onChosen;

  static const int _perRow = 5;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: context.words.agentsColor,
    child: Column(
      children: [
        for (var start = 0; start < AgentHue.values.length; start += _perRow)
          Row(
            children: [
              for (final hue in AgentHue.values.skip(start).take(_perRow))
                Expanded(
                  child: _Hue(
                    hue,
                    isChosen: hue == chosen,
                    onTap: () => onChosen(hue),
                  ),
                ),
            ],
          ),
      ],
    ),
  );
}

class _Hue extends StatelessWidget {
  const _Hue(this.hue, {required this.isChosen, required this.onTap});

  final AgentHue hue;
  final bool isChosen;
  final VoidCallback onTap;

  static const double _orb = 30;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    return Semantics(
      container: true,
      button: true,
      inMutuallyExclusiveGroup: true,
      checked: isChosen,
      label: context.words.hue(hue),
      onTap: onTap,
      excludeSemantics: true,
      child: Pressable(
        onTap: onTap,
        builder: (context, state) => SizedBox(
          height: fc.target,
          child: Center(
            child: FocusRing(
              visible: state.focused,
              radius: _orb,
              child: AnimatedContainer(
                duration: fc.motion.duration(FcMove.fade),
                padding: const EdgeInsets.all(FcSpace.x1),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    width: 2,
                    color: isChosen
                        ? fc.colors.hue(hue).solid
                        : fc.colors.hue(hue).solid.withValues(alpha: 0),
                  ),
                ),
                child: AgentOrb(hue: hue, size: _orb),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
