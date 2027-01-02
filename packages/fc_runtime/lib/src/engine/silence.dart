import '../services/cron/cron_result.dart' show CronResult;
import 'texts.dart' show silentReply;

/// How freely an answer is read as silence. That depends on whether the sign was
/// offered to the model, and on what is lost when it is taken for more than it
/// was meant to be.
enum SilenceRule {
  /// Nobody has told the model about the sign: only the sign itself, letter for
  /// letter. Everything else may be an answer about it.
  exact,

  /// Somebody wrote and may get no answer, such as in a group: the sign alone,
  /// however it is dressed. One that closes an answer is cut off.
  chat,

  /// News of work in the background comes to a chat: as in [chat], and an answer
  /// that opens with the sign and adds a few words is silent too.
  background,

  /// A routine, whose whole answer is silent with the sign alone on its first or
  /// last line, and with one that is damaged.
  unattended,
}

/// What an answer comes to. When it is silent, `text` is what was said beside
/// the sign, which nobody is sent; otherwise it is the answer without the sign.
typedef HeardAnswer = ({bool isSilent, String text});

/// Reads [whole] for the sign that there is nothing to say. Every place that has
/// to know asks here, so that no two of them disagree.
HeardAnswer readSilence(String whole, SilenceRule rule) {
  if (rule == SilenceRule.exact) {
    return whole.trim() == silentReply
        ? (isSilent: true, text: '')
        : (isSilent: false, text: whole);
  }
  final isUnattended = rule == SilenceRule.unattended;
  if (_isSign(whole, isWhole: true) || isUnattended && _isDamaged(whole)) {
    return (isSilent: true, text: '');
  }
  final head = _beforeClosingSign(whole);
  if (_isFailure(whole)) return (isSilent: false, text: head ?? whole);
  if (rule != SilenceRule.chat) {
    if (_afterOpeningSign(whole) case final rest?) {
      // Some models write the sign and then a whole report.
      final isNews = _isFailure(rest) || rest.trim().length >= _report;
      if (!isNews) {
        return (
          isSilent: true,
          text: (_beforeClosingSign(rest) ?? rest).trim(),
        );
      }
      return readSilence(rest, rule);
    }
  }
  if (head == null) return (isSilent: false, text: whole);
  return isUnattended ? (isSilent: true, text: head) : readSilence(head, rule);
}

/// Holds back what may still turn out to be the sign, because text that was
/// shown is never taken back.
final class SilenceGate {
  /// What was shown [before] is the beginning of the same answer.
  SilenceGate(this._rule, {String before = ''})
    : _hasBegun = before.isNotEmpty,
      _isOnNewLine = before.trimRight().length < before.lastIndexOf('\n') + 1;

  final SilenceRule _rule;
  bool _hasBegun;

  /// Whether [_held] begins a line, and not only what goes on in one.
  bool _isOnNewLine;
  String _held = '';

  /// Takes the next piece of the answer and returns what can be shown now.
  String add(String delta) {
    _held += delta;
    if (!_hasBegun) {
      if (_mayBeSilent(_held)) return '';
      _hasBegun = true;
      if (_rule != SilenceRule.exact && _rule != SilenceRule.chat) {
        _held = _afterOpeningSign(_held) ?? _held;
      }
    }
    final end = _rule == SilenceRule.exact ? _held.length : _endOfClear(_held);
    final clear = _held.substring(0, end);
    _held = _held.substring(end);
    _isOnNewLine = _isOnNewLine && clear.isEmpty;
    return clear;
  }

  /// What can still be shown when the answer breaks off: blank lines at its end,
  /// which decide how the rest is joined to it.
  String cut() {
    if (!_hasBegun || _held.trim().isNotEmpty) return '';
    final blank = _held;
    _held = '';
    return blank;
  }

  bool _mayBeSilent(String start) => _rule == SilenceRule.exact
      ? silentReply.startsWith(start.trim())
      : _mayBecomeSign(start, isWhole: true) ||
            _rule == SilenceRule.unattended && _mayBecomeDamaged(start) ||
            readSilence(start, _rule).isSilent;

  /// Where the last line begins if it can become the sign. Blank lines wait for
  /// what comes after them.
  int _endOfClear(String text) {
    final end = text.trimRight().length;
    final line = end == 0 ? -1 : text.lastIndexOf('\n', end - 1);
    if ((line >= 0 || _isOnNewLine) &&
        _mayBecomeSign(text.substring(line + 1))) {
      return line < 0 ? 0 : text.substring(0, line).trimRight().length;
    }
    return text.contains('\n', end) ? end : text.length;
  }
}

/// From this length on, what follows the sign is a report and no remark.
const int _report = 300;

/// No sign is longer, whatever surrounds it.
const int _longest = 64;

