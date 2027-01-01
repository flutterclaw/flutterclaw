import 'dart:convert';
import 'dart:io';

import 'package:fc_runtime/src/services/skills/bundled/app_skill.dart';
import 'package:flutter_test/flutter_test.dart';

/// The skill with which agents explain the app. A name that the app does not
/// show sends people to a page that is not there.
void main() {
  /// Pages that are being added. Their words may not be there yet.
  const coming = {'Connectors'};

  test('names only what stands in the app', () {
    final shown = {
      for (final file in Directory('lib/words/parts').listSync())
        if (file is File && file.path.endsWith('.arb'))
          for (final MapEntry(:key, :value) in (jsonDecode(
            file.readAsStringSync(),
          ) as Map<String, Object?>).entries)
            if (!key.startsWith('@')) value,
    };
    final table = appSkill.substring(appSkill.indexOf('## Rules'));
    final named = {
      for (final match in RegExp(r'\*\*(.+?)\*\*').allMatches(table))
        match[1]!.replaceAll('\n', ' '),
    };
    // Those with a full stop begin a paragraph.
    final names = named.where((name) => !name.endsWith('.'));
    expect(names, containsAll(['Messengers', 'When it asks', 'Help']));
    expect({...names}.difference({...shown, ...coming}), isEmpty);
  });
}
