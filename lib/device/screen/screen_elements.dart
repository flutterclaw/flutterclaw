import 'package:fc_native/fc_native.dart' as native;
import 'package:fc_phone/fc_phone.dart';

const Map<String, String> _kinds = {
  'EditText': 'text field',
  'AutoCompleteTextView': 'text field',
  'TextView': 'text',
  'ImageView': 'picture',
  'ImageButton': 'button',
  'CheckBox': 'checkbox',
  'SwitchCompat': 'switch',
  'MaterialSwitch': 'switch',
  'SeekBar': 'slider',
  'Spinner': 'menu',
  'RecyclerView': 'list',
  'ListView': 'list',
  'WebView': 'web page',
  'View': 'area',
  'ViewGroup': 'area',
};

/// `MaterialButton` becomes `material button`.
String kindOf(native.ScreenElement element) {
  if (element.isEditable) return 'text field';
  if (_kinds[element.role] case final kind?) return kind;
  if (element.role.endsWith('Layout')) return 'area';
  return element.role
      .replaceAllMapped(RegExp('(?<=[a-z0-9])[A-Z]'), (at) => ' ${at[0]}')
      .toLowerCase();
}

/// What an agent gets of [view]: window by window from the top, and in each in
/// reading order. A row that can be touched has what is written in it, so that
/// it is one thing and not five.
List<ScreenElement> elementsOf(native.ScreenSnapshot view) {
  final inside = _wordsInside(view);
  final folded = {for (final words in inside.values) ...words};
  final windows = <int, List<native.ScreenElement>>{};
  for (final element in view.elements) {
    if (folded.contains(element)) continue;
    (windows[element.window] ??= []).add(element);
  }
  return [
    for (final elements in windows.values)
      for (final element in _inReadingOrder(elements))
        _toContract(element, [
          for (final it in inside[element.id] ?? const <native.ScreenElement>[])
            // It is read out with the row, and says it itself then.
            if (!(element.text?.contains(it.text!) ?? false)) it.text!,
        ]),
  ];
}

/// More than this is a page, not a row.
const int _mostInside = 6;

/// The texts in each thing that can be touched, by its id.
Map<int, List<native.ScreenElement>> _wordsInside(native.ScreenSnapshot view) {
  final byId = {for (final element in view.elements) element.id: element};
  final inside = <int, List<native.ScreenElement>>{};
  final broken = <int>{};
  for (final element in view.elements) {
    if (_isUsable(element) || element.isScrollable) continue;
    var around = byId[element.parent];
    while (around != null && !_isUsable(around)) {
      // Between a row and its words there is no list.
      around = around.isScrollable ? null : byId[around.parent];
    }
    if (around == null || around.isEditable) continue;
    if (element.text == null) {
      broken.add(around.id);
    } else {
      (inside[around.id] ??= []).add(element);
    }
  }
  inside.removeWhere((id, words) {
    final it = byId[id]!;
    final area = (it.right - it.left) * (it.bottom - it.top);
    return broken.contains(id) ||
        words.length > _mostInside ||
        area * 2 > view.width * view.height;
  });
  return inside;
}

bool _isUsable(native.ScreenElement element) =>
    element.isClickable || element.isEditable || element.isChecked != null;

/// From top to bottom, and along each line. The system lists what is drawn on
/// top of others last, wherever it stands.
List<native.ScreenElement> _inReadingOrder(
  List<native.ScreenElement> elements,
) {
  final lines = <_Line>[];
  final byTop = [...elements]..sort((a, b) => a.top.compareTo(b.top));
  for (final element in byTop) {
    final line = lines.lastOrNull;
    final middle = (element.top + element.bottom) ~/ 2;
    // A box around others would swallow what is in it.
    if (line != null &&
        middle < line.bottom &&
        element.bottom - element.top < 2 * line.height) {
      line.elements.add(element);
    } else {
      lines.add(_Line(element));
    }
  }
  return [
    for (final line in lines)
      ...line.elements..sort((a, b) => a.left.compareTo(b.left)),
  ];
}

final class _Line {
  _Line(native.ScreenElement first)
    : bottom = first.bottom,
      height = first.bottom - first.top,
      elements = [first];

  final int bottom;
  final int height;
  final List<native.ScreenElement> elements;
}

ScreenElement _toContract(native.ScreenElement element, List<String> inside) =>
    ScreenElement(
      id: element.id,
      kind: kindOf(element),
      x: (element.left + element.right) ~/ 2,
      y: (element.top + element.bottom) ~/ 2,
      width: element.right - element.left,
      height: element.bottom - element.top,
      layer: element.window,
      text: element.text,
      description: element.hint,
      inside: inside,
      resource: element.resourceName,
      isEditable: element.isEditable && element.isEnabled,
      isClickable: element.isClickable && element.isEnabled,
      isChecked: element.isChecked,
      isPassword: element.isPassword,
      isFocused: element.isFocused,
    );
