import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'platform_call.dart';

/// What a button of a system dialog means, which decides its place and color.
enum FcNativeButtonRole { normal, cancel, destructive }

/// A button of a system dialog.
@immutable
final class FcNativeButton {
  const FcNativeButton(
    this.label, {
    this.role = FcNativeButtonRole.normal,
    this.preferred = false,
    this.enabled = true,
  });

  final String label;
  final FcNativeButtonRole role;

  /// The answer to the Return key, set in bold.
  final bool preferred;
  final bool enabled;

  Map<String, Object?> _toMap() => {
    'label': label,
    'role': role.name,
    'preferred': preferred,
    'enabled': enabled,
  };
}

/// The text field of a system alert.
@immutable
final class FcNativeField {
  const FcNativeField({
    this.text = '',
    this.hint = '',
    this.secret = false,
    this.required = true,
  });

  final String text;
  final String hint;
  final bool secret;

  /// The preferred button stays disabled while the field is empty.
  final bool required;

  Map<String, Object?> _toMap() => {
    'text': text,
    'hint': hint,
    'secret': secret,
    'required': required,
  };
}

/// The answer to a system alert: the [index] of the button and what the field
/// contained at that moment.
typedef FcNativeAnswer = ({int index, String text});

/// An entry of a system menu.
@immutable
final class FcNativeMenuItem {
  const FcNativeMenuItem(
    this.label, {
    this.symbol,
    this.subtitle,
    this.destructive = false,
    this.selected = false,
    this.enabled = true,
    this.section = 0,
    this.children = const [],
  });

  final String label;

  /// The SF Symbol, see `FcIcon.sfSymbol`.
  final String? symbol;
  final String? subtitle;
  final bool destructive;
  final bool selected;
  final bool enabled;

  /// Entries with different numbers are separated by a line.
  final int section;

  /// A submenu. The entry itself cannot be chosen then.
  final List<FcNativeMenuItem> children;

  Map<String, Object?> _toMap() => {
    'title': label,
    'symbol': ?symbol,
    'subtitle': ?subtitle,
    'destructive': destructive,
    'selected': selected,
    'enabled': enabled,
    'section': section,
    'children': [for (final child in children) child._toMap()],
  };
}

/// UIKit's alerts, action sheets and menus.
///
/// They follow every system setting without code of ours, and they appear above
/// the glass bars, which a dialog drawn by Flutter cannot do.
abstract final class FcNativeDialogs {
  static const _channel = MethodChannel('ai.flutterclaw/design/dialogs');

  /// Replaces the answer of [isAvailable] in tests that install a mock handler.
  @visibleForTesting
  static bool? debugAvailable;

  /// Whether the system draws alerts and action sheets for us: on every version
  /// of iOS, and never in a test that did not ask for it.
  static bool get isAvailable => debugAvailable ?? Platform.isIOS;

  /// Whether [menu] can be used: from iOS 17.4 on, where an app may open a menu
  /// by itself.
  static bool get hasMenus =>
      debugAvailable ??
      (Platform.isIOS && _atLeast(Platform.operatingSystemVersion, 17, 4));

  /// Understands "Version 26.1 (Build 23B74)".
  static bool _atLeast(String version, int major, int minor) {
    final match = RegExp(r'(\d+)(?:\.(\d+))?').firstMatch(version);
    if (match == null) return false;
    final first = int.parse(match[1]!);
    return first > major ||
        (first == major && int.parse(match[2] ?? '0') >= minor);
  }

  /// Whether a dialog of the system may appear for [context]. It would lie above
  /// what hides an invisible page, so there ours has to do, and waits with it.
  static bool canShowFor(BuildContext context) =>
      isAvailable && Visibility.of(context);

  /// Closes the alert or action sheet that is open, as if it was dismissed.
  static Future<void> close() async {
    if (isAvailable) {
      await askPlatform(
        _channel.invokeMethod<void>('close'),
        'closing the dialogs',
      );
    }
  }

  /// Shows a `UIAlertController`. Returns null when it could not be shown or was
  /// closed by the system.
  static Future<FcNativeAnswer?> alert({
    required String title,
    required List<FcNativeButton> buttons,
    String? message,
    FcNativeField? field,
  }) async {
    final answer = await askPlatform(
      _channel.invokeMapMethod<String, Object?>('alert', {
        'title': title,
        'message': ?message,
        'buttons': [for (final button in buttons) button._toMap()],
        'field': ?field?._toMap(),
      }),
      'showing an alert',
    );
    return answer == null
        ? null
        : (
            index: answer['index']! as int,
            text: answer['text'] as String? ?? '',
          );
  }

  /// Shows an action sheet that grows out of [anchor], in the coordinates of the
  /// window. Returns the index of the button, or null when it was dismissed.
  static Future<int?> actions({
    required List<FcNativeButton> buttons,
    required Rect anchor,
    String? title,
    String? message,
  }) => askPlatform(
    _channel.invokeMethod<int>('actions', {
      'title': ?title,
      'message': ?message,
      'buttons': [for (final button in buttons) button._toMap()],
      'anchor': _rect(anchor),
    }),
    'showing an action sheet',
  );

  /// Opens a pull-down menu that grows out of [anchor], in the coordinates of
  /// the window. Returns the path to the chosen entry, one index per level, or
  /// null when it was dismissed.
  static Future<List<int>?> menu({
    required List<FcNativeMenuItem> items,
    required Rect anchor,
    String? title,
  }) => askPlatform(
    _channel.invokeListMethod<int>('menu', {
      'title': ?title,
      'items': [for (final item in items) item._toMap()],
      'anchor': _rect(anchor),
    }),
    'opening a menu',
  );

  /// Where [context] is in the window, for the anchor of a sheet or a menu.
  static Rect anchorOf(BuildContext context) {
    final box = context.findRenderObject()! as RenderBox;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  static List<double> _rect(Rect rect) => [
    rect.left,
    rect.top,
    rect.width,
    rect.height,
  ];
}
