import '../tool_failure.dart';
import 'exact_number.dart';

/// The value of an expression such as `(3 * 12.40 + 5) / 2`.
///
/// Knows numbers with a dot, `+ - * /`, parentheses, `%` after a number for a
/// hundredth of it, and `round(x, places)`. Everything else is refused and not
/// guessed: `12,40` would otherwise become two numbers.
ExactNumber valueOfExpression(String expression) {
  if (expression.length > _maxLength) {
    throw const ToolFailure(
      'The expression is too long. Put the numbers into a CSV file and give '
      'its path.',
    );
  }
  return _Reader(expression).whole();
}

const int _maxLength = 2000;

final class _Reader {
  _Reader(this._text);

  final String _text;
  int _at = 0;

  static final RegExp _space = RegExp(r'\s*');
  static final RegExp _number = RegExp(r'(\d+)(?:\.(\d+))?|\.(\d+)');
  static final RegExp _round = RegExp(r'round\s*\(', caseSensitive: false);

  ExactNumber whole() {
    final value = _sum();
    if (_at < _text.length) throw _unexpected();
    return value;
  }

  ExactNumber _sum() {
    var value = _product();
    while (true) {
      if (_takes('+')) {
        value += _product();
      } else if (_takes('-') || _takes('−')) {
        value -= _product();
      } else {
        return value;
      }
    }
  }

  ExactNumber _product() {
    var value = _signed();
    while (true) {
      if (_takes('*') || _takes('×') || _takes('·')) {
        value *= _signed();
      } else if (_takes('/') || _takes('÷')) {
        final by = _signed();
        if (by.isZero) {
          throw const ToolFailure('This divides by zero, which has no result.');
        }
        value /= by;
      } else {
        return value;
      }
    }
  }

  ExactNumber _signed() {
    if (_takes('-') || _takes('−')) return -_signed();
    if (_takes('+')) return _signed();
    var value = _single();
    while (_takes('%')) {
      value /= ExactNumber.whole(100);
    }
    return value;
  }

  ExactNumber _single() {
    if (_takes('(')) {
      final value = _sum();
      _close();
      return value;
    }
    if (_match(_round)) {
      final value = _sum();
      var places = 0;
      if (_takes(',')) {
        final given = _sum().asSmallInt;
        if (given == null || given < 0 || given > ExactNumber.roundedPlaces) {
          throw const ToolFailure(
            'The second number of round says how many places stay, from 0 to '
            '10. Write numbers with a dot, as in round(12.345, 2).',
          );
        }
        places = given;
      }
      _close();
      return value.rounded(places);
    }
    _skipSpace();
    final number = _number.matchAsPrefix(_text, _at);
    if (number == null) throw _unexpected();
    _at = number.end;
    final behind = number[2] ?? number[3] ?? '';
    return ExactNumber.decimal(
      '${number[1] ?? ''}$behind',
      places: behind.length,
    );
  }

  void _close() {
    if (!_takes(')')) throw _unexpected();
  }

  bool _takes(String sign) {
    _skipSpace();
    if (!_text.startsWith(sign, _at)) return false;
    _at += sign.length;
    _skipSpace();
    return true;
  }

  bool _match(RegExp pattern) {
    _skipSpace();
    final match = pattern.matchAsPrefix(_text, _at);
    if (match != null) _at = match.end;
    return match != null;
  }

  void _skipSpace() => _at = _space.matchAsPrefix(_text, _at)!.end;

  ToolFailure _unexpected() => ToolFailure(
    '${_at >= _text.length ? 'The expression ends too early.' : 'The expression cannot be read from character ${_at + 1} on.'} '
    'It takes numbers with a dot as decimal mark and without thousands '
    'separators or currencies, + - * / ( ), % after a number, and '
    'round(x, places).',
  );
}
