import 'package:markdown/markdown.dart' as md;

/// Whether the signs from [start] to [end] can begin or end bold or struck text
/// although the rule of CommonMark says no.
///
/// That rule tells the beginning from the end by the spaces around words, and
/// Chinese, Japanese and Korean have none: in `**注意：**请` the second pair
/// stands between a mark and a letter, and would begin something. Between ASCII
/// characters this only changes what follows the mark at the end of a phrase, as
/// in `**Note:**text`, so that `(x+1)**2` and `f(**a)` stay what they are. A
/// single sign always follows the strict rule.
({bool opens, bool closes}) looseFlanks(String text, int start, int end) {
  const none = (opens: false, closes: false);
  if (end - start < 2 || start == 0 || end >= text.length) return none;
  final before = text[start - 1];
  final after = text[end];
  if (_space.hasMatch(before) || _space.hasMatch(after)) return none;
  final around = '$before$after';
  return switch ((_word.hasMatch(before), _word.hasMatch(after))) {
    (true, false) => (
      opens: _foreign.hasMatch(around) && !_closing.hasMatch(after),
      closes: false,
    ),
    (false, true) => (
      opens: false,
      closes:
          (_foreign.hasMatch(around) || _endOfPhrase.hasMatch(around)) &&
          !_opening.hasMatch(before),
    ),
    _ => none,
  };
}

final _space = RegExp(r'\s');
final _word = RegExp(r'[\p{L}\p{N}]', unicode: true);
final _opening = RegExp(r'[\p{Ps}\p{Pi}]', unicode: true);
final _closing = RegExp(r'[\p{Pe}\p{Pf}]', unicode: true);
final _foreign = RegExp(r'[^\x00-\x7f]');
final _endOfPhrase = RegExp(r'^(?:[:;!?]|[.,][a-zA-Z])');

/// Two or more asterisks or tildes, which [looseFlanks] gives more chances than
/// the parser does.
final class LooseEmphasisSyntax extends md.DelimiterSyntax {
  LooseEmphasisSyntax.asterisk()
    : super(
        r'\*{2,}',
        requiresDelimiterRun: true,
        allowIntraWord: true,
        startCharacter: 0x2A,
        tags: [md.DelimiterTag('em', 1), md.DelimiterTag('strong', 2)],
      );

  LooseEmphasisSyntax.tilde()
    : super(
        '~{2,}',
        requiresDelimiterRun: true,
        allowIntraWord: true,
        startCharacter: 0x7E,
        tags: [md.DelimiterTag('del', 1), md.DelimiterTag('del', 2)],
      );

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final end = parser.pos + match[0]!.length;
    final (:opens, :closes) = looseFlanks(parser.source, parser.pos, end);
    if (!opens && !closes) return super.onMatch(parser, match);
    final text = md.Text(match[0]!);
    final strict = md.DelimiterRun.tryParse(
      parser,
      parser.pos,
      end,
      syntax: this,
      node: text,
      allowIntraWord: allowIntraWord,
      tags: tags!,
    );
    parser
      ..pushDelimiter(
        _LooseRun(
          node: text,
          char: parser.charAt(parser.pos),
          syntax: this,
          tags: tags!,
          canOpen: opens || (strict?.canOpen ?? false),
          canClose: closes || (strict?.canClose ?? false),
        ),
      )
      ..addNode(text);
    return true;
  }
}

final class _LooseRun implements md.DelimiterRun {
  _LooseRun({
    required this.node,
    required this.char,
    required this.syntax,
    required this.tags,
    required this.canOpen,
    required this.canClose,
  });

  @override
  md.Text node;

  @override
  final int char;

  @override
  final md.DelimiterSyntax syntax;

  @override
  final List<md.DelimiterTag> tags;

  @override
  final bool canOpen;

  @override
  final bool canClose;

  @override
  bool isActive = true;

  @override
  bool get allowIntraWord => true;

  @override
  int get length => node.text.length;
}
