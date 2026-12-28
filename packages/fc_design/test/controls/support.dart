import 'package:fc_design/src/foundation/theme.dart' show DesignLanguage;
import 'package:fc_design/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

// The controls only, so that these tests do not depend on the rest of the package.
export 'package:fc_design/src/app/bar_item.dart';
export 'package:fc_design/src/app/strings.dart';
export 'package:fc_design/src/controls/action.dart';
export 'package:fc_design/src/controls/button.dart';
export 'package:fc_design/src/controls/chip.dart';
export 'package:fc_design/src/controls/choice.dart';
export 'package:fc_design/src/controls/feedback/indicators.dart';
export 'package:fc_design/src/controls/feedback/progress.dart';
export 'package:fc_design/src/controls/feedback/skeleton.dart';
export 'package:fc_design/src/controls/feedback/spinner.dart';
export 'package:fc_design/src/controls/feedback/surfaces.dart';
export 'package:fc_design/src/controls/fields/text_field.dart';
export 'package:fc_design/src/controls/haptics.dart';
export 'package:fc_design/src/controls/identity/agent_orb.dart';
export 'package:fc_design/src/controls/lists/plain_row.dart';
export 'package:fc_design/src/controls/lists/row.dart';
export 'package:fc_design/src/controls/lists/row_surface.dart';
export 'package:fc_design/src/controls/lists/rows.dart';
export 'package:fc_design/src/controls/lists/section.dart';
export 'package:fc_design/src/controls/lists/swipe.dart';
export 'package:fc_design/src/controls/overlays/dialogs.dart';
export 'package:fc_design/src/controls/overlays/menu.dart';
export 'package:fc_design/src/controls/overlays/notice.dart';
export 'package:fc_design/src/controls/overlays/pickers.dart';
export 'package:fc_design/src/controls/overlays/sheet.dart';
export 'package:fc_design/src/controls/overlays/wheel_keys.dart';
export 'package:fc_design/src/controls/pressable.dart';
export 'package:fc_design/src/controls/tappable.dart';
export 'package:fc_design/src/controls/toggles.dart';
export 'package:fc_design/src/foundation/colors.dart';
export 'package:fc_design/src/foundation/icons.dart';
export 'package:fc_design/src/foundation/metrics.dart';
export 'package:fc_design/src/foundation/motion.dart';
export 'package:fc_design/src/foundation/palette.dart';
export 'package:fc_design/src/foundation/platform_themes.dart';
export 'package:fc_design/src/foundation/theme.dart';
export 'package:fc_design/src/foundation/type.dart';
export 'package:fc_design/src/material/motion.dart';
export 'package:fc_design/src/material/spring_shape.dart';
export 'package:fc_design/src/material/states.dart';

/// Renders [gallery] with every look of [looks] to
/// `build/shots/controls/[name]_[look].png`.
void shootGallery(
  String name,
  Widget Function() gallery, {
  List<FcLook> looks = FcLook.basics,
  Future<void> Function(WidgetTester tester)? before,
}) {
  for (final look in looks) {
    testWidgets('$name ${look.name}', (tester) async {
      // A box keeps the shadows it was first painted with.
      debugDisableShadows = false;
      try {
        await tester.pumpFc(gallery(), look: look);
        await before?.call(tester);
        expect(tester.takeException(), isNull);
        await tester.shoot('controls/${name}_${look.name}');
      } finally {
        debugDisableShadows = true;
      }
    });
  }
}

/// [widget] with what an app adds around its pages: the keyboard shortcuts and
/// the notice of taps outside of something.
Widget withKeyboard(Widget widget) => Shortcuts(
  shortcuts: WidgetsApp.defaultShortcuts,
  child: Actions(
    actions: WidgetsApp.defaultActions,
    child: TapRegionSurface(child: widget),
  ),
);

/// Runs [body] for iOS and for Android, with motion unless it says otherwise.
void onBoth(
  String name,
  Future<void> Function(WidgetTester tester, FcLook look) body, {
  bool reduceMotion = false,
}) {
  for (final language in [DesignLanguage.cupertino, DesignLanguage.material]) {
    testWidgets('$name (${language.name})', (tester) async {
      await body(tester, FcLook(language, reduceMotion: reduceMotion));
    });
  }
}

/// Moves the keyboard focus on, like Tab does.
Future<void> focusNext(WidgetTester tester) async {
  FocusManager.instance.highlightStrategy =
      FocusHighlightStrategy.alwaysTraditional;
  addTearDown(
    () => FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.automatic,
  );
  FocusManager.instance.primaryFocus!.nextFocus();
  await tester.pump();
}

/// Shows [child] in place of what [WidgetTester.pumpFc] showed before. Its page
/// would otherwise stay as it is.
Future<void> pumpAgain(
  WidgetTester tester,
  Widget child, {
  required FcLook look,
  bool settle = true,
}) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pumpFc(child, look: look, settle: settle);
}

/// What the user felt, by the name of the method of the platform.
List<String> feltHaptics(WidgetTester tester) {
  final felt = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'HapticFeedback.vibrate') {
      felt.add('${call.arguments}'.split('.').last);
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return felt;
}
