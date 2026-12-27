import 'dart:math' as math;

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';
import 'emoji_sheet.dart';
import 'hues.dart';

/// How an agent looks and what it is called, while the user decides about it.
final class FaceDraft extends ChangeNotifier {
  FaceDraft({
    String name = '',
    String description = '',
    this._emoji = '',
    this._hue = AgentHue.wing,
  }) : name = TextEditingController(text: name),
       description = TextEditingController(text: description) {
    this.name.addListener(_onName);
  }

  /// The longest name the runtime takes.
  static const int longestName = 80;

  final TextEditingController name;
  final TextEditingController description;

  /// Of the field for the [name].
  final FocusNode nameFocus = FocusNode();

  String get emoji => _emoji;
  String _emoji;
  set emoji(String next) {
    if (next == _emoji) return;
    _emoji = next;
    notifyListeners();
  }

  AgentHue get hue => _hue;
  AgentHue _hue;
  set hue(AgentHue next) {
    if (next == _hue) return;
    _hue = next;
    notifyListeners();
  }

  /// Said below the field once the user has tried to go on without a name.
  bool get lacksName => _lacksName;
  bool _lacksName = false;

  /// Whether there is a name. If not, the field says so and comes into view.
  bool check() {
    _lacksName = trimmedName.isEmpty;
    if (_lacksName) {
      nameFocus.requestFocus();
      notifyListeners();
    }
    return !_lacksName;
  }

  String get trimmedName => name.text.trim();

  void _onName() {
    if (!_lacksName || trimmedName.isEmpty) return;
    _lacksName = false;
    notifyListeners();
  }

  @override
  void dispose() {
    name.dispose();
    nameFocus.dispose();
    description.dispose();
    super.dispose();
  }
}

/// The orb of a [FaceDraft]. A tap changes its emoji.
class FacePreview extends StatelessWidget {
  const FacePreview(this.draft, {this.size = 112, super.key});

  final FaceDraft draft;

  /// It gets smaller on a small phone, where the rest has to be in sight as well.
  final double size;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final size = MediaQuery.sizeOf(context).height < 700
        ? math.min(this.size, 88.0)
        : this.size;
    Future<void> choose() async {
      final emoji = await showEmojiSheet(context, chosen: draft.emoji);
      if (emoji != null) draft.emoji = emoji;
    }

    return Center(
      heightFactor: 1,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: GestureDetector(
              onTap: choose,
              child: ListenableBuilder(
                listenable: draft,
                builder: (context, _) => AgentOrb(
                  hue: draft.hue,
                  emoji: draft.emoji.isEmpty ? null : draft.emoji,
                  size: size,
                ),
              ),
            ),
          ),
          const SizedBox(height: FcSpace.x2),
          FcButton(
            label: words.agentsEmojiChoose,
            kind: FcButtonKind.plain,
            size: FcButtonSize.small,
            onPressed: choose,
          ),
        ],
      ),
    );
  }
}

/// The color of a [FaceDraft].
class FaceHue extends StatelessWidget {
  const FaceHue(this.draft, {super.key});

  final FaceDraft draft;

  @override
  Widget build(BuildContext context) => FcRowSurface(
    padding: const EdgeInsets.symmetric(
      horizontal: FcSpace.x2,
      vertical: FcSpace.x2,
    ),
    child: ListenableBuilder(
      listenable: draft,
      builder: (context, _) =>
          HuePicker(value: draft.hue, onChanged: (hue) => draft.hue = hue),
    ),
  );
}
