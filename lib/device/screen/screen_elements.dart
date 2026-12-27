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

/// From top to bottom, and along each line. The system lists what is drawn on
/// top of others last, wherever it stands.
List<ScreenElement> inReadingOrder(List<native.ScreenElement> elements) {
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
      for (final element
          in line.elements..sort((a, b) => a.left.compareTo(b.left)))
        _toContract(element),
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

ScreenElement _toContract(native.ScreenElement element) => ScreenElement(
  id: element.id,
  kind: kindOf(element),
  x: (element.left + element.right) ~/ 2,
  y: (element.top + element.bottom) ~/ 2,
  text: element.text,
  description: element.hint,
  isEditable: element.isEditable && element.isEnabled,
  isClickable: element.isClickable && element.isEnabled,
  isChecked: element.isChecked,
  isPassword: element.isPassword,
);

/// The one of [now] that is [then], after the system has numbered everything
/// anew. Null when it is gone or says something else.
native.ScreenElement? sameElement(
  native.ScreenElement then,
  List<native.ScreenElement> now,
) {
  native.ScreenElement? best;
  var least = 1 << 30;
  for (final element in now) {
    if (element.role != then.role ||
        element.resourceName != then.resourceName ||
        element.hint != then.hint ||
        element.isEditable != then.isEditable ||
        element.isPassword != then.isPassword ||
        // The user or the agent writes into a field.
        !then.isEditable && element.text != then.text) {
      continue;
    }
    final distance =
        (element.left - then.left).abs() + (element.top - then.top).abs();
    if (distance < least) {
      least = distance;
      best = element;
    }
  }
  return best;
}