/// The signs that models use, those of other agents and the translations of
/// small models included, as [_plain] writes them.
const Set<String> _signs = {
  '[silent]', '[no_reply]', '[no reply]', '[静默]', '[沉默]', 'no_reply', //
};

/// Words that are a sign only as the whole answer and in capitals: "Silent." may
/// well be one.
const Set<String> _bareSigns = {'SILENT', 'NO REPLY'};

final RegExp _unseen = RegExp(r'\p{Cf}', unicode: true);
final RegExp _fence = RegExp(r'^\s*```\w*\n');
const String _edge = r'(?:(?![\[\]])[\p{P}\p{Sk}~\s])+';
final RegExp _edges = RegExp('^$_edge|$_edge\$', unicode: true);
final RegExp _padding = RegExp(r'(?<=\[)[\s\\]+|[\s\\]+(?=\])');

/// [text] without what models put around and into the sign: code, emphasis,
/// quotes, full stops, blanks and characters that nobody sees.
String _plain(String text) => text
    .replaceAll(_unseen, '')
    .replaceFirst(_fence, '')
    .replaceAll(RegExp('[［【]'), '[')
    .replaceAll(RegExp('[］】]'), ']')
    .replaceAll(_edges, '')
    .replaceAll(_padding, '');

bool _isSign(String text, {bool isWhole = false}) {
  if (text.trim().length > _longest) return false;
  final plain = _plain(text);
  return _signs.contains(plain.toLowerCase()) ||
      isWhole && _bareSigns.contains(plain);
}

bool _mayBecomeSign(String start, {bool isWhole = false}) {
  if (start.trim().length > _longest) return false;
  final plain = _plain(start);
  final small = plain.toLowerCase();
  return _signs.any((sign) => sign.startsWith(small)) ||
      isWhole && _bareSigns.any((sign) => sign.startsWith(plain));
}

bool _isFailure(String text) =>
    text.trimLeft().startsWith(CronResult.failureToken);

/// Everything before a last line that is only the sign, or null.
String? _beforeClosingSign(String text) {
  final trimmed = text.trimRight();
  final line = trimmed.lastIndexOf('\n');
  return line >= 0 && _isSign(trimmed.substring(line + 1))
      ? trimmed.substring(0, line).trimRight()
      : null;
}

final RegExp _opening = RegExp(
  '^\\s*([`*_~"\'“‘«]*)[\\[［【]\\s*'
  r'(?:silent|no[_ ]reply|静默|沉默)\s*[\]］】]',
  caseSensitive: false,
);

/// A mark that only joins the sign to what follows. A minus belongs to a number.
final RegExp _joint = RegExp(r'^[`*_~"”’»]*(?:[ \t]*(?:[.:;,!]|[—–-](?=\s)))*');

/// Everything after a sign in brackets that opens [text], or after one that is
/// alone on its first line, or null.
String? _afterOpeningSign(String text) {
  final visible = text.replaceAll(_unseen, '');
  if (_opening.firstMatch(visible) case final sign?) {
    return visible.substring(sign.end).replaceFirst(_joint, '').trimLeft();
  }
  final start = text.trimLeft();
  final line = start.indexOf('\n');
  return line >= 0 && _isSign(start.substring(0, line))
      ? start.substring(line + 1).trimLeft()
      : null;
}

const String _letters = 'silent';
final RegExp _damaged = RegExp(r'^\[([^\s\[\]]*)(\]?)$');
final RegExp _beginningOfDamaged = RegExp(r'^\[[^\s\[\]]{0,7}\]?$');

/// Whether [text] is one word in brackets that was the sign before a letter went
/// wrong or the end got lost. Only ever the whole answer: with more words beside
/// it, a word in brackets is a label.
bool _isDamaged(String text) {
  if (text.trim().length > _longest) return false;
  final word = _damaged.firstMatch(_plain(text).toLowerCase());
  if (word == null) return false;
  final letters = word[1]!;
  return word[2]!.isEmpty && _letters.startsWith(letters) ||
      _isNear(letters, _letters);
}

bool _mayBecomeDamaged(String start) =>
    start.trim().length <= _longest &&
    _beginningOfDamaged.hasMatch(_plain(start));

/// Whether one letter that is missing, too many, wrong or swapped with the next
/// one makes the whole difference.
bool _isNear(String a, String b) {
  var start = 0;
  while (start < a.length && start < b.length && a[start] == b[start]) {
    start++;
  }
  final (x, y) = (a.substring(start), b.substring(start));
  String from(String text, int index) =>
      index <= text.length ? text.substring(index) : '-';
  return x == y ||
      from(x, 1) == y ||
      x == from(y, 1) ||
      from(x, 1) == from(y, 1) ||
      x.length > 1 &&
          y.length > 1 &&
          x[0] == y[1] &&
          x[1] == y[0] &&
          x.substring(2) == y.substring(2);
}
