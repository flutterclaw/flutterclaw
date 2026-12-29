import 'package:fc_core/fc_core.dart';

import '../../phone/screen_control.dart';
import '../phone_tool.dart';

/// One thing to do on the screen, alone or in a row of them.
final class ScreenStep {
  const ScreenStep(this.action, this.args);

  /// The steps of `do`, checked before the first of them is done.
  static List<ScreenStep> listIn(Arguments args) {
    final given = args.list('steps', max: most) ?? const [];
    if (given.isEmpty) throw const PhoneToolError('"steps" is missing.');
    return [
      for (final (index, value) in given.indexed) _of(value, args, index + 1),
    ];
  }

  static ScreenStep _of(Object? value, Arguments args, int number) {
    final map = asJsonMap(value);
    if (map == null) {
      throw PhoneToolError('Step $number must be an object with "action".');
    }
    final step = Arguments(map, args.zone);
    try {
      return ScreenStep(step.choice('action', actions), step);
    } on PhoneToolError catch (error) {
      throw PhoneToolError('Step $number: ${error.message}');
    }
  }

  static const int most = 12;

  /// What can be done in a row.
  static const List<String> actions = [
    'open_app', 'wait', 'tap', 'double_tap', 'long_press', 'type', //
    'scroll', 'swipe', 'drag', 'pinch', 'press',
  ];

  static const Map<String, ScreenKey> keys = {
    'back': ScreenKey.back,
    'home': ScreenKey.home,
    'notifications': ScreenKey.notifications,
    'quick_settings': ScreenKey.quickSettings,
    'recents': ScreenKey.recents,
    'enter': ScreenKey.enter,
    'hide_keyboard': ScreenKey.hideKeyboard,
    'delete': ScreenKey.delete,
    'tab': ScreenKey.tab,
    'up': ScreenKey.up,
    'down': ScreenKey.down,
    'left': ScreenKey.left,
    'right': ScreenKey.right,
  };

  final String action;
  final Arguments args;

  ScreenKey get key => keys[args.choice('key', keys.keys)]!;

  /// Whether it leads away from wherever the user is.
  bool get leaves =>
      action == 'open_app' ||
      action == 'press' &&
          const {
            ScreenKey.back,
            ScreenKey.home,
            ScreenKey.notifications,
            ScreenKey.quickSettings,
            ScreenKey.recents,
          }.contains(key);

  /// Whether the user was asked about this one touch.
  bool get isDeal =>
      const {'send', 'pay', 'confirm', 'type_secret'}.contains(action);

  bool get hasPoint =>
      args.has('x') || args.has('y') || args.has('to_x') || args.has('to_y');

  bool get hasTarget => args.has('element') || args.has('find');

  bool get isKey => action == 'press';

  /// Whether it names something that has to be there, so that the agent knows
  /// where it is.
  bool get knowsPlace => hasTarget || args.has('until');

  /// Whether it does something to whatever happens to be in front.
  bool get isBlind =>
      !leaves &&
      switch (action) {
        'press' || 'type' || 'scroll' => !hasTarget,
        _ => false,
      };

  /// Whether the picture can be another one afterwards although the words are
  /// the same.
  bool get isTouch => !const {'wait', 'type', 'open_app'}.contains(action);
}
