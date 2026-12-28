import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// What shows data and no words, or arranges the lines itself.
const _others = {
  // One character.
  'lib/app/parts/mark.dart',
  'lib/features/agents/parts/emoji_sheet.dart',
  'lib/features/agents/skills_page.dart',
  'packages/fc_design/lib/src/controls/identity/agent_orb.dart',
  // The numbers of a clock and of a counter.
  'packages/fc_design/lib/src/chat/work/time_text.dart',
  'packages/fc_design/lib/src/controls/feedback/indicators.dart',
  // What a person says or has written. It can be very long.
  'packages/fc_design/lib/src/chat/voice/captions.dart',
  'packages/fc_design/lib/src/chat/messages/user_bubble.dart',
  // Lines of files, of logs and of programs, which people compare and select.
  'lib/features/settings/licenses_sheet.dart',
  'lib/features/settings/log_page.dart',
  'lib/features/settings/report_sheet.dart',
};

void main() {
  test('every text of the app has whole words at the ends of its lines', () {
    final plain = RegExp(r'(?<![\w.$])Text\(');
    final found = <String>[];
    for (final folder in ['lib', 'packages/fc_design/lib/src']) {
      for (final file in Directory(folder).listSync(recursive: true)) {
        if (file is! File || !file.path.endsWith('.dart')) continue;
        if (_others.contains(file.path) ||
            RegExp('/(testing|foundation|markdown|output)/')
                .hasMatch(file.path)) {
          continue;
        }
        for (final (index, line) in file.readAsLinesSync().indexed) {
          if (plain.hasMatch(line.split('//').first)) {
            found.add('${file.path}:${index + 1} needs WholeWords: $line');
          }
        }
      }
    }
    expect(found, isEmpty);
  });
}
