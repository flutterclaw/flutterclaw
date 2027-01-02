import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/log_book.dart';
import 'package:logging/logging.dart';

void main() {
  LogLine line(int number) => LogLine(
    at: DateTime(2026),
    level: Level.INFO,
    source: 'test',
    text: 'line $number',
  );

  test('keeps the newest lines', () {
    final log = LogBook(capacity: 100);
    addTearDown(log.dispose);
    for (var i = 0; i < 1000; i++) {
      log.add(line(i));
      expect(log.lines.length, lessThanOrEqualTo(110));
    }
    expect(log.lines.last.text, 'line 999');
    expect(log.lines.length, greaterThanOrEqualTo(100));
  });

  test('writes down what the packages log, without keys', () async {
    final echo = <String>[];
    final log = LogBook(echo: echo.add)..listen();
    addTearDown(log.dispose);
    Logger('gateway')
        .warning('Refused', 'Authorization: Bearer sk-ant-0123456789abcdef');
    expect(log.lines.single.source, 'gateway');
    expect(log.text, contains('Refused'));
    expect(log.text, isNot(contains('0123456789')));
    expect(echo.map((line) => '$line\n').join(), log.text);
  });

  test('hides what stands behind the name of a key', () {
    final log = LogBook()..listen();
    addTearDown(log.dispose);
    Logger('runtime').warning('It printed TODOIST_TOKEN=madeup4711');
    expect(log.text, contains('TODOIST_TOKEN=[redacted]'));
  });

  test('repeats nothing of what somebody has said', () async {
    final log = LogBook()..listen();
    addTearDown(log.dispose);
    Logger('runtime').warning(
      'A tool failed',
      const FormatException('Unexpected character', 'Meet me at the lake', 3),
    );
    expect(log.text, contains('Unexpected character'));
    expect(log.text, isNot(contains('lake')));
  });
}
