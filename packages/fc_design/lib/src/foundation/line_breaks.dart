import 'line_breaks_of_east.dart';

/// [text] with its lines ending where a reader expects it.
///
/// Flutter breaks a line by the rules of Unicode, which know letters but not words:
/// "Wi-Fi" ends a line after its hyphen, a time after its number, and Korean and
/// Japanese between any two syllables. Invisible joiners prevent that, and invisible
/// spaces show where a name that is longer than a line may break.
///
/// Both are only for the eye: what is read aloud, copied or compared needs the text
/// without them. Text that needs none is returned as it is, after one look at its
/// characters.
///
/// [size] is that of the letters on the screen. The larger they are, the shorter is
/// what can stay in one piece.
String withWholeWords(String text, {double? size}) {
  final found = _lookAt(text);
  if (found == 0) return text;
  final room = _column / (size ?? _usualSize);
  var shown = text;
  if (found & _signs != 0) shown = _Names(shown, room * _lettersInEm).write();
  if (found & _thai != 0) shown = withWholeThai(shown);
  if (found & _eastern != 0) shown = withWholeEastern(shown, room);
  return shown == text ? text : shown;
}

/// Whether [withWholeWords] may change [text]. Most texts need nothing.
bool needsWholeWords(String text) => _lookAt(text) != 0;

const double _usualSize = 17;

/// The width of a line on a small phone, inside of a card.
const double _column = 300;

/// A letter of an alphabet is about half as wide as it is high.
const double _lettersInEm = 1.9;

const int _signs = 1;
const int _thai = 2;
const int _eastern = 4;

/// What there is in [text] that has rules of its own. This runs for every text of
/// every page.
int _lookAt(String text) {
  var found = 0;
  final length = text.length;
  for (var index = 0; index < length; index++) {
    final unit = text.codeUnitAt(index);
    if (unit < 0x80) {
      // Letters, spaces and the end of a sentence.
      if (unit > 0x39 && unit != 0x5F || unit < 0x2D) continue;
      final next = index + 1 < length ? text.codeUnitAt(index + 1) : 0;
      final isSign = switch (unit) {
        _hyphen || 0x2F || 0x5F => true,
        0x2E => next > _space,
        // A number is next to a space, or one of two with a dash.
        _ =>
          next == _space ||
              next == 0x2E ||
              next == _enDash ||
              index > 0 && text.codeUnitAt(index - 1) == _space,
      };
      if (isSign) found |= _signs;
    } else if (unit >= 0x2E80) {
      // Emoji and other pairs have no rules.
      if (unit < 0xD800 || unit > 0xDFFF) found |= _eastern;
    } else if (unit >= 0x0E00 && unit < 0x0E80) {
      found |= _thai;
    } else if (unit == 0xB7 || unit == 0x2013 || unit == 0x2014) {
      found |= _signs;
    }
  }
  return found;
}

const int _space = 0x20;
const int _hyphen = 0x2D;
const int _enDash = 0x2013;

/// Numbers with their unit, and names of files, commands, codes and addresses.
final class _Names {
  _Names(this._text, this._room);

  final String _text;

  /// How many letters a line has.
  final double _room;

  final StringBuffer _shown = StringBuffer();

  String write() {
    var at = 0;
    while (at < _text.length) {
      final end = _endOfName(at);
      if (end > at) {
        _writeName(_text.substring(at, end));
        at = end;
        continue;
      }
      final unit = _text.codeUnitAt(at);
      if (unit == _space && _staysTogether(at)) {
        _shown.write('\u00A0');
      } else {
        _shown.writeCharCode(unit);
        // "9:00–10:00"
        if (unit == _enDash && _isDigitAt(at - 1) && _isDigitAt(at + 1)) {
          _shown.write(lineJoiner);
        }
      }
      at++;
    }
    return _shown.toString();
  }

  /// A name ends at a space, at a quotation mark and at a letter of the East.
  int _endOfName(int start) {
    var end = start;
    while (end < _text.length) {
      final unit = _text.codeUnitAt(end);
      if (unit <= _space || unit == 0xA0 || unit == 0xB7 || unit >= 0x0E00) {
        break;
      }
      end++;
    }
    return end;
  }

  bool _isDigitAt(int at) =>
      at >= 0 && at < _text.length && isDigit(_text.codeUnitAt(at));

