import 'package:collection/collection.dart';

import '../../phone/screen_control.dart';
import '../support/output.dart';
import '../support/secrets.dart';
import '../web/page_outline.dart';

extension ScreenLabel on ScreenElement {
  /// Everything it says.
  String get label => '${text ?? ''} ${description ?? ''}'.trim();

  bool get isButton => kind.toLowerCase().contains('button');

  /// Whether only the user may read and type what is in it.
  bool get isSecret =>
      isPassword ||
      isEditable &&
          (asksForSecret(description ?? '') || isCardNumber(text ?? ''));
}

/// A screen as a model reads it: one line for each thing, with a number where
/// something can be done.
///
/// The numbers of the system change with every look. Here an element that is
/// still there keeps its number, so that a model can go on with what it knows
/// and a change can be told in a few lines.
final class ScreenPicture {
  ScreenPicture._(this.view, this._numbers, this._next);

  factory ScreenPicture.of(ScreenView view, {ScreenPicture? before}) {
    final numbers = <int, ScreenElement>{};
    var next = before?._next ?? 1;
    final old = before == null || before.view.appId != view.appId
        ? <int, ScreenElement>{}
        : Map.of(before._numbers);
    for (final element in view.elements) {
      if (!_isUsable(element)) continue;
      final number = old.entries
          .where((entry) => _isSame(entry.value, element))
          .sortedBy<num>((entry) => _distance(entry.value, element))
          .firstOrNull
          ?.key;
      old.remove(number);
      numbers[number ?? next++] = element;
    }
    return ScreenPicture._(view, numbers, next);
  }

  final ScreenView view;
  final Map<int, ScreenElement> _numbers;
  final int _next;

  ScreenElement? operator [](int number) => _numbers[number];

  /// Whether a picture would show what only the user may read. The system puts
  /// dots over passwords.
  bool get showsSecrets => view.elements.any(
    (element) =>
        element.isSecret &&
        !element.isPassword &&
        (element.text ?? '').isNotEmpty,
  );

  static bool _isUsable(ScreenElement element) =>
      element.isClickable || element.isEditable || element.isChecked != null;

  static bool _isSame(ScreenElement a, ScreenElement b) =>
      a.kind == b.kind &&
      a.description == b.description &&
      a.isPassword == b.isPassword &&
      // What is written in a field changes.
      (a.isEditable && b.isEditable || a.text == b.text);

  static int _distance(ScreenElement a, ScreenElement b) =>
      (a.x - b.x).abs() + (a.y - b.y).abs();

  /// What a tap at the height [y] may reach. Only the middle of an element is
  /// known, and a button can be as wide as the screen.
  Iterable<ScreenElement> atHeight(int y) => view.elements.where(
    (element) =>
        _isUsable(element) && (element.y - y).abs() < view.height ~/ 25,
  );

  /// The texts on and right beside a point that are no controls themselves.
  Iterable<String> textsAround(int x, int y) => [
    for (final element in view.elements)
      if (!_isUsable(element) &&
          (element.y - y).abs() < view.height ~/ 40 &&
          (element.x - x).abs() < view.width ~/ 4)
        element.label,
  ];

  late final PageOutline outline = PageOutline(
    [
      for (final element in view.elements) ?_line(element),
      if (view.wasCut) '… more that is not listed. Scroll to see it.',
    ].join('\n'),
    seeMore: 'screen look',
  );

  late final Map<ScreenElement, int> _byElement = {
    for (final MapEntry(:key, :value) in _numbers.entries) value: key,
  };

  String? _line(ScreenElement element) {
    final text = oneLineOf(withoutCardNumbers(element.text ?? ''), 200);
    final description = oneLineOf(element.description ?? '', 120);
    final number = _byElement[element];
    if (number == null) {
      final words = text.isEmpty ? description : text;
      return words.isEmpty ? null : '"$words"';
    }
    final kind = oneLineOf(element.kind, 30);
    final checked = switch (element.isChecked) {
      true => ' [checked]',
      false => ' [not checked]',
      null => '',
    };
    if (element.isSecret) {
      return '[$number] ${element.isPassword ? 'password field' : kind}'
          '${description.isEmpty ? '' : ' "$description"'}'
          '${text.isEmpty ? '' : ' [filled in]'}';
    }
    if (element.isEditable) {
      return '[$number] $kind${description.isEmpty ? '' : ' "$description"'}'
          '${text.isEmpty ? '' : ': "$text"'}';
    }
    final name = text.isEmpty ? description : text;
    return '[$number] $kind${name.isEmpty ? '' : ' "$name"'}$checked';
  }
}
