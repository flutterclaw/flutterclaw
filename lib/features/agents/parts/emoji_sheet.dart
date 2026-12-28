import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';

/// Lets the user choose the emoji of an agent. Null when they close the sheet,
/// empty when they want none.
Future<String?> showEmojiSheet(
  BuildContext context, {
  required String chosen,
}) => showFcSheet(
  context,
  title: context.words.agentsEmoji,
  initial: 0.6,
  builder: (context) => _EmojiSheet(chosen: chosen),
);

/// Faces that suit somebody who helps. Any other can be typed.
const String _suggested =
    '🦞🐙🦊🐼🦉🐝🐢🐬🦋🐧🦄🐉'
    '🤖👾🧠👻🧚🧙🕵️👩‍🚀🥷🧑‍🍳🧑‍🎨🧑‍🔬'
    '🔭🧭🗺️📚✏️🎨🎧🎬🔧🧪📈🗂️'
    '🌱🪴🌻🌵🍀🍋🍓🥐☕🍜🧁🧉'
    '⚡🔥✨🌙🌈🪐❄️🌊💎🎲🚀🏡';

class _EmojiSheet extends StatelessWidget {
  const _EmojiSheet({required this.chosen});

  final String chosen;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final all = _suggested.characters.toList();
    // The grid makes them narrower than this until the last one fits.
    final cell = MediaQuery.textScalerOf(context).scale(FcSpace.x12) + 10;
    return CustomScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(
            FcSpace.x4,
            FcSpace.x2,
            FcSpace.x4,
            FcSpace.x4,
          ),
          sliver: SliverToBoxAdapter(
            child: FcTextField(
              hint: words.agentsEmojiOther,
              autocorrect: false,
              inputFormatters: const [_OneSymbol()],
              onSubmitted: (text) {
                if (text.trim().isNotEmpty) Navigator.pop(context, text.trim());
              },
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: FcSpace.x4),
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: cell,
              mainAxisExtent: cell,
            ),
            itemCount: all.length,
            itemBuilder: (context, index) => _Emoji(
              all[index],
              isChosen: all[index] == chosen,
              onTap: () => Navigator.pop(context, all[index]),
            ),
          ),
        ),
        if (chosen.isNotEmpty)
          SliverToBoxAdapter(
            child: FcSection(
              children: [
                FcButtonRow(
                  label: words.agentsEmojiNone,
                  onPressed: () => Navigator.pop(context, ''),
                ),
              ],
            ),
          ),
        const SliverSafeArea(
          top: false,
          minimum: EdgeInsets.only(bottom: FcSpace.x4),
          sliver: SliverToBoxAdapter(),
        ),
      ],
    );
  }
}

class _Emoji extends StatelessWidget {
  const _Emoji(this.emoji, {required this.isChosen, required this.onTap});

  final String emoji;
  final bool isChosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    selected: isChosen,
    label: emoji,
    onTap: onTap,
    excludeSemantics: true,
    child: Pressable(
      onTap: onTap,
      builder: (context, state) => FocusRing(
        visible: state.focused,
        radius: context.fc.shape.well,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: isChosen ? context.colors.accentContainer : null,
            shape: context.fc.shape.rounded(context.fc.shape.well),
          ),
          // With large text there are fewer in a row, but not so few that each
          // has all the room it wants.
          child: Padding(
            padding: const EdgeInsets.all(FcSpace.x1),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(emoji, style: context.type.largeTitle),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Keeps the last symbol that was typed, however many parts it is made of.
/// Letters and digits are no faces, although some keyboards offer nothing else.
class _OneSymbol extends TextInputFormatter {
  const _OneSymbol();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final symbols = newValue.text.characters.where(
      (symbol) => symbol.trim().isNotEmpty,
    );
    final last = symbols.isEmpty ? '' : symbols.last;
    return TextEditingValue(
      text: last,
      selection: TextSelection.collapsed(offset: last.length),
    );
  }
}
