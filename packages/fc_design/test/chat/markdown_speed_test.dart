import 'package:fc_design/fc_design.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'samples.dart';
import 'support.dart';

/// What it costs to add a few words to a reply, for a short one and a long one.
void main() {
  Future<({int built, double micros})> append(
    WidgetTester tester, {
    required int length,
  }) async {
    final text = StringBuffer();
    while (text.length < length) {
      text.write(technicalAnswer);
    }
    final stream = FcReplyStream(text: '$text\n\nThe last paragraph begins ');
    await tester.pumpChat(
      FcTranscript(
        ids: const ['question', 'answer'],
        itemBuilder: (context, id) => id == 'question'
            ? const Text('Why is it slow?')
            : FcMarkdown.live(stream: stream),
      ),
    );

    var built = 0;
    debugOnRebuildDirtyWidget = (_, _) => built++;
    final times = <int>[];
    for (var i = 0; i < 60; i++) {
      stream.add('and *goes* on ');
      final watch = Stopwatch()..start();
      await tester.pump(const Duration(milliseconds: 100));
      times.add(watch.elapsedMicroseconds);
    }
    debugOnRebuildDirtyWidget = null;
    expect(find.textContaining('goes on', findRichText: true), findsOneWidget);
    stream
      ..finish()
      ..dispose();
    times.sort();
    return (built: built, micros: times[times.length ~/ 2].toDouble());
  }

  testWidgets('adding to a reply of 30 KB costs as much as to one of 3 KB', (
    tester,
  ) async {
    await append(tester, length: 3000); // Warms up the compiler.
    final short = await append(tester, length: 3000);
    final long = await append(tester, length: 30000);
    debugPrint(
      '3 KB: ${short.micros} µs, ${short.built} widgets; '
      '30 KB: ${long.micros} µs, ${long.built} widgets',
    );
    // The same widgets are built, and time does not follow the length.
    expect(long.built, lessThanOrEqualTo(short.built + 60));
    expect(long.micros, lessThan(short.micros * 3));
  }, semanticsEnabled: false);

  testWidgets('complete blocks are not painted again', (tester) async {
    final stream = FcReplyStream(text: '$technicalAnswer\n\n' * 4);
    stream.add('The end ');
    await tester.pumpChat(
      SingleChildScrollView(child: FcMarkdown.live(stream: stream)),
    );
    final painted = <RenderParagraph>{};
    debugOnProfilePaint = (object) {
      if (object is RenderParagraph) painted.add(object);
    };
    addTearDown(() => debugOnProfilePaint = null);
    stream.add('and more ');
    await tester.pump(const Duration(milliseconds: 100));
    debugOnProfilePaint = null;

    // The last paragraph and the few blocks that share a layer with it.
    final all = tester.renderObjectList<RenderParagraph>(
      find.descendant(
        of: find.byType(FcMarkdown),
        matching: find.byType(RichText),
      ),
    );
    expect(painted, contains(all.last));
    expect(all.length, greaterThan(60));
    expect(painted.length, lessThan(all.length / 3));
    stream
      ..finish()
      ..dispose();
  });
}
