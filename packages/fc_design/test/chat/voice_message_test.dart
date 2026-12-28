import 'package:fc_design/fc_design.dart';
import 'package:fc_design/src/chat/attachments/sound_line.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

final class _Sound extends ChangeNotifier implements FcSound {
  final List<String> calls = [];

  @override
  FcSoundState state = FcSoundState.still;
  @override
  Duration place = Duration.zero;
  @override
  Duration? length = const Duration(seconds: 100);
  @override
  double speed = 1;

  void turn(FcSoundState next) {
    state = next;
    notifyListeners();
  }

  @override
  void play() {
    calls.add('play');
    turn(FcSoundState.playing);
  }

  @override
  void pause() {
    calls.add('pause');
    turn(FcSoundState.still);
  }

  @override
  void seek(Duration to) {
    calls.add('seek ${to.inSeconds}');
    place = to;
    notifyListeners();
  }

  @override
  void turnSpeed() {
    speed = 1.5;
    notifyListeners();
  }
}

const _file = FcAttachment(
  id: 'v',
  name: 'Voice message.m4a',
  kind: FcAttachmentKind.audio,
  detail: '1:40',
);

const _looks = [
  FcLook(DesignLanguage.glass),
  FcLook(DesignLanguage.material),
  FcLook(DesignLanguage.material, direction: TextDirection.rtl),
  FcLook(DesignLanguage.glass, textScale: 2),
  FcLook(DesignLanguage.glass, brightness: Brightness.dark),
  FcLook(DesignLanguage.material, brightness: Brightness.dark),
];