  /// Whether no line ends at the space [at].
  bool _staysTogether(int at) {
    if (at == 0 || at + 1 >= _text.length) return false;
    final before = _text.codeUnitAt(at - 1);
    final after = _text.codeUnitAt(at + 1);
    // The dot between two facts and a dash stay with what is before them.
    if (after == 0xB7 || after == _enDash || after == 0x2014) {
      return before > _space &&
          at + 2 < _text.length &&
          _text.codeUnitAt(at + 2) == _space;
    }
    final isAfterNumber =
        isDigit(before) || before == 0x2E && _isDigitAt(at - 2);
    if (!isAfterNumber && !isDigit(after)) return false;
    final first = _wordBefore(at);
    if (isAfterNumber) {
      if (first.length > _longestNumber || !_number.hasMatch(first)) {
        return false;
      }
      // "3 个": what counts is one character.
      if (isHan(after)) return true;
      final unit = _wordAfter(at);
      return first.length + 1 + unit.length <= _room * _part &&
          _unit.hasMatch(unit);
    }
    // "Mar 12" and "13 thg 4"
    if (!_dayOrCount.hasMatch(_wordAfter(at))) return false;
    return _month.hasMatch(first) ||
        first.length <= 3 &&
            _shortWord.hasMatch(first) &&
            _isDigitAt(at - first.length - 2);
  }

  String _wordBefore(int at) =>
      _text.substring(_text.lastIndexOf(_gap, at - 1) + 1, at);

  String _wordAfter(int at) {
    final end = _text.indexOf(_gap, at + 1);
    return _text.substring(at + 1, end < 0 ? _text.length : end);
  }

  static final RegExp _gap = RegExp(r'\s');
  static const int _longestNumber = 10;
  static final RegExp _number = RegExp(r'^[(“„«]?\d[\d.,:/]*$');
  static const String _letters = r'A-Za-z\u00C0-\u1FFF\uAC00-\uD7A3';
  static final RegExp _unit = RegExp('^[$_letters.%°€]{1,7}[$_after]*\$');
  static const String _after = '.,;:!?)”“»';
  static final RegExp _dayOrCount = RegExp('^[0-9]{1,2}[$_after]*\$');
  static final RegExp _month = RegExp(r'^[A-Z][a-z]{2}\.?$');
  static final RegExp _shortWord = RegExp('^[$_letters]+\$');

  /// Of a line that a name can have without leaving too much of the line before
  /// it empty.
  static const double _part = 0.7;

  void _writeName(String name) {
    if (_isAddress.hasMatch(name) && name.length > _room * _part) {
      _shown.write(
        name.replaceAllMapped(_placeToEnd, (sign) => '${sign[0]}$lineEnd'),
      );
      return;
    }
    if (!name.contains(_break)) {
      _shown.write(name);
      return;
    }
    final isCode = _code.hasMatch(name) && name.length <= _room;
    final first = name.indexOf(_letterOrDigit);
    if (first < 0) {
      _shown.write(name);
      return;
    }
    for (var index = 0; index < name.length; index++) {
      final unit = name.codeUnitAt(index);
      _shown.writeCharCode(unit);
      if (unit != _hyphen && unit != 0x2F) continue;
      if (index + 1 == name.length) continue;
      final next = name.codeUnitAt(index + 1);
      // No line ends before a digit. And Arabic letters would change their shape
      // beside a joiner.
      if (isDigit(next) || next >= 0x0590) continue;
      if (index < first ||
          isCode ||
          index - first <= _short &&
              !name.substring(first, index).contains(_break) ||
          _isShortEnd(name.substring(index + 1))) {
        _shown.write(lineJoiner);
      }
    }
  }

  static final RegExp _break = RegExp('[-/]');
  static final RegExp _letterOrDigit = RegExp(
    r'[^\x00-\x2F\x3A-\x40\x5B-\x60]',
  );

  /// "example.com", "agent.max_turns", "a@b.c", "a/b/c"
  static final RegExp _isAddress = RegExp(
    r'[A-Za-z0-9][._@][A-Za-z0-9]|/.+/|:.*/',
  );
  static final RegExp _placeToEnd = RegExp(
    r'(?<=[A-Za-z0-9].{2,})[-._/:@=&](?=[A-Za-z0-9][^,;)”»]{2,})',
  );

  /// "7d9f0c52-4a5b"
  static final RegExp _code = RegExp(r'\d[a-z]');

  /// "Wi-Fi", "E-Mail", "a-t-il": too few letters to stand alone.
  static const int _short = 2;

  static bool _isShortEnd(String end) =>
      !end.contains(_break) && end.replaceAll(_noLetter, '').length <= _short;

  static final RegExp _noLetter = RegExp(r'[^\w\u00C0-\u0DFF]');
}
