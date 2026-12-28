import 'package:fc_design/fc_design.dart';
import 'package:fc_design/src/controls/focus_mark.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

final class _Sound extends ChangeNotifier implements FcSound {
  @override
  FcSoundState state = FcSoundState.still;
  @override
  Duration place = const Duration(seconds: 30);
  @override
  Duration? length = const Duration(seconds: 100);
  @override
  double speed = 1;
  @override
  void play() {}
  @override
  void pause() {}
  @override
  void seek(Duration to) {}
  @override
  void turnSpeed() {}
}

/// What somebody with a keyboard sees in a chat on Android.
void main() {
  Widget page(List<Widget> children) => FcPage(
    title: 'Chat',
    slivers: [
      SliverPadding(
        padding: const EdgeInsets.all(16),
        sliver: SliverList.list(children: children),
      ),
    ],
  );

  for (final look in const [
    FcLook(DesignLanguage.material),
    FcLook(DesignLanguage.material, brightness: Brightness.dark),
    FcLook(DesignLanguage.material, direction: TextDirection.rtl),
    FcLook(DesignLanguage.material, textScale: 2),
  ]) {
    group(look.name, () {
      testWidgets('attachments and voice messages', (tester) async {
        final sound = _Sound();
        addTearDown(sound.dispose);
        await tester.pumpFcApp(
          home: page([
            FcVoiceMessage(
              attachment: const FcAttachment(
                id: 'v',
                name: 'Voice message.m4a',
                kind: FcAttachmentKind.audio,
                detail: '1:40',
              ),
              sound: sound,
              place: FcVoicePlace.said,
            ),
            const SizedBox(height: 16),
            FcAttachmentGrid(
              attachments: [
                const PaintedImage(AgentHue.coral).attachment('Beach'),
                const PaintedImage(AgentHue.wing).attachment('Castle'),
                const PaintedImage(AgentHue.coral).attachment('Tram'),
              ],
              onOpen: (_) {},
            ),
            const SizedBox(height: 16),
            FcFileCard(
              attachment: const FcAttachment(id: 'f', name: 'Tickets.pdf'),
              onOpen: () {},
            ),
          ]),
          look: look,
        );
        expect(await tester.findKeyGaps(), isEmpty);
      });

      testWidgets('a link', (tester) async {
        await tester.pumpFcApp(
          home: page([
            FcMarkdown(
              text:
                  'Tickets are at [the **palace** of Sintra](https://a.example), '
                  'and [the tram](https://b.example) goes there.',
              onLink: (_) {},
            ),
          ]),
          look: look,
        );
        // They are one text, so `findKeyGaps` cannot tell them apart.
        final marks = find.descendant(
          of: find.byType(FcMarkdown),
          matching: find.byType(FocusMark),
        );
        final outline = paints
          ..drrect(color: tester.element(marks).colors.focus);
        expect(marks, isNot(outline));
        for (final name in ['first', 'second']) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();
          expect(marks, outline);
          await tester.shoot('chat/focus_link_${name}_${look.name}');
        }
      });
    });
  }
}
