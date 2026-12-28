import 'package:fc_design/fc_design.dart';
import 'package:fc_design/src/app/native/system_settings.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show ColorScheme, Theme;

import 'sample/sample_app.dart';
import 'support.dart';

void main() {
  late BuildContext inside;
  final probe = Builder(
    builder: (context) {
      inside = context;
      return const SizedBox.expand();
    },
  );

  /// Shows an app whose platform side answers with [settings].
  Future<void> pump(
    WidgetTester tester, {
    Map<String, Object?>? settings,
    FcAppearance appearance = FcAppearance.system,
    bool wallpaperColors = true,
    bool reduceMotion = false,
    bool reduceTransparency = false,
    DesignLanguage? language,
    Locale? locale,
  }) async {
    const channel = MethodChannel('ai.flutterclaw/design/system');
    SystemSettingsReader.forget();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'get' ? settings : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await tester.pumpWidget(
      FcApp(
        routerConfig: singlePageRouter(probe),
        title: 'Test',
        appearance: appearance,
        wallpaperColors: wallpaperColors,
        reduceMotion: reduceMotion,
        reduceTransparency: reduceTransparency,
        languageOverride: language,
        locale: locale,
        supportedLocales: const [Locale('en'), Locale('ar')],
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle();
  }

  ColorScheme scheme() => Theme.of(inside).colorScheme;

  for (final look in const [material, cupertino]) {
    testWidgets('a tab says its name before what waits there, ${look.name}', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpFcApp(home: const SampleApp(), look: look);
      final inbox = find.bySemanticsLabel('Inbox, 2 need you');
      expect(inbox, findsOneWidget);
      final data = tester.getSemantics(inbox).getSemanticsData();
      if (look.language == DesignLanguage.material) {
        expect(data.hint, 'Tab 2 of 4');
      }
      semantics.dispose();
    });
  }

  testWidgets('follows the brightness of the system, unless told otherwise', (
    tester,
  ) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await pump(tester);
    expect(inside.colors.isDark, isTrue);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pump();
    expect(inside.colors.isDark, isFalse);
    await pump(tester, appearance: FcAppearance.dark);
    expect(inside.colors.isDark, isTrue);
  });

  testWidgets('blurs nothing itself when the app does not want it', (
    tester,
  ) async {
    await pump(tester, language: DesignLanguage.glass);
    expect(inside.fc.solidGlass, isFalse);
    await pump(
      tester,
      language: DesignLanguage.glass,
      reduceTransparency: true,
    );
    expect(inside.fc.solidGlass, isTrue);
  });

  testWidgets('the icons of the system bars can be read in both appearances', (
    tester,
  ) async {
    for (final (appearance, icons) in const [
      (FcAppearance.light, Brightness.dark),
      (FcAppearance.dark, Brightness.light),
    ]) {
      await pump(tester, appearance: appearance);
      final style = SystemChrome.latestStyle!;
      expect(style.statusBarIconBrightness, icons);
      expect(style.systemNavigationBarIconBrightness, icons);
      expect(style.systemNavigationBarColor!.a, 0);
      expect(style.systemNavigationBarContrastEnforced, isFalse);
    }
  });

  testWidgets('contrast and reduced motion reach the theme', (tester) async {
    await pump(tester);
    expect(inside.colors.highContrast, isFalse);
    expect(inside.fc.motion.reduced, isFalse);
    await tester.fromSystem('changed', {'contrast': 1.0});
    await tester.pumpAndSettle();
    expect(inside.colors.highContrast, isTrue);

    await pump(tester, reduceMotion: true);
    expect(inside.fc.motion.reduced, isTrue);
    // Also for the widgets of Flutter.
    expect(MediaQuery.disableAnimationsOf(inside), isTrue);
  });

  group('wallpaper', () {
    const roles = {
      'accent1_500': 0xFF3F7D3F,
      'primary_light': 0xFF102030,
      'primary_dark': 0xFFA0B0C0,
      'surface_light': 0xFFFAFBFC,
      'surface_dark': 0xFF101112,
    };

    testWidgets('gives its finished roles, and follows a new one', (
      tester,
    ) async {
      await pump(tester, settings: {'wallpaper': roles});
      expect(scheme().primary, const Color(0xFF102030));
      expect(inside.colors.page, const Color(0xFFFAFBFC));
      await tester.fromSystem('changed', {
        'wallpaper': {...roles, 'primary_light': 0xFF405060},
      });
      await tester.pumpAndSettle();
      expect(scheme().primary, const Color(0xFF405060));
      await pump(
        tester,
        settings: {'wallpaper': roles},
        appearance: FcAppearance.dark,
      );
      expect(scheme().primary, const Color(0xFFA0B0C0));
    });

    testWidgets('is on the ground before the app, and in its first build', (
      tester,
    ) async {
      const channel = MethodChannel('ai.flutterclaw/design/system');
      SystemSettingsReader.forget();
      final messenger = tester.binding.defaultBinaryMessenger
        ..setMockMethodCallHandler(channel, (_) async => {'wallpaper': roles});
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(const FcFirstGround());
      await tester.pump();
      final ground = tester.widget<ColoredBox>(find.byType(ColoredBox));
      expect(ground.color, const Color(0xFFFAFBFC));
      await tester.pumpWidget(
        FcApp(routerConfig: singlePageRouter(probe), title: 'Test'),
      );
      expect(scheme().primary, const Color(0xFF102030));
      expect(inside.colors.page, ground.color);
    });

    testWidgets('gives only tones before Android 14', (tester) async {
      await pump(
        tester,
        settings: {
          'wallpaper': {
            'accent1_500': 0xFF3F7D3F,
            'accent1_600': 0xFF2F6D2F,
            'accent1_200': 0xFF9FDD9F,
          },
        },
      );
      expect(scheme().primary, const Color(0xFF2F6D2F));
    });

    testWidgets('is not used when the user prefers our colors', (tester) async {
      await pump(tester);
      final own = scheme().primary;
      await pump(
        tester,
        settings: {'wallpaper': roles},
        wallpaperColors: false,
      );
      expect(scheme().primary, own);
    });
  });

  testWidgets('tells the platform how the app looks', (tester) async {
    final sent = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ai.flutterclaw/design/system'),
      (call) async {
        if (call.method == 'appearance') sent.add(call.arguments);
        return null;
      },
    );
    Widget app(FcAppearance appearance, Locale locale) => FcApp(
      routerConfig: singlePageRouter(probe),
      title: 'Test',
      appearance: appearance,
      languageOverride: DesignLanguage.cupertino,
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('ar')],
    );
    await tester.pumpWidget(app(FcAppearance.system, const Locale('en')));
    await tester.pumpAndSettle();
    await tester.pumpWidget(app(FcAppearance.dark, const Locale('ar')));
    await tester.pumpAndSettle();
    expect(sent, [
      {'dark': null, 'rightToLeft': false},
      {'dark': true, 'rightToLeft': true},
    ]);
    expect(Directionality.of(inside), TextDirection.rtl);
  });

  testWidgets('pages fade when the user prefers that', (tester) async {
    await tester.pumpFcApp(home: const NumbersPage(), look: cupertino);
    await tester.fromSystem('changed', {'crossFade': true});
    await tester.pumpAndSettle();
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).last);
    navigator.push(
      fcPage<void>(child: const NumbersPage(title: 'Second'))
          .createRoute(navigator.context),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // Where it stays, instead of coming in from the side.
    expect(tester.getTopLeft(find.text('Second').first).dx, 16);
    await tester.pumpAndSettle();
  });
}
