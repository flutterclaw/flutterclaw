import 'dart:ui' as ui;

import 'package:fc_design/src/foundation/direction.dart';
import 'package:fc_design/src/foundation/line_breaks.dart';
import 'package:fc_design/src/foundation/whole_words.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const _korean = '에이전트가 이 휴대폰의 캘린더와 연락처를 사용할 수 있게 허용합니다.';
const _japanese = 'このスマートフォンのカレンダーをエージェントが使えるようにします。';

/// The words at both sides of every end of a line.
List<(String, String)> _breaks(WidgetTester tester) {
  final paragraph = tester.renderObject<RenderParagraph>(find.byType(RichText));
  final text = paragraph.text.toPlainText(includeSemanticsLabels: false);
  final painter = TextPainter(
    text: paragraph.text,
    textDirection: paragraph.textDirection,
  )..layout(maxWidth: paragraph.constraints.maxWidth);
  final found = <(String, String)>[];
  for (var at = 0; at < text.length;) {
    at = painter.getLineBoundary(TextPosition(offset: at)).end;
    if (at < text.length) {
      found.add((text.substring(0, at), text.substring(at)));
    }
  }
  painter.dispose();
  return found;
}

void main() {
  test('text in most languages stays the very same', () {
    for (final text in [
      '',
      'Hello',
      'Привет, мир',
      'مرحبا بالعالم',
      'नमस्ते 1',
    ]) {
      expect(identical(withWholeWords(text), text), isTrue, reason: text);
    }
    expect(withWholeWords('Lobster 🦞'), 'Lobster 🦞');
  });

  // What is invisible, written with signs.
  String shown(String text, {double? size}) => withWholeWords(text, size: size)
      .replaceAll('\u200D', '+')
      .replaceAll('\u200B', '|')
      .replaceAll('\u00A0', '~');

  test('joins the syllables of a word and its particle, not two words', () {
    expect(shown('새 채팅'), '새 채+팅');
    expect(shown('Molty가'), 'Molty+가');
    expect(shown('“답”을'), '“답”+을');
    expect(shown('10분'), '10+분');
    // A slash is a good place to end a line.
    expect(shown('키/모델'), '키/모+델');
  });

  test('names, commands and codes stay whole', () {
    for (final (text, whole) in [
      ('Wi-Fi is off', 'Wi-+Fi is off'),
      ('E-Mail-Adresse', 'E-+Mail-Adresse'),
      ('y a-t-il', 'y a-+t-+il'),
      ('hermes gateway --detach', 'hermes gateway -+-+detach'),
      ('Send /newbot, or “/setprivacy”.', 'Send /+newbot, or “/+setprivacy”.'),
      ('開き、/newbotを送信', '開+き、/+newbot+を送+信'),
      ('9d0c-ab12', '9d0c-+ab12'),
      ('7d9f0c52-ba5b', '7d9f0c52-+ba5b'),
    ]) {
      expect(shown(text), whole);
    }
    for (final text in [
      // A good place to end a line.
      'Telegram-Benachrichtigungen', 'agents/tools',
      // No line ends there anyway.
      'v1.2.3', '192.168.1.20', '2026-03-17', '-5', '7 / 9', 'a - b',
      // Arabic letters would change beside a joiner.
      'و/أو',
    ]) {
      expect(withWholeWords(text), same(text));
    }
  });

  test('a name that is longer than a line breaks after its signs', () {
    for (final (text, parts) in [
      (
        'flutterclaw-2026-03-17.fcbackup',
        'flutterclaw-|2026-|03-|17.|fcbackup',
      ),
      ('agent.unattended_max_turns', 'agent.|unattended_|max_|turns'),
      (
        'http://192.168.1.20:8642/sign-in',
        'http://|192.|168.|1.|20:|8642/|sign-in',
      ),
    ]) {
      expect(shown(text), parts);
    }
    // Only as long as the letters are small does this one fit.
    expect(shown('192.168.1.20'), '192.168.1.20');
    expect(shown('192.168.1.20', size: 34), '192.|168.|1.20');
    expect(shown('example.com', size: 34), 'example.com');
    // The marks of the sentence are no letters of the name.
    expect(shown('192.168.1.20, or', size: 34), '192.|168.|1.20, or');
  });

  test('a number stays with what it counts', () {
    for (final (text, whole) in [
      ('10:00 AM', '10:00~AM'),
      ('10:00 น.', '10:00~น.'),
      ('13 เม.ย. 2569', '13~เม.ย. 2569'),
      ('20. März, 9:00', '20.~März, 9:00'),
      ('Mar 12, noon', 'Mar~12, noon'),
      ('13 thg 4', '13~thg~4'),
      ('12 °C', '12~°C'),
      ('9:00 – 10:00', '9:00~– 10:00'),
      ('9:00–10:00', '9:00–+10:00'),
      ('3 个文件', '3~个文件'),
      ('4月13日', '4+月+13+日'),
      ('上午9:05', '上午+9:05'),
    ]) {
      expect(shown(text), whole);
    }
    // Together they would be too long for a line.
    for (final text in ['12 Benachrichtigungen', 'in 2026 everything']) {
      expect(withWholeWords(text), same(text));
    }
    expect(shown('515.550 Zeichen', size: 34), '515.550 Zeichen');
  });

  test('words of Thai that the dictionary does not know stay whole', () {
    expect(shown('เลือกเอเจนต์ในแชท'), 'เลือก|เอ+เจ+น+ต์|ใน|แช+ท');
    // What stands above or below a letter stays with it.
    expect(shown('แซนด์บ็อกซ์'), 'แซ+น+ด์+บ็+อ+ก+ซ์');
  });

  test('a word in katakana and a short one in kanji stay whole', () {
    const text = 'このスマートフォンの頭脳は、エージェントが自分で選びます。設定でいつでも変更できます。';
    final whole = shown(text);
    for (final word in ['ス+マ+ー+ト+フ+ォ+ン', 'エ+ー+ジ+ェ+ン+ト', '頭+脳', '設+定']) {
      expect(whole, contains(word));
    }
    // Between them a line of a long text ends anywhere.
    expect(whole, contains('ンの頭'));
  });

  test('an ending in Japanese stays whole, and after a long word it moves', () {
    const text = 'HermesやOpenClawが動くコンピュータか、このアプリを入れた別のスマートフォンです。';
    expect(shown(text), endsWith('ス+マ+ー+ト+フ+ォ+ン+で+す+。'));
    // In large letters the word is as wide as a line.
    expect(shown(text, size: 34), endsWith('ス+マ+ー+ト+フ+ォ+ンで+す+。'));
    expect(
      shown('パスワードなしでは誰も開けません。長いパスワードを選んでください。'),
      allOf(contains('ま+せ+ん。'), endsWith('く+だ+さ+い+。')),
    );
    expect(shown('マシンはどこにありますか？', size: 45), contains('にあ+り+ま+す'));
  });

  test('a title in Japanese ends its lines between two phrases', () {
    for (final (text, phrases) in [
      ('エージェントが使えるもの', ['エージェントが', '使えるもの']),
      ('お使いのサーバーに接続', ['お使いの', 'サーバーに', '接続']),
      ('もう一度お試しください', ['もう', '一度', 'お試しください']),
      ('権限を確認', ['権限を', '確認']),
    ]) {
      final pieces = withWholeWords(text)
          .replaceAllMapped(RegExp('(?<=[^\u200D])(?=[^\u200D])'), (_) => '|')
          .replaceAll('\u200D', '');
      expect(pieces.split('|'), phrases);
    }
    // No piece is wider than a line in large letters.
    expect(shown('確認できませんでした', size: 40), startsWith('確+認で'));
  });

  testWidgets('a line in Korean ends between two words', (tester) async {
    await tester.runAsync(loadFcScripts);
    final texts = {
      'a text': const NaturalText(_korean),
      'a part of a text': Builder(
        builder: (context) => Text.rich(
          wholeWordsIn(context, DefaultTextStyle.of(context).style, _korean),
        ),
      ),
    };
    for (final MapEntry(key: name, value: text) in texts.entries) {
      var broken = 0;
      for (var width = 120.0; width < 420; width += 7) {
        await tester.pumpFc(
          Center(
            key: ValueKey((name, width)),
            child: SizedBox(width: width, child: text),
          ),
        );
        final breaks = _breaks(tester);
        if (breaks.isNotEmpty) broken++;
        for (final (before, after) in breaks) {
          expect(before, endsWith(' '), reason: '$name: $before|$after');
        }
      }
      expect(broken, greaterThan(15), reason: name);
    }
  });

  testWidgets('no line begins with the dot between two facts', (tester) async {
    const facts = 'One account for hundreds of models · Free to try · No card';
    var ends = 0;
    for (var width = 120.0; width < 420; width += 7) {
      await tester.pumpFc(
        Center(
          key: ValueKey(width),
          child: SizedBox(width: width, child: const NaturalText(facts)),
        ),
      );
      expect(find.text(facts), findsOneWidget);
      for (final (before, after) in _breaks(tester)) {
        expect(after.trimLeft(), isNot(startsWith('·')), reason: '$width');
        if (before.endsWith('· ')) ends++;
      }
    }
    expect(ends, greaterThan(5));
  });

  testWidgets('the last line of Japanese is more than a syllable', (
    tester,
  ) async {
    await tester.runAsync(loadFcScripts);
    var broken = 0;
    for (var width = 120.0; width < 420; width += 7) {
      await tester.pumpFc(
        Center(
          key: ValueKey(width),
          child: SizedBox(width: width, child: const NaturalText(_japanese)),
        ),
      );
      final breaks = _breaks(tester);
      if (breaks.isEmpty) continue;
      broken++;
      final last = breaks.last.$2.replaceAll('\u200D', '');
      expect(last.length, greaterThanOrEqualTo(4), reason: '$width');
    }
    expect(broken, greaterThan(15));
  });

  testWidgets('who listens or copies gets the text as it was written', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpFc(const Center(child: WholeWords(_korean)));
    expect(find.bySemanticsLabel(_korean), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpFc(
      Center(
        child: SelectionContainer(
          delegate: _NoSelection(),
          child: const WholeWords(_korean),
        ),
      ),
    );
    expect(find.text(_korean), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a text that was cut in the middle of an emoji is drawn', (
    tester,
  ) async {
    for (final direction in TextDirection.values) {
      await tester.pumpFc(
        Directionality(
          textDirection: direction,
          child: Column(
            children: [
              const WholeWords('Trip \uD83D'),
              const NaturalText('Garden \uDE00'),
              Builder(
                builder: (context) => Text.rich(
                  wholeWordsIn(context, const TextStyle(), 'Bike \uD83D'),
                ),
              ),
            ],
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Trip \uFFFD'), findsOneWidget);
      expect(find.text('Garden \uFFFD'), findsOneWidget);
    }
  });

  testWidgets('a text is found by the words it was given', (tester) async {
    for (final text in [_korean, _japanese]) {
      await tester.pumpFc(Center(key: ValueKey(text), child: WholeWords(text)));
      expect(find.text(text), findsOneWidget);
    }
  });

  testWidgets('the joiners take no room', (tester) async {
    await tester.runAsync(loadFcScripts);
    const style = TextStyle(fontSize: 17, letterSpacing: -0.43);
    Future<double> width(Widget text) async {
      await tester.pumpFc(
        Center(
          key: UniqueKey(),
          child: SizedBox(width: 4000, child: Row(children: [text])),
        ),
      );
      return tester
          .renderObject<RenderParagraph>(find.byType(RichText))
          .getMaxIntrinsicWidth(double.infinity);
    }

    for (final text in ['에이전트가', _korean, _japanese]) {
      expect(withWholeWords(text), isNot(text));
      expect(
        await width(WholeWords(text, style: style)),
        closeTo(await width(Text(text, style: style)), 0.5),
      );
    }
  });

  testWidgets('nothing of the last letter is cut off', (tester) async {
    // Letters that stand close show what the joiners do to the end of a line.
    const style = TextStyle(
      fontSize: 20,
      letterSpacing: -3,
      color: Color(0xFF000000),
    );
    Future<int> ink(Widget text) async {
      await tester.pumpFc(
        Center(
          child: RepaintBoundary(key: const ValueKey('ink'), child: text),
        ),
      );
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('ink')),
      );
      return (await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        final pixels = data!.buffer.asUint8List();
        var count = 0;
        for (var at = 3; at < pixels.length; at += 4) {
          if (pixels[at] > 128) count++;
        }
        return count;
      }))!;
    }

    const text = '에이전트에게';
    final whole = await ink(const Text(text, style: style));
    expect(
      await ink(const WholeWords(text, style: style)),
      closeTo(whole, whole / 50),
    );
  });
}

final class _NoSelection extends StaticSelectionContainerDelegate {}