void main() {
  late _Sound sound;
  setUp(() => sound = _Sound());
  tearDown(() => sound.dispose());

  Widget message({FcVoicePlace place = FcVoicePlace.said}) => Center(
    child: FcVoiceMessage(attachment: _file, sound: sound, place: place),
  );

  testWidgets('plays and pauses where it is', (tester) async {
    await tester.pumpChat(message());
    expect(find.text('1:40'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Play, Voice message.m4a'));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Pause, Voice message.m4a'));
    await tester.pump();
    expect(sound.calls, ['play', 'pause']);
  });

  testWidgets('shows what has passed and the rest while it plays, and rests '
      'without a frame', (tester) async {
    await tester.pumpChat(message());
    expect(tester.binding.hasScheduledFrame, isFalse);
    sound.play();
    await tester.pump();
    sound.place = const Duration(seconds: 40);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('0:40'), findsOneWidget);
    expect(find.text('−1:00'), findsOneWidget);
    sound.pause();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  for (final direction in TextDirection.values) {
    testWidgets('time runs from left to right, ${direction.name}', (
      tester,
    ) async {
      await tester.pumpChat(
        message(),
        look: FcLook(DesignLanguage.glass, direction: direction),
      );
      final line = tester.getRect(find.byType(SoundLine));
      await tester.tapAt(line.topLeft + Offset(line.width / 4, 8));
      await tester.pump();
      expect(sound.calls, ['seek 25']);
      final drag = await tester.startGesture(line.topLeft + const Offset(9, 8));
      await drag.moveBy(const Offset(30, 0));
      await drag.moveTo(line.topLeft + Offset(line.width * 0.75, 8));
      await tester.pump();
      expect(find.text('1:15'), findsOneWidget);
      expect(sound.calls, hasLength(1), reason: 'the finger is still there');
      await drag.up();
      await tester.pump();
      expect(sound.calls.last, 'seek 75');
    });
  }

  testWidgets('a screen reader finds the menu of a file behind its button', (
    tester,
  ) async {
    final actions = [
      FcAction(label: 'Share', icon: FcIcon.share, onSelected: () {}),
    ];
    await tester.pumpChat(
      Column(
        children: [
          FcVoiceMessage(
            attachment: _file,
            sound: sound,
            place: FcVoicePlace.made,
            actions: actions,
          ),
          FcFileCard(
            attachment: const FcAttachment(id: 'f', name: 'Tickets.pdf'),
            onOpen: () {},
            actions: actions,
          ),
        ],
      ),
    );
    expect(tester.findObstacles(target: 0), isEmpty);
    expect(find.semantics.byLabel('More'), findsExactly(2));
  });

  testWidgets('a screen reader and the arrow keys move it', (tester) async {
    final handle = tester.ensureSemantics();
    sound.place = const Duration(seconds: 20);
    await tester.pumpChat(message());
    final node = tester.getSemantics(find.byType(SoundLine));
    expect(node.getSemanticsData().flagsCollection.isSlider, isTrue);
    // Said as a length of time: digits are read as a time of day.
    expect(node.value, '20 s of 1 min 40 s');
    expect(node.increasedValue, '25 s of 1 min 40 s');
    tester.semantics.performAction(
      find.semantics.byAction(SemanticsAction.increase),
      SemanticsAction.increase,
    );
    await tester.pump();
    expect(sound.calls, ['seek 25']);
    expect(
      tester.getSemantics(find.byType(SoundLine)).value,
      '25 s of 1 min 40 s',
    );
    Focus.of(
      tester.element(
        find.descendant(
          of: find.byType(SoundLine),
          matching: find.byType(GestureDetector),
        ),
      ),
    ).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(sound.calls.last, 'seek 20');
    handle.dispose();
  });

  testWidgets('a screen reader that comes to the line hears where it is now', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpChat(message());
    sound.play();
    await tester.pump();
    sound.place = const Duration(seconds: 40);
    await tester.pump(const Duration(seconds: 1));
    tester.semantics.performAction(
      find.semantics.byAction(SemanticsAction.increase),
      SemanticsAction.didGainAccessibilityFocus,
    );
    await tester.pump();
    expect(
      tester.getSemantics(find.byType(SoundLine)).value,
      '40 s of 1 min 40 s',
    );
    sound.pause();
    await tester.pumpAndSettle();
    handle.dispose();
  });

  testWidgets(
    'its symbols are solid, and the speed reads the same everywhere',
    (tester) async {
      await tester.pumpChat(
        message(),
        look: const FcLook(
          DesignLanguage.material,
          direction: TextDirection.rtl,
        ),
      );
      expect(tester.widget<Icon>(find.byType(Icon).first).fill, 1);
      final speed = tester.renderObject<RenderParagraph>(
        find.textContaining('×', findRichText: true).last,
      );
      expect(speed.textDirection, TextDirection.ltr);
    },
  );

  testWidgets('every part of it is large enough for a finger', (tester) async {
    final handle = tester.ensureSemantics();
    for (final look in _looks) {
      await tester.pumpChat(message(), look: look);
      expect(tester.takeException(), isNull);
      await expectLater(
        tester,
        meetsGuideline(
          look.language == DesignLanguage.material
              ? androidTapTargetGuideline
              : iOSTapTargetGuideline,
        ),
      );
    }
    handle.dispose();
  });

  testWidgets('one that has no length yet cannot be moved', (tester) async {
    sound.length = null;
    await tester.pumpChat(message());
    await tester.tap(find.byType(SoundLine));
    expect(sound.calls, isEmpty);
  });

  testWidgets('looks', (tester) async {
    sound
      ..state = FcSoundState.still
      ..place = const Duration(seconds: 37);
    final fresh = _Sound();
    addTearDown(fresh.dispose);
    await tester.shootChat(
      'voice_message',
      looks: tall(_looks, 420),
      Padding(
        padding: const EdgeInsets.all(FcSpace.x4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: FcSpace.x4,
          children: [
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: FcVoiceMessage(
                attachment: _file,
                sound: sound,
                place: FcVoicePlace.said,
                actions: [FcAction(label: 'Share', onSelected: () {})],
              ),
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FcVoiceMessage(
                attachment: _file,
                sound: fresh,
                actions: [FcAction(label: 'Share', onSelected: () {})],
              ),
            ),
            FcVoiceMessage(
              attachment: _file,
              sound: fresh,
              place: FcVoicePlace.waiting,
              onRemove: () {},
            ),
          ],
        ),
      ),
    );
  });
}
