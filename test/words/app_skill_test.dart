import 'dart:convert';
import 'dart:io';

import 'package:fc_runtime/src/services/skills/bundled/app_skill.dart';
import 'package:fc_runtime/src/tools/agent/in_the_app.dart';
import 'package:flutter_test/flutter_test.dart';

/// The skill with which agents explain the app. A name that the app does not
/// show sends people to a page that is not there.
void main() {
  Set<String> namesIn(String text) => {
    for (final match in RegExp(r'\*\*(.+?)\*\*').allMatches(text))
      match[1]!.replaceAll('\n', ' '),
  };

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
    final named = namesIn(table);
    // Those with a full stop begin a paragraph.
    final names = named.where((name) => !name.endsWith('.'));
    expect(names, containsAll(['Messengers', 'When it asks', 'Help']));
    expect({...names}.difference(shown), isEmpty);
  });

  test('has every page to which the search for services sends people', () {
    final named = {
      for (final ours in InTheApp.values) ...namesIn(ours.isMissing),
      ...namesIn(InTheApp.whatItMayUse),
    };
    expect(named, containsAll(['Email', 'Messengers']));
    expect(named.difference(namesIn(appSkill)), isEmpty);
  });

  test('takes a wish about the replies for no setting', () {
    expect(
      appSkill.replaceAll(RegExp(r'\s+'), ' '),
      contains(
        'What to call the user and the language and style of your replies are '
        'not settings: just do it. The language of the app is one.',
      ),
    );
  });
}
