import 'package:flutter/widgets.dart';

import '../../foundation/colors.dart';
import '../../foundation/theme.dart';
import 'highlight.dart';
import 'languages.dart';

/// Lines of code, colored, that may still grow.
///
/// The text is set in pieces of [_piece] lines. A piece that is complete is never
/// colored or laid out again, so a long file costs the same per line as a short
/// one.
class CodeText extends StatefulWidget {
  const CodeText({
    required this.code,
    this.language = '',
    this.style,
    this.softWrap = false,
    super.key,
  });

  final String code;

  /// The name after the fence. Empty or unknown shows plain text.
  final String language;

  /// Added to the style of code.
  final TextStyle? style;

  /// Breaks long lines in place of making the text wider than the screen.
  final bool softWrap;

  @override
  State<CodeText> createState() => _CodeTextState();
}

class _CodeTextState extends State<CodeText> {
  static const _piece = 40;

  final _done = <Widget>[];

  /// How much of the code is in [_done], and the state of the lexer there.
  var _doneLength = 0;
  var _doneState = 0;
  Widget? _open;
  FcColors? _colors;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final colors = context.colors;
    if (_colors != colors) {
      _colors = colors;
      _restart();
    }
    _build();
  }

  @override
  void didUpdateWidget(CodeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    final grew = widget.code.startsWith(oldWidget.code);
    if (!grew ||
        widget.language != oldWidget.language ||
        widget.style != oldWidget.style ||
        widget.softWrap != oldWidget.softWrap) {
      _restart();
    } else if (widget.code.length == oldWidget.code.length) {
      return;
    }
    _build();
  }

  void _restart() {
    _done.clear();
    _doneLength = 0;
    _doneState = 0;
  }

  void _build() {
    final language = codeLanguage(widget.language);
    final lexer = language == null
        ? null
        : CodeLexer(language, state: _doneState);
    var lines = widget.code.substring(_doneLength).split('\n');
    while (lines.length > _piece) {
      final piece = lines.sublist(0, _piece);
      _done.add(_text(piece, lexer));
      _doneLength += piece.fold(0, (sum, line) => sum + line.length + 1);
      _doneState = lexer?.state ?? 0;
      lines = lines.sublist(_piece);
    }
    _open = _text(lines, lexer);
  }

  Widget _text(List<String> lines, CodeLexer? lexer) => _CodePiece(
    spans: highlightLines(lines, lexer, _colors!),
    style: widget.style,
    softWrap: widget.softWrap,
  );

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [..._done, _open!],
    ),
  );
}

class _CodePiece extends StatelessWidget {
  const _CodePiece({
    required this.spans,
    required this.style,
    required this.softWrap,
  });

  final List<InlineSpan> spans;
  final TextStyle? style;
  final bool softWrap;

  @override
  Widget build(BuildContext context) => RichText(
    text: TextSpan(
      style: DefaultTextStyle.of(context).style
          .merge(context.type.code)
          .copyWith(color: context.colors.text)
          .merge(style),
      children: spans,
    ),
    softWrap: softWrap,
    textScaler: MediaQuery.textScalerOf(context),
    selectionRegistrar: SelectionContainer.maybeOf(context),
    selectionColor: AgentTint.of(context).solid.withValues(alpha: 0.25),
  );
}
