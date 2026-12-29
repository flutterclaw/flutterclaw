import 'package:meta/meta.dart';

import '../support/output.dart';
import '../support/tool_error.dart';

/// A key, alone or with others held down, such as `Escape` or `Ctrl+A`.
@immutable
final class PageKey {
  const PageKey._(
    this.name, {
    this.hasControl = false,
    this.hasShift = false,
    this.hasAlt = false,
    this.hasMeta = false,
  });

  /// Reads what a model writes.
  factory PageKey.parse(String text) {
    // The last plus can be the key itself.
    final parts = text.trim().split(RegExp(r'\+(?=.)'));
    final held = {
      for (final part in parts.take(parts.length - 1))
        part.trim().toLowerCase(),
    };
    final name = _nameOf(parts.last.trim());
    if (name == null || held.any((part) => !_held.contains(part))) {
      throw PhoneToolError(
        '"${oneLineOf(text, 40)}" is not a key. Keys look like Escape, Tab, '
        'ArrowDown, Space, F5, a or Ctrl+A.',
      );
    }
    return PageKey._(
      name,
      hasControl: held.contains('ctrl') || held.contains('control'),
      hasShift: held.contains('shift'),
      hasAlt: held.contains('alt'),
      hasMeta: held.contains('meta') || held.contains('cmd'),
    );
  }

  /// As in `KeyboardEvent.key`.
  final String name;
  final bool hasControl;
  final bool hasShift;
  final bool hasAlt;
  final bool hasMeta;

  static const Set<String> _held = {
    'ctrl', 'control', 'shift', 'alt', 'meta', 'cmd', //
  };

  static const List<String> _names = [
    'Enter', 'Tab', 'Escape', 'Backspace', 'Delete', 'ArrowUp', 'ArrowDown', //
    'ArrowLeft', 'ArrowRight', 'Home', 'End', 'PageUp', 'PageDown',
  ];

  static String? _nameOf(String text) {
    final plain = text.toLowerCase();
    if (plain == 'space') return ' ';
    if (RegExp(r'^f([1-9]|1[0-2])$').hasMatch(plain)) {
      return plain.toUpperCase();
    }
    for (final name in _names) {
      final short = name.replaceFirst('Arrow', '').toLowerCase();
      if (plain == name.toLowerCase() || plain == short) return name;
    }
    return text.runes.length == 1 ? text : null;
  }

  /// Whether it only moves around on the page and closes things.
  bool get isMoving =>
      !hasControl &&
      !hasAlt &&
      !hasMeta &&
      const {
        'Escape', 'Tab', 'ArrowUp', 'ArrowDown', 'ArrowLeft', //
        'ArrowRight', 'Home', 'End', 'PageUp', 'PageDown',
      }.contains(name);

  /// Whether it can press the button it stands on.
  bool get mayPress => name == 'Enter' || name == ' ';

  /// For the user: `Ctrl + A`.
  String get shown => [
    if (hasControl) 'Ctrl',
    if (hasAlt) 'Alt',
    if (hasMeta) 'Cmd',
    if (hasShift) 'Shift',
    if (name == ' ') 'Space' else name.length == 1 ? name.toUpperCase() : name,
  ].join(' + ');
}
