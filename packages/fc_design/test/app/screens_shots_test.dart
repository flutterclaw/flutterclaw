import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sample/sample_app.dart';
import 'sample/settings.dart';

/// Whole screens with believable content: build/shots/app/*.png.
void main() {
  const iphone = (Size(402, 874), EdgeInsets.only(top: 62, bottom: 34));
  const pixel = (Size(412, 892), EdgeInsets.only(top: 40, bottom: 24));
  const looks = [
    FcLook(DesignLanguage.glass),
    FcLook(DesignLanguage.glass, brightness: Brightness.dark),
    FcLook(DesignLanguage.cupertino),
    FcLook(DesignLanguage.material),
    FcLook(DesignLanguage.material, brightness: Brightness.dark),
  ];

  final phones = <String, Widget>{
    'chats': const SampleApp(),
    'chat': const SampleApp(chat: 0),
    'inbox': const SampleApp(start: 'inbox', running: true),
    'routines': const SampleApp(start: 'routines'),
    'agents': const SampleApp(start: 'agents'),
    'agent': const SampleApp(start: 'agents', agent: 0),
    'settings': const SettingsScreen(),
  };
  for (final MapEntry(key: name, value: screen) in phones.entries) {
    testWidgets('$name on a phone', (tester) async {
      for (final look in looks) {
        final (size, padding) = look.language.isApple ? iphone : pixel;
        final shown = look.inWindow(size, padding);
        await tester.pumpFcApp(
          home: KeyedSubtree(key: UniqueKey(), child: screen),
          look: shown,
          picture: true,
        );
        expect(tester.takeException(), isNull);
        await tester.shoot('app/${name}_${shown.name}');
      }
    });
  }

  final wide = <String, Widget>{
    'chats': const SampleApp(chat: 0, inspector: true),
    'agents': const SampleApp(start: 'agents', agent: 0),
  };
  for (final MapEntry(key: name, value: screen) in wide.entries) {
    testWidgets('$name in larger windows', (tester) async {
      for (final look in looks) {
        for (final size in const [
          Size(700, 840),
          Size(1024, 768),
          Size(1366, 1024),
        ]) {
          final shown = look.inWindow(
            size,
            const EdgeInsets.only(top: 24, bottom: 20),
          );
          await tester.pumpFcApp(
            home: KeyedSubtree(key: UniqueKey(), child: screen),
            look: shown,
            picture: true,
          );
          expect(tester.takeException(), isNull);
          await tester.shoot('app/${name}_${shown.name}');
        }
      }
    });
  }
}
