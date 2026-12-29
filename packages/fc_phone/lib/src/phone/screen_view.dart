import 'package:meta/meta.dart';

import 'everyday.dart' show AppCare;
import 'pictures.dart';

/// What can be seen in the apps the user allowed.
@immutable
final class ScreenView {
  const ScreenView({
    required this.appId,
    required this.app,
    required this.width,
    required this.height,
    required this.elements,
    this.wasCut = false,
    this.isAllowed = true,
    this.window = 0,
    this.isDialog = false,
    this.isKeyboardOpen = false,
    this.windowApps = const [],
    this.cares = const {},
  });

  /// The app in front.
  final String appId;
  final String app;
  final int width;
  final int height;

  /// Window by window from the top, and in reading order in each. Empty when
  /// the app in front is not allowed.
  final List<ScreenElement> elements;

  /// There were more than asked for.
  final bool wasCut;
  final bool isAllowed;

  /// The window in front. Another page is mostly another one.
  final int window;

  /// The window in front covers only a part of the screen.
  final bool isDialog;
  final bool isKeyboardOpen;

  /// Whose the windows of [elements] are, counted from the top as their layers
  /// are. On a divided screen they can be of several apps.
  final List<({String id, String name})> windowApps;

  /// Those apps on the screen that the user decides about by name, with why.
  final Map<String, AppCare> cares;

  /// Why the user decides about the app that [element] is in, or null.
  AppCare? careOf(ScreenElement element) => cares[appOf(element).id];

  /// The app that [element] is in.
  ({String id, String name}) appOf(ScreenElement element) =>
      windowApps.elementAtOrNull(element.layer) ?? (id: appId, name: app);
}

@immutable
final class ScreenElement {
  const ScreenElement({
    required this.id,
    required this.kind,
    required this.x,
    required this.y,
    this.width = 0,
    this.height = 0,
    this.layer = 0,
    this.text,
    this.description,
    this.inside = const [],
    this.resource,
    this.isEditable = false,
    this.isClickable = false,
    this.isChecked,
    this.isPassword = false,
    this.isFocused = false,
  });

  final int id;

  /// Such as `button` or `text field`.
  final String kind;

  /// Its middle.
  final int x;
  final int y;

  /// 0 where the phone does not say it.
  final int width;
  final int height;

  /// The window it is in, counted from the top.
  final int layer;

  /// What is written on it or in it.
  final String? text;

  /// What it is called where that is not written on it, such as the hint or the
  /// label of a field.
  final String? description;

  /// What is written on the things in it that are nothing by themselves: the
  /// name, the time and the first words in the row of a chat.
  final List<String> inside;

  /// What the makers of the app call it, such as `send_button`.
  final String? resource;
  final bool isEditable;
  final bool isClickable;

  /// Null for what cannot be checked.
  final bool? isChecked;
  final bool isPassword;

  /// Whether what is typed goes there.
  final bool isFocused;

  int get left => x - width ~/ 2;
  int get top => y - height ~/ 2;
}

/// The way of a finger: a tap where it does not move.
@immutable
final class ScreenFinger {
  const ScreenFinger(
    this.fromX,
    this.fromY, {
    int? toX,
    int? toY,
    this.start = Duration.zero,
    this.hold = Duration.zero,
    this.duration = const Duration(milliseconds: 60),
  }) : toX = toX ?? fromX,
       toY = toY ?? fromY;

  final int fromX;
  final int fromY;
  final int toX;
  final int toY;

  /// When it comes down.
  final Duration start;

  /// How long it rests before it moves, which picks something up. Only for a
  /// finger that is alone.
  final Duration hold;

  /// How long it moves, or stays.
  final Duration duration;

  @override
  String toString() => '$fromX,$fromY>$toX,$toY';
}

/// A number to draw around an element of a picture.
@immutable
final class ScreenMark {
  const ScreenMark(this.number, this.element);

  final int number;
  final ScreenElement element;
}

@immutable
final class ScreenShot {
  const ScreenShot(this.file, {this.isSame = false});

  final PhoneFile file;

  /// Whether it looks like the picture before it.
  final bool isSame;
}
