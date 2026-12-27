import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'colors.dart';
import 'metrics.dart';
import 'motion.dart';
import 'palette.dart';
import 'type.dart';

/// The materials the app is made of.
enum DesignLanguage {
  /// iOS 26 and later: bars, menus and alerts are the system's own, in Liquid
  /// Glass, above our content.
  glass,

  /// iOS before 26: the same structure with bars drawn by Flutter.
  cupertino,

  /// Android: Material 3 Expressive.
  material;

  /// Whether the conventions of iOS apply.
  bool get isApple => this != material;
}

/// Everything a component needs to look right, resolved for the current
/// platform, appearance and accessibility settings.
@immutable
final class FcThemeData with Diagnosticable {
  const FcThemeData({
    required this.language,
    required this.colors,
    required this.type,
    required this.shape,
    required this.motion,
    this.solidGlass = false,
  });

  final DesignLanguage language;
  final FcColors colors;
  final FcType type;
  final FcShape shape;
  final FcMotion motion;

  /// Whether translucent materials must be opaque (Reduce Transparency).
  final bool solidGlass;

  bool get isApple => language.isApple;

  /// Smallest size of anything that can be tapped.
  double get target => isApple ? 44 : 48;

  FcThemeData copyWith({
    DesignLanguage? language,
    FcColors? colors,
    FcType? type,
    FcShape? shape,
    FcMotion? motion,
    bool? solidGlass,
  }) => FcThemeData(
    language: language ?? this.language,
    colors: colors ?? this.colors,
    type: type ?? this.type,
    shape: shape ?? this.shape,
    motion: motion ?? this.motion,
    solidGlass: solidGlass ?? this.solidGlass,
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(EnumProperty('language', language))
      ..add(EnumProperty('brightness', colors.brightness))
      ..add(FlagProperty('reduced', value: motion.reduced, ifTrue: 'reduced'));
  }
}

/// Makes a [FcThemeData] available below.
class FcTheme extends InheritedWidget {
  const FcTheme({required this.data, required super.child, super.key});

  final FcThemeData data;

  static FcThemeData of(BuildContext context) {
    final theme = context.dependOnInheritedWidgetOfExactType<FcTheme>();
    assert(theme != null, 'No FcTheme above ${context.widget.runtimeType}');
    return theme!.data;
  }

  @override
  bool updateShouldNotify(FcTheme oldWidget) => data != oldWidget.data;
}

/// The agent whose chat or page this is. Tints the bubble of the user, the send
/// button and the orb; the rest of the app keeps its own accent.
class AgentTint extends InheritedWidget {
  const AgentTint({required this.hue, required super.child, super.key});

  final AgentHue hue;

  /// The colors of the agent above [context], or of the app outside of a chat.
  static HueColors of(BuildContext context) {
    final tint = context.dependOnInheritedWidgetOfExactType<AgentTint>();
    return FcTheme.of(context).colors.hue(tint?.hue ?? AgentHue.wing);
  }

  @override
  bool updateShouldNotify(AgentTint oldWidget) => hue != oldWidget.hue;
}

/// Shorthands for the roles, which are used in nearly every build method.
extension FcBuildContext on BuildContext {
  FcThemeData get fc => FcTheme.of(this);
  FcColors get colors => FcTheme.of(this).colors;
  FcType get type => FcTheme.of(this).type;
}
