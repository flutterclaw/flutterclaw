import 'package:flutter/widgets.dart';

/// The few words components say by themselves. The app passes translations to
/// `FcApp`; everything else a component shows is a parameter of it.
@immutable
final class FcStrings {
  const FcStrings({
    this.back = 'Back',
    this.close = 'Close',
    this.cancel = 'Cancel',
    this.done = 'Done',
    this.ok = 'OK',
    this.more = 'More',
    this.menu = 'Menu',
    this.search = 'Search',
    this.clear = 'Clear',
    this.undo = 'Undo',
    this.copy = 'Copy',
    this.copied = 'Copied',
    this.show = 'Show',
    this.hide = 'Hide',
    this.paste = 'Paste',
    this.remove = 'Remove',
    this.selected = 'Selected',
    this.expand = 'Expand',
    this.collapse = 'Collapse',
    this.refresh = 'Refresh',
    this.busy = 'In progress',
    this.error = 'Error',
    this.increase = 'Increase',
    this.decrease = 'Decrease',
    this.sidebar = 'Sidebar',
    this.resizeSheet = 'Resize sheet',
    this.toLatest = 'Go to the latest message',
  });

  final String back;
  final String close;
  final String cancel;
  final String done;
  final String ok;

  /// Opens what did not fit into a bar.
  final String more;

  /// Opens the menu of a control that has no better name.
  final String menu;
  final String search;

  /// Empties a field.
  final String clear;
  final String undo;
  final String copy;
  final String copied;

  /// Reveals a secret.
  final String show;
  final String hide;
  final String paste;

  /// Takes an attachment or a chip away.
  final String remove;

  /// State of a chosen option, for screen readers.
  final String selected;
  final String expand;
  final String collapse;

  /// The accessible equivalent of pulling down.
  final String refresh;

  /// State of a control that is working, for screen readers.
  final String busy;

  /// Said before the text of an invalid field.
  final String error;
  final String increase;
  final String decrease;

  /// The button that shows and hides the sidebar.
  final String sidebar;

  /// The handle of a sheet.
  final String resizeSheet;

  final String toLatest;
}

/// Makes [FcStrings] available below. `FcApp` inserts it.
class FcStringsScope extends InheritedWidget {
  const FcStringsScope({
    required this.strings,
    required super.child,
    super.key,
  });

  final FcStrings strings;

  @override
  bool updateShouldNotify(FcStringsScope oldWidget) =>
      strings != oldWidget.strings;
}

extension FcStringsContext on BuildContext {
  /// The words of the design system in the language of the app, and English
  /// outside of an `FcApp`.
  FcStrings get strings =>
      dependOnInheritedWidgetOfExactType<FcStringsScope>()?.strings ??
      const FcStrings();
}
