import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../app/strings.dart';
import '../../foundation/icons.dart';
import '../../foundation/large_text.dart';
import '../button.dart';
import 'resting_cursor.dart';

/// What every kind of field has in common, handed to the part that draws it.
@immutable
final class FieldParts {
  const FieldParts({
    required this.controller,
    required this.focusNode,
    required this.obscured,
    required this.tools,
    required this.formatters,
  });

  final TextEditingController controller;
  final FocusNode focusNode;

  /// Whether the text is shown as dots.
  final bool obscured;

  /// Buttons at the end of the field: paste, show, hide, clear.
  final List<Widget> tools;

  final List<TextInputFormatter> formatters;
}

/// Owns the controller and the focus of a field if nobody else does, and its
/// buttons.
class FieldCore extends StatefulWidget {
  const FieldCore({
    required this.builder,
    this.controller,
    this.focusNode,
    this.secret = false,
    this.enabled = true,
    this.pasteButton = false,
    this.trailing,
    this.clearButton = false,
    this.isOneLine = true,
    this.onChanged,
    this.formatters,
    super.key,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final bool secret;
  final bool enabled;
  final bool pasteButton;

  /// Stands behind the other tools.
  final Widget? trailing;
  final bool clearButton;

  /// It takes no line breaks, also when it is higher than one line.
  final bool isOneLine;
  final ValueChanged<String>? onChanged;
  final List<TextInputFormatter>? formatters;
  final Widget Function(BuildContext context, FieldParts parts) builder;

  @override
  State<FieldCore> createState() => _FieldCoreState();
}

class _FieldCoreState extends State<FieldCore> {
  TextEditingController? _ownController;
  FocusNode? _ownFocus;
  var _shown = false;
  late bool _empty;

  TextEditingController get _controller =>
      widget.controller ?? (_ownController ??= TextEditingController());

  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onText);
    _empty = _controller.text.isEmpty;
  }

  @override
  void didUpdateWidget(FieldCore oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      (oldWidget.controller ?? _ownController)?.removeListener(_onText);
      if (widget.controller != null) {
        _ownController?.dispose();
        _ownController = null;
      } else {
        _ownController = TextEditingController.fromValue(
          oldWidget.controller!.value,
        );
      }
      _controller.addListener(_onText);
      _empty = _controller.text.isEmpty;
    }
    if (widget.focusNode != null && _ownFocus != null) {
      _ownFocus!.dispose();
      _ownFocus = null;
    }
    if (!widget.secret) _shown = false;
  }

  @override
  void dispose() {
    _controller.removeListener(_onText);
    _ownController?.dispose();
    _ownFocus?.dispose();
    super.dispose();
  }

  /// Only the first and the last letter change the buttons.
  void _onText() {
    final empty = _controller.text.isEmpty;
    if (empty != _empty) setState(() => _empty = empty);
  }

  List<TextInputFormatter> get _formatters => [
    if (widget.isOneLine) FilteringTextInputFormatter.singleLineFormatter,
    ...?widget.formatters,
  ];

  void _put(String text) {
    var value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    for (final formatter in _formatters) {
      value = formatter.formatEditUpdate(_controller.value, value);
    }
    _controller.value = value;
    widget.onChanged?.call(value.text);
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (!mounted || text == null || text.isEmpty) return;
    // Keys are copied together with the line they stand on.
    _put(widget.secret ? text.trim() : text);
    _focus.requestFocus();
  }

  void _clear() {
    _put('');
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.strings;
    final field = widget.builder(
      context,
      FieldParts(
        controller: _controller,
        focusNode: _focus,
        obscured: widget.secret && !_shown,
        formatters: _formatters,
        tools: [
          if (widget.pasteButton && _empty && widget.enabled)
            FcButton(
              label: strings.paste,
              kind: FcButtonKind.plain,
              size: FcButtonSize.small,
              onPressed: _paste,
            ),
          if (widget.secret && !_empty)
            FcIconButton(
              icon: _shown ? FcIcon.hide : FcIcon.show,
              label: _shown ? strings.hide : strings.show,
              onPressed: () => setState(() => _shown = !_shown),
            ),
          if (widget.clearButton && !_empty && widget.enabled)
            FcIconButton(
              icon: FcIcon.close,
              label: strings.clear,
              size: FcButtonSize.small,
              quiet: true,
              onPressed: _clear,
            ),
          ?widget.trailing,
        ],
      ),
    );
    return RestingCursor(
      controller: _controller,
      focusNode: _focus,
      child: field,
    );
  }
}

/// How high a field is, and which keyboard it brings.
///
/// In large text one line grows with what is written, or nobody would see the end of
/// an address. Enter still does the same: the keyboard is not the one for several
/// lines.
({int min, int max, TextInputType? keyboardType}) heightOfField(
  BuildContext context, {
  required bool secret,
  required int lines,
  required int? maxLines,
  required TextInputType? keyboardType,
}) {
  if (secret) return (min: 1, max: 1, keyboardType: keyboardType);
  final max = maxLines ?? lines;
  return max == 1 && hasLargeText(context)
      ? (
          min: 1,
          max: linesFor(context, 2),
          keyboardType: keyboardType ?? TextInputType.text,
        )
      : (min: lines, max: max, keyboardType: keyboardType);
}

/// How many lines a hint gets that is longer than a field of one line. Null where
/// the field decides: with the usual text a hint fits, or its author has to shorten
/// it.
int? linesOfHint(BuildContext context, {required bool isOneLine}) =>
    isOneLine && hasLargeText(context) ? 4 : null;
