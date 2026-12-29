import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (name, look) in const [
    ('glass', FcLook(DesignLanguage.glass)),
    ('material', FcLook(DesignLanguage.material)),
    ('large', FcLook(DesignLanguage.material, textScale: 2)),
    (
      'largest and narrow',
      FcLook(DesignLanguage.glass, size: Size(320, 569), textScale: 3.1),
    ),
  ]) {
    testWidgets('has the room it says and no more, $name', (tester) async {
      late double height;
      await tester.pumpFc(
        Builder(
          builder: (context) {
            height = FcCallStrip.heightOf(context);
            return Align(
              alignment: Alignment.topCenter,
              child: FcCallStrip(
                state: FcVoiceState.thinking,
                title: 'An agent with quite a long name',
                label: 'Talking with an agent',
                status: 'Searches the web for the weather in Lisbon',
                onMute: (_) {},
                onOpen: () {},
                onEnd: () {},
              ),
            );
          },
        ),
        look: look,
        settle: false,
      );
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(FcCallStrip)).height, height);
      expect(height, lessThan(look.size.height / 4));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('its buttons do what they say, and the rest opens it', (
    tester,
  ) async {
    final calls = <String>[];
    Widget strip({bool muted = false, bool rests = false}) => Align(
      alignment: Alignment.topCenter,
      child: FcCallStrip(
        state: rests ? FcVoiceState.paused : FcVoiceState.listening,
        title: 'Molty',
        label: 'Talking with Molty',
        status: rests ? 'Paused' : null,
        muted: muted,
        onMute: (muted) => calls.add('mute $muted'),
        onResume: rests ? () => calls.add('resume') : null,
        onOpen: () => calls.add('open'),
        onEnd: () => calls.add('end'),
      ),
    );
    await tester.pumpFc(strip(), settle: false);
    expect(find.bySemanticsLabel('Talking with Molty\nListening'), findsOne);
    await tester.tap(find.bySemanticsLabel('Mute'));
    await tester.tap(find.text('Molty'));
    await tester.pumpFc(strip(muted: true));
    expect(find.text('Muted'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Unmute'));
    await tester.pumpFc(strip(rests: true));
    await tester.tap(find.bySemanticsLabel('Resume'));
    await tester.tap(find.bySemanticsLabel('End'));
    expect(calls, ['mute true', 'open', 'mute false', 'resume', 'end']);
  });

  testWidgets('pages give the room back in one move', (tester) async {
    Widget frame({Widget? strip, double height = 0}) => FcTopStrip(
      strip: strip,
      height: height,
      child: Builder(
        builder: (context) => Padding(
          padding: MediaQuery.paddingOf(context),
          child: const Align(
            alignment: Alignment.topCenter,
            child: Text('Page'),
          ),
        ),
      ),
    );
    double top() => tester.getTopLeft(find.text('Page')).dy;
    final shown = ValueNotifier(false);
    addTearDown(shown.dispose);
    await tester.pumpFc(
      ValueListenableBuilder(
        valueListenable: shown,
        builder: (context, isShown, _) => isShown
            ? frame(strip: const SizedBox(height: 50), height: 50)
            : frame(),
      ),
      look: const FcLook(DesignLanguage.material, reduceMotion: false),
    );
    final alone = top();
    // At once: a page that the strip comes from still covers this one.
    shown.value = true;
    await tester.pump();
    await tester.pump();
    expect(top(), alone + 50);
    await tester.pumpAndSettle();
    shown.value = false;
    await tester.pump();
    expect(top(), alone + 50);
    await tester.pumpAndSettle();
    expect(top(), alone);
  });
}
