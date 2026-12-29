import 'package:collection/collection.dart';

import '../../phone/screen_control.dart';
import '../support/output.dart';
import '../support/secrets.dart';
import '../web/page_outline.dart';

extension ScreenLabel on ScreenElement {
  /// Everything it says.
  String get label => [
    text ?? '',
    description ?? '',
    ...inside,
  ].where((words) => words.isNotEmpty).join(' · ').trim();

  /// What it is called, without what somebody has written in it. Null for what
  /// has no name or is secret.
  String? get name {
    final name = isEditable ? (description ?? '').trim() : label;
    return isSecret || name.isEmpty ? null : name;
  }

  bool get isButton => kind.toLowerCase().contains('button');

  bool get isUsable => isClickable || isEditable || isChecked != null;

  /// Whether only the user may read and type what is in it.
  bool get isSecret =>
      isPassword ||
      isEditable &&
          (asksForSecret(description ?? '') || isCardNumber(text ?? ''));

  /// Each of these is a name it can be found by. What somebody has written in
  /// a field is none: the words of a search stand there and in what it finds.
  Iterable<String> get _names => [
    if (!isEditable) ?text,
    ?description,
    ...inside,
    ?resource,
  ];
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
      if (!element.isUsable) continue;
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

  /// Whether the words say too little: apps that draw everything themselves
  /// name next to nothing, and icons often have no name.
  bool get needsEyes {
    final named = view.elements.where((it) => it.label.isNotEmpty).length;
    if (named < 3) return true;
    final nameless = _numbers.values
        .where((it) => it.label.isEmpty && it.resource == null)
        .length;
    return nameless >= 3 && nameless * 10 > _numbers.length * 3;
  }

  static bool _isSame(ScreenElement a, ScreenElement b) =>
      a.kind == b.kind &&
      a.description == b.description &&
      a.resource == b.resource &&
      a.isPassword == b.isPassword &&
      // What is written in a field changes.
      (a.isEditable && b.isEditable || a.text == b.text) &&
      _isSameRow(a.inside, b.inside);

  /// A row can count its messages, but most of it stays.
  static bool _isSameRow(List<String> a, List<String> b) =>
      a.isEmpty && b.isEmpty || a.where(b.contains).length * 2 > a.length - 1;

  static int _distance(ScreenElement a, ScreenElement b) =>
      (a.x - b.x).abs() + (a.y - b.y).abs();

  /// The controls a finger may touch on its way from [x] to [toX] at the height
  /// [y]. Where only the middle of one is known, it can be as wide as the
  /// screen.
  Iterable<ScreenElement> along(int y, int x, [int? toX]) {
    final slack = view.height ~/ 80;
    final from = toX == null || x < toX ? x : toX;
    final to = toX == null || x > toX ? x : toX;
    return view.elements.where((it) {
      if (!it.isUsable) return false;
      if (it.width == 0) return (it.y - y).abs() < view.height ~/ 25;
      return y >= it.top - slack &&
          y <= it.top + it.height + slack &&
          to >= it.left - slack &&
          from <= it.left + it.width + slack;
    });
  }

  /// The texts on and right beside a point that are no controls themselves.
  Iterable<String> textsAround(int x, int y) => [
    for (final element in view.elements)
      if (!element.isUsable &&
          (element.y - y).abs() < view.height ~/ 40 &&
          (element.x - x).abs() < view.width ~/ 4)
        element.label,
  ];

  /// What is called [words], or the best there is: what begins with them, and
  /// then what has them in it. Controls go before mere texts, and what is
  /// written in a field counts when nothing is called so.
  List<ScreenElement> find(String words, {bool isField = false}) {
    final candidates = [
      for (final it in view.elements)
        if (!isField || it.isEditable) it,
    ];
    final wanted = _plain(words);
    var found = _called(wanted, candidates);
    if (found.isEmpty) {
      found = [
        for (final it in candidates)
          if (it.isEditable &&
              !it.isSecret &&
              _plain(it.text ?? '').contains(wanted))
            it,
      ];
    }
    final usable = found.where((it) => it.isUsable).toList();
    return usable.isEmpty ? found : usable;
  }

  /// Whether anything is called [words].
  bool shows(String words) => _called(_plain(words), view.elements).isNotEmpty;

  static List<ScreenElement> _called(String words, List<ScreenElement> among) {
    for (final isMatch in <bool Function(String name)>[
      (name) => name == words,
      (name) => name.startsWith(words),
      (name) => name.contains(words),
    ]) {
      final found = [
        for (final it in among)
          if (it._names.map(_plain).any(isMatch)) it,
      ];
      if (found.isNotEmpty) return found;
    }
    return const [];
  }

  static String _plain(String text) =>
      text.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

  /// The numbers to draw on a picture of it. A box around everything would only
  /// be in the way.
  List<ScreenMark> get marks => [
    for (final MapEntry(:key, :value) in _numbers.entries)
      if (value.width > 0 &&
          value.width * value.height * 2 < view.width * view.height)
        ScreenMark(key, value),
  ];

  /// What it says, without what only counts the time.
  late final String words = outline.lines
      .join('\n')
      .replaceAll(RegExp(r'\d+(?::\d\d)+'), '0:00');

  late final PageOutline outline = PageOutline(
    [
      for (final (index, element) in view.elements.indexed) ...[
        if (index > 0 && element.layer != view.elements[index - 1].layer)
          'Behind it:',
        ?lineOf(element),
      ],
      if (view.wasCut) '… and more than can be listed.',
      if (view.isKeyboardOpen) 'The keyboard is open.',
    ].join('\n'),
    seeMore: 'screen look',
  );

  late final Map<ScreenElement, int> _byElement = {
    for (final MapEntry(:key, :value) in _numbers.entries) value: key,
  };

  /// Where [element] is, in thousandths of the screen.
  String placeOf(ScreenElement element) =>
      '${element.x * 1000 ~/ view.width},${element.y * 1000 ~/ view.height}';

  String? lineOf(ScreenElement element) {
    final text = oneLineOf(withoutCardNumbers(element.text ?? ''), 200);
    final description = oneLineOf(element.description ?? '', 120);
    final inside = oneLineOf(
      withoutCardNumbers(element.inside.join(' · ')),
      240,
    );
    final number = _byElement[element];
    if (number == null) {
      final words = text.isEmpty ? description : text;
      return words.isEmpty ? null : '"$words"';
    }
    final kind = oneLineOf(element.kind, 30);
    final state = [
      if (element.isChecked case final isChecked?)
        isChecked ? ' [checked]' : ' [not checked]',
      if (element.isFocused && element.isEditable) ' [selected]',
    ].join();
    if (element.isSecret) {
      return '[$number] ${element.isPassword ? 'password field' : kind}'
          '${description.isEmpty ? '' : ' "$description"'}'
          '${text.isEmpty ? '' : ' [filled in]'}$state';
    }
    if (element.isEditable) {
      return '[$number] $kind${description.isEmpty ? '' : ' "$description"'}'
          '${text.isEmpty ? '' : ': "$text"'}$state';
    }
    final name = [
      if (text.isNotEmpty) text else if (description.isNotEmpty) description,
      if (inside.isNotEmpty) inside,
    ].join(' · ');
    if (name.isNotEmpty) return '[$number] $kind "$name"$state';
    // Its place and its name in the code tell more than nothing.
    final code = oneLineOf(element.resource ?? '', 40);
    return '[$number] $kind${code.isEmpty ? '' : ' id "$code"'}'
        '${element.width == 0 ? '' : ' at ${placeOf(element)}'}$state';
  }
}
