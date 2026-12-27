import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../foundation/theme.dart';
import '../../material/soft_size.dart';
import '../action.dart';
import 'menu_apple.dart';
import 'menu_material.dart';

/// One entry as the panel knows it, for the part that draws it.
typedef MenuEntry = ({FcAction action, FocusNode focus, VoidCallback? onTap});

/// The entries of a menu. An entry with children replaces them by its own, with a
/// way back at the top, so that a submenu needs no room of its own.
class MenuPanel extends StatefulWidget {
  const MenuPanel({required this.actions, required this.onChosen, super.key});

  final List<FcAction> actions;
  final ValueChanged<FcAction> onChosen;

  @override
  State<MenuPanel> createState() => _MenuPanelState();
}

class _MenuPanelState extends State<MenuPanel> {
  /// The entries that led here.
  final _path = <FcAction>[];
  final _back = FocusNode(debugLabel: 'back');
  var _nodes = <FocusNode>[];

  List<FcAction> get _actions =>
      _path.isEmpty ? widget.actions : _path.last.children;

  @override
  void initState() {
    super.initState();
    _renew();
  }

  @override
  void dispose() {
    _back.dispose();
    for (final node in _nodes) {
      node.dispose();
    }
    super.dispose();
  }

  void _renew() {
    final old = _nodes;
    _nodes = [
      for (final action in _actions) FocusNode(debugLabel: action.label),
    ];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final node in old) {
        node.dispose();
      }
      if (mounted) _start();
    });
  }

  /// The current value, or the first entry that can be chosen.
  void _start() {
    final actions = _actions;
    var index = actions.indexWhere((action) => action.selected);
    if (index < 0 || !actions[index].enabled) {
      index = actions.indexWhere((action) => action.enabled);
    }
    if (index >= 0) _nodes[index].requestFocus();
  }

  void _enter(FcAction action) => setState(() {
    _path.add(action);
    _renew();
  });

  void _leave() => setState(() {
    _path.removeLast();
    _renew();
  });

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final nodes = [
      if (_path.isNotEmpty) _back,
      for (final (i, action) in _actions.indexed)
        if (action.enabled) _nodes[i],
    ];
    if (nodes.isEmpty) return KeyEventResult.ignored;
    final now = nodes.indexWhere((node) => node.hasFocus);
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        nodes[(now + 1) % nodes.length].requestFocus();
      case LogicalKeyboardKey.arrowUp:
        nodes[now <= 0 ? nodes.length - 1 : now - 1].requestFocus();
      case LogicalKeyboardKey.home:
        nodes.first.requestFocus();
      case LogicalKeyboardKey.end:
        nodes.last.requestFocus();
      case LogicalKeyboardKey.enter ||
          LogicalKeyboardKey.numpadEnter ||
          LogicalKeyboardKey.space:
        if (event is! KeyDownEvent) break;
        if (_back.hasFocus) {
          _leave();
        } else {
          final index = _nodes.indexWhere((node) => node.hasFocus);
          if (index >= 0) _tap(_actions[index])?.call();
        }
      case final key
          when key ==
              (rtl
                  ? LogicalKeyboardKey.arrowLeft
                  : LogicalKeyboardKey.arrowRight):
        final index = _nodes.indexWhere((node) => node.hasFocus);
        if (index < 0 || _actions[index].children.isEmpty) break;
        _enter(_actions[index]);
      case final key
          when key ==
              (rtl
                  ? LogicalKeyboardKey.arrowRight
                  : LogicalKeyboardKey.arrowLeft):
        if (_path.isNotEmpty) _leave();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  VoidCallback? _tap(FcAction action) => !action.enabled
      ? null
      : action.children.isNotEmpty
      ? () => _enter(action)
      : () => widget.onChosen(action);

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final sections = <List<MenuEntry>>[];
    int? section;
    for (final (i, action) in _actions.indexed) {
      if (sections.isEmpty || action.section != section) sections.add([]);
      section = action.section;
      sections.last.add((
        action: action,
        focus: _nodes[i],
        onTap: _tap(action),
      ));
    }
    final back = _path.isEmpty
        ? null
        : (action: _path.last, focus: _back, onTap: _leave);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: SoftSize(
        clip: Clip.none,
        child: KeyedSubtree(
          key: ValueKey(_path.length),
          child: fc.isApple
              ? AppleMenu(sections: sections, back: back)
              : MaterialFcMenu(sections: sections, back: back),
        ),
      ),
    );
  }
}
