import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../app/native/native_dialogs.dart';
import '../fields/text_field.dart';
import 'dialog_route.dart';

/// Holds the text of a dialog and hands out what its buttons do.
class DialogAnswers extends StatefulWidget {
  const DialogAnswers({
    required this.content,
    required this.builder,
    super.key,
  });

  final DialogContent content;

  /// `field` is null if the dialog asks for no text. `choose` returns null for a
  /// button that cannot be used now.
  final Widget Function(
    BuildContext context,
    Widget? field,
    VoidCallback? Function(int index) choose,
  )
  builder;

  @override
  State<DialogAnswers> createState() => _DialogAnswersState();
}

class _DialogAnswersState extends State<DialogAnswers> {
  late final _text = TextEditingController.fromValue(
    TextEditingValue(
      text: _field?.text ?? '',
      // Typing replaces what is there.
      selection: TextSelection(
        baseOffset: 0,
        extentOffset: _field?.text.length ?? 0,
      ),
    ),
  );
  late var _empty = _text.text.trim().isEmpty;

  FcNativeField? get _field => widget.content.field;

  @override
  void initState() {
    super.initState();
    _text.addListener(_onText);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _onText() {
    final empty = _text.text.trim().isEmpty;
    if (empty != _empty) setState(() => _empty = empty);
  }

  VoidCallback? _choose(int index) {
    final button = widget.content.buttons[index];
    final missing =
        button.role != FcNativeButtonRole.cancel &&
        (_field?.required ?? false) &&
        _empty;
    return !button.enabled || missing
        ? null
        : () => Navigator.pop<FcNativeAnswer>(context, (
            index: index,
            text: _text.text,
          ));
  }

  @override
  Widget build(BuildContext context) {
    final field = _field;
    final preferred = widget.content.buttons.indexWhere(
      (button) => button.preferred,
    );
    return widget.builder(
      context,
      field == null
          ? null
          : FcTextField(
              controller: _text,
              hint: field.hint.isEmpty ? null : field.hint,
              secret: field.secret,
              pasteButton: field.secret,
              autofocus: true,
              autocorrect: !field.secret,
              textInputAction: TextInputAction.done,
              onSubmitted: preferred < 0
                  ? null
                  : (_) => _choose(preferred)?.call(),
            ),
      _choose,
    );
  }
}
