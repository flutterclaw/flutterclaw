import 'shell_syntax.dart';

/// The variables that a script sets itself, as far as their values are known.
///
/// Each subshell has its own, so that what it changes ends with it.
final class ShellVariables {
  ShellVariables([this._around]);

  /// More text from variables than any command needs.
  static const int _maxInserted = 8 * 1024 * 1024;

  final ShellVariables? _around;
  final Map<String, ({String? value, bool isSure})> _own = {};
  late final ShellVariables _root = _around?._root ?? this;
  int _inserted = 0;
  int _unsureUses = 0;
  bool _hasUnsure = false;

  /// How often a value was used that may be another one when the script runs.
  int get unsureUses => _root._unsureUses;

  /// Whether there are such values.
  bool get hasUnsure => _root._hasUnsure;

  ({String? value, bool isSure})? _find(String name) =>
      _own[name] ?? _around?._find(name);

  bool isSet(String name) => _find(name) != null;

  /// The value of [name], or null when it is not known.
  String? operator [](String name) {
    final found = _find(name);
    final value = found?.value;
    if (value == null) return null;
    _root._inserted += value.length;
    if (_root._inserted > _maxInserted) {
      throw const ShellSyntaxException('the command is too long');
    }
    if (!found!.isSure) _root._unsureUses++;
    return value;
  }

  /// Sets [name]. Nobody follows the branches of the script, so a variable with
  /// several values may have any of them.
  void set(String name, String? value, {bool isSure = true}) {
    final before = _find(name);
    final isOnly =
        isSure && (before == null || before.isSure && before.value == value);
    _own[name] = (value: value, isSure: isOnly);
    if (!isOnly) _root._hasUnsure = true;
  }
}
