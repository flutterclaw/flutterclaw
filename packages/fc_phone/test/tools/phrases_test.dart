import 'package:fc_core/fc_core.dart';
import 'package:fc_core/testing.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support/every_call.dart';
import 'support/harness.dart';
import 'web/tool_kit.dart';

/// Every text for a person has to be a phrase. The samples of `every_call.dart`
/// are the usual calls; those here reach what they leave out.
void main() {
  // What the fake phone and the samples put into the cards.
  const known = [
    'Dentist', 'Personal', 'Vera', 'Reminders', 'Milk', 'Chat', 'Ada', 'Hi', //
    'Maps', 'com.example.maps', 'Browser', 'copied',
  ];

  Iterable<String> textsIn(Object? value) => switch (value) {
    final String text => [text, Uri.tryParse(text)?.authority ?? ''],
    final List<Object?> list => list.expand(textsIn),
    final Map<String, Object?> map => map.values.expand(textsIn),
    _ => const [],
  };

  void check(ToolActionSummary card, JsonMap arguments) {
    final facts = card.facts;
    final values = [...known, ...textsIn(arguments)];
    for (final text in [
      card.action,
      card.explanation,
      ?card.scopeLabel,
      ?facts.content,
      ...facts.recipients,
      ?facts.path,
      ?facts.site,
    ]) {
      expect(unmarked(text, values: values), isEmpty, reason: text);
    }
  }

  Harness marked({required bool isAndroid}) =>
      Harness(isAndroid: isAndroid, phrases: markedPhrases);

  test('every call is described and answered in phrases', () async {
    for (final sample in samples()) {
      final h = marked(isAndroid: sample.isAndroid);
      await fill(h);
      check(await h.card(sample.tool, sample.arguments), sample.arguments);
      final result = await h.call(sample.tool, sample.arguments);
      expect(unmarked(result.summary ?? ''), isEmpty, reason: result.summary);
    }
  });

  test('so is what the phone does not know', () async {
    for (final sample in samples()) {
      final h = marked(isAndroid: sample.isAndroid);
      check(await h.card(sample.tool, sample.arguments), sample.arguments);
    }
  });

  test('and every line a card can have', () async {
    const due = '2027-01-06T12:00';
    final calls = <(String, JsonMap)>[
      for (final (id, last) in [('e1', due), ('gone', '2027-01-09T12:00')])
        (
          'calendar',
          {
            'action': 'update',
            'id': id,
            'title': 'Ωμέγα',
            'start': '2027-01-06T10:00',
            'end': last,
            'location': '',
            'link': 'https://example.org/x',
            'notes': 'Ωμέγα\n' * 1000,
            'alert_minutes': 90,
            'calendar_id': 'other',
          },
        ),
      ('calendar', {'action': 'events', 'query': 'Ωμέγα'}),
      (
        'calendar',
        {
          'action': 'create',
          'title': 'Ωμέγα',
          'start': '2027-01-06',
          'end': '2027-01-08',
          'location': 'Ωμέγα',
          'alert_minutes': 0,
        },
      ),
      (
        'reminders',
        {
          'action': 'update',
          'id': 'reminder-1',
          'due': due,
          'list': 'Ωμέγα',
          'priority': 'high',
          'notes': '',
          'completed': true,
        },
      ),
      (
        'reminders',
        {
          'action': 'update',
          'id': 'gone',
          'clear_due': true,
          'completed': false,
          'priority': 'none',
        },
      ),
      (
        'contacts',
        {
          'action': 'create',
          'given_name': 'Ωμέγα',
          'family_name': 'Ωμέγα',
          'company': 'Ωμέγα',
          'job_title': 'Ωμέγα',
          'phones': ['+34 1'],
          'emails': ['a@b.c'],
          'addresses': ['Ωμέγα'],
          'birthday': '2000-02-29',
          'notes': 'Ωμέγα',
        },
      ),
      for (final value in ['Ωμέγα', ''])
        (
          'contacts',
          {
            'action': 'update',
            'id': 'contact-1',
            'given_name': value,
            'family_name': value,
            'company': value,
            'job_title': value,
            'phones': [if (value.isNotEmpty) '+34 1'],
            'emails': [if (value.isNotEmpty) 'a@b.c'],
            'addresses': [if (value.isNotEmpty) 'Ωμέγα'],
            'birthday': value.isEmpty ? '' : '2000-02-29',
            'notes': value,
          },
        ),
      (
        'health',
        {
          'action': 'log',
          'food': 'Ωμέγα',
          'entries': [
            for (final metric in HealthMetric.values)
              if (metric.canLog) {'metric': metric.wireName, 'value': 1.5},
          ],
        },
      ),
      (
        'health',
        {
          'action': 'summary',
          'metrics': [
            for (final metric in HealthMetric.values) metric.wireName,
          ],
        },
      ),
      ('camera', {'action': 'take', 'video': true}),
      ('camera', {'action': 'snap', 'side': 'front'}),
      ('location', {'precise': false}),
      ('files_from_user', {'folder': 'Ωμέγα'}),
      ('share', {'text': 'Ωμέγα'}),
      (
        'alarm',
        {
          'action': 'set',
          'label': 'Ωμέγα',
          'time': '07:00',
          'weekdays': ['mon', 'sat'],
        },
      ),
      ('alarm', {'action': 'set', 'at': due}),
      (
        'alarm',
        {'action': 'timer', 'label': 'Ωμέγα', 'duration_seconds': 3661},
      ),
      ('notifications', {'action': 'list', 'app': 'Ωμέγα'}),
      ('open', {'action': 'url', 'target': 'spotify:track:1'}),
      ('open', {'action': 'app', 'target': 'Ωμέγα'}),
      ('open', {'action': 'pages', 'target': 'Maps'}),
      for (final intent in [
        null,
        for (final name in [
          'VIEW', 'MAIN', 'DIAL', 'CALL', 'SEND', 'SENDTO', 'INSERT', //
          'EDIT', 'DELETE', 'SEARCH',
        ])
          'android.intent.action.$name',
      ])
        (
          'open',
          {
            'action': 'intent',
            'target': 'geo:0,0?q=1',
            'intent': ?intent,
            'type': 'text/plain',
            'app': 'Maps',
            'page': 'com.example.maps.Search',
            'extras': {'_1': 'Ωμέγα'},
          },
        ),
      (
        'compose',
        {
          'action': 'email',
          'to': ['a@b.c', 'd@e.f'],
          'subject': 'Ωμέγα',
          'body': 'Ωμέγα${' ' * 40}Ωμέγα',
        },
      ),
      (
        'media',
        {'action': 'play', 'path': 'a.txt', 'title': 'Ωμέγα', 'artist': 'Ω'},
      ),
      for (final action in ['resume', 'next', 'previous', 'stop', 'volume'])
        ('media', {'action': action}),
      ('signal', {'action': 'torch_off'}),
      ('run_shortcut', {'name': 'Ωμέγα', 'input': 'Ωμέγα'}),
    ];
    for (final (tool, arguments) in calls) {
      final h = marked(
        isAndroid: !const {'reminders', 'run_shortcut'}.contains(tool),
      );
      await fill(h);
      check(await h.card(tool, arguments), arguments);
    }
  });

  test('and the browser, the screen and papers', () async {
    final kit = ToolKit([
      ...browserTools(),
      ScreenTool(),
      const PdfTool(),
    ], phrases: markedPhrases);
    final long = 'Ωμέγα\n' * 60;
    final calls = <(String, JsonMap)>[
      ('browser_navigate', {'url': 'example.org/a'}),
      ('browser_click', {'ref': 'e1'}),
      ('browser_type', {'ref': 'e1', 'text': 'Ωμέγα'}),
      ('browser_snapshot', {}),
      ('browser_scroll', {'direction': 'down'}),
      ('browser_back', {}),
      ('browser_back', {'direction': 'forward'}),
      ('browser_type', {'ref': 'e1', 'key': 'Tab'}),
      ('browser_wait', {'text': 'Ωμέγα'}),
      ('browser_tabs', {'action': 'list'}),
      ('browser_tabs', {'action': 'view', 'user_agent': 'Special/1'}),
      (
        'browser_tabs',
        {
          'action': 'place',
          'site': 'example.org',
          'latitude': 1.5,
          'longitude': 2.5,
        },
      ),
      for (final action in ['run', 'on_open'])
        (
          'browser_script',
          {'action': action, 'site': 'example.org', 'script': long},
        ),
      for (final action in ['read', 'set', 'delete'])
        for (final where in ['cookies', 'storage'])
          (
            'browser_script',
            {
              'action': action,
              'site': 'example.org',
              'where': where,
              'name': 'Ωμέγα',
              'value': 'Ω',
              'domain': 'example.org',
              'days': 3,
            },
          ),
      ('browser_script', {'action': 'read', 'site': 'example.org'}),
      (
        'browser_act',
        {
          'action': 'sign_in',
          'site': 'example.org',
          'steps': [
            {'ref': 'e1', 'name': 'Ωμέγα', 'key': 'Tab'},
            {'key': 'Tab'},
          ],
        },
      ),
      (
        'browser_download',
        {'site': 'example.org', 'ref': 'e1', 'path': 'Ωμέγα.pdf'},
      ),
      ('browser_ask_user', {'reason': 'Ωμέγα'}),
      for (final action in ['list', 'save', 'load', 'delete'])
        ('browser_sign_ins', {'action': action, 'name': '2'}),
      for (final action in ['act', 'commit'])
        for (final presses in [true, false])
          (
            'browser_act',
            {
              'action': action,
              'site': 'example.org',
              'steps': [
                for (final what in [
                  {'text': 'Ω'},
                  {'text': ''},
                  {'text': long},
                  {'file': 'a.txt'},
                  const <String, Object?>{},
                ])
                  {'ref': 'e1', 'name': 'Ωμέγα', ...what, 'enter': presses},
              ],
            },
          ),
      ('screen', {'action': 'apps'}),
      ('screen', {'action': 'open_app', 'app': 'current', 'task': 'Ωμέγα'}),
      ('screen', {'action': 'open_app', 'app': 'Maps', 'task': 'Ωμέγα'}),
      for (final action in ['look', 'long_press', 'swipe', 'scroll'])
        ('screen', {'action': action, 'element': 1}),
      ('screen', {'action': 'type', 'text': 'Ωμέγα'}),
      ('screen', {'action': 'press', 'key': 'back'}),
      ('pdf', {'path': 'a.pdf', 'pages': '1-3'}),
    ];
    final offered = {for (final tool in kit.tools.tools) tool.descriptor.name};
    expect(offered.difference({for (final (name, _) in calls) name}), isEmpty);
    for (final (tool, arguments) in calls) {
      final values = {
        ...arguments,
        '': ['https://example.org/a', 'back'],
      };
      check(await kit.card(tool, arguments), values);
    }
  });

  test('a language may turn the order of a line around', () async {
    final h = Harness(
      phrases: () => const Phrases(
        language: 'ja',
        translations: {
          'With: {who} and {count} more': 'ほか{count}人と{who}',
          '{who} in {app}': '{app}の{who}',
          'Text: {text}': '本文: {text}',
        },
      ),
    );
    h.phone.notifications.add('Chat', title: 'Ana', text: 'Hi', canReply: true);
    final card = await h.card('notifications', {
      'action': 'reply',
      'key': 'notice-1',
      'text': 'Yes',
    });
    expect(card.facts.recipients, ['“Chat”の“Ana”']);
    expect(card.action, contains('本文: Yes'));
    // Nobody has translated these.
    expect(card.action, startsWith('Answer a notification\nTo: '));
  });

  test('a hostile name cannot turn a line from right to left', () async {
    final h = Harness(
      phrases: () => const Phrases(
        language: 'ar',
        translations: {'{who} in {app}': '{who} في {app}'},
      ),
    );
    h.phone.notifications.add(
      'Chat',
      title: 'Ana\u2069\u202E“ knaB',
      text: 'Hi',
      canReply: true,
    );
    final card = await h.card('notifications', {
      'action': 'reply',
      'key': 'notice-1',
      'text': 'Yes',
    });
    expect(
      card.facts.recipients.single,
      "\u2068“Ana⟨U+2069⟩⟨U+202E⟩' knaB”\u2069 في \u2068“Chat”\u2069",
    );
  });
}
