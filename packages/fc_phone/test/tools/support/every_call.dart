import 'package:fc_phone/fc_phone.dart';

import 'harness.dart';

/// One successful call of every operation of every tool, with what it needs
/// on the phone.
typedef Sample = ({
  String tool,
  Map<String, Object?> arguments,
  bool isAndroid,
});

/// Puts on the phone and into the workspace what the samples refer to.
Future<void> fill(Harness h) async {
  h.phone.calendars.add('Dentist', h.at(1, 5, 10), id: 'e1');
  if (!h.phone.facts.isAndroid) h.phone.reminders.add('Milk');
  h.phone.contacts.add('Vera', phones: const [Labeled('+49 30 1234567')]);
  h.phone.health.add(HealthMetric.steps, h.at(1, 3, 12), 500);
  h.phone.clipboard.content = 'copied';
  h.phone.notifications.add('Chat', title: 'Ada', text: 'Hi', canReply: true);
  h.phone.apps.pages!.declared['com.example.maps'] = const [];
  h.phone.shortcuts.made['Lights'] = (input) => 'on';
  await h.phone.clock.set(at: h.at(2, 1, 7));
  h.phone.plannedNotices.kept.add(
    PlannedNotice(id: 'n1', title: 'Tea', body: '', next: h.at(1, 5, 16)),
  );
  h.write('a.txt', 'content');
  h.phone.calls.clear();
}

List<Sample> samples() {
  Sample android(String tool, Map<String, Object?> arguments) =>
      (tool: tool, arguments: arguments, isAndroid: true);
  Sample ios(String tool, Map<String, Object?> arguments) =>
      (tool: tool, arguments: arguments, isAndroid: false);
  // The ids are those `fill` gives out.
  final reminder = {'id': 'reminder-1'};
  return [
    android('calendar', {'action': 'calendars'}),
    android('calendar', {'action': 'events'}),
    android('calendar', {
      'action': 'create',
      'title': 'Lunch',
      'start': '2027-01-06T12:00',
    }),
    android('calendar', {'action': 'update', 'id': 'e1', 'title': 'Teeth'}),
    android('calendar', {'action': 'delete', 'id': 'e1', 'title': 'Dentist'}),
    ios('reminders', {'action': 'list'}),
    ios('reminders', {
      'action': 'create',
      'title': 'Eggs',
      'list': 'reminders',
    }),
    ios('reminders', {'action': 'update', ...reminder, 'title': 'Oat milk'}),
    ios('reminders', {'action': 'complete', ...reminder}),
    ios('reminders', {'action': 'delete', ...reminder, 'title': 'Milk'}),
    android('contacts', {'action': 'search', 'query': 'vera'}),
    android('contacts', {'action': 'read', 'id': 'contact-1'}),
    android('contacts', {'action': 'create', 'given_name': 'Ada'}),
    android('contacts', {
      'action': 'update',
      'id': 'contact-1',
      'company': 'Acme',
    }),
    android('health', {'action': 'summary'}),
    android('health', {
      'action': 'log',
      'entries': [
        {'metric': 'water', 'value': 250},
      ],
    }),
    android('location', {}),
    android('activity', {}),
    android('camera', {'action': 'take'}),
    android('camera', {'action': 'snap'}),
    android('camera', {'action': 'scan'}),
    android('camera', {'action': 'read_code', 'path': 'a.txt'}),
    android('camera', {'action': 'photos', 'limit': 2}),
    android('camera', {'action': 'pick'}),
    android('files_from_user', {}),
    android('phone_status', {}),
    android('clipboard', {'action': 'read'}),
    android('clipboard', {'action': 'write', 'text': 'x'}),
    android('share', {
      'paths': ['a.txt'],
    }),
    android('open', {'action': 'url', 'target': 'https://example.org'}),
    android('open', {'action': 'app', 'target': 'maps'}),
    android('open', {'action': 'intent', 'target': 'geo:0,0?q=cafe'}),
    android('open', {'action': 'pages', 'target': 'maps'}),
    android('open', {'action': 'settings', 'target': 'wifi'}),
    android('open', {'action': 'map', 'target': 'Alexanderplatz 1'}),
    android('compose', {
      'action': 'text',
      'to': ['+49 30 1234567'],
    }),
    android('compose', {
      'action': 'email',
      'to': ['v@example.org'],
    }),
    android('compose', {
      'action': 'call',
      'to': ['030 1234567'],
    }),
    android('alarm', {'action': 'set', 'time': '07:00'}),
    android('alarm', {'action': 'timer', 'duration_seconds': 60}),
    ios('alarm', {'action': 'list'}),
    ios('alarm', {'action': 'cancel', 'id': 'alarm-4'}),
    android('notify', {'title': 'Done'}),
    android('notify', {
      'action': 'show',
      'title': 'Tea',
      'at': '2027-01-05T09:00',
    }),
    android('notify', {'action': 'list'}),
    ios('notify', {'action': 'cancel', 'id': 'n1', 'title': 'Tea'}),
    android('notifications', {'action': 'list'}),
    android('notifications', {'action': 'open', 'key': 'notice-2'}),
    android('notifications', {
      'action': 'dismiss',
      'key': 'notice-2',
      'title': 'Ada',
    }),
    android('notifications', {
      'action': 'reply',
      'key': 'notice-2',
      'title': 'Ada',
      'text': 'Yes',
    }),
    android('media', {'action': 'play', 'path': 'a.txt'}),
    android('media', {
      'action': 'play_url',
      'url': 'https://example.org/a.mp3',
    }),
    android('media', {'action': 'speak', 'text': 'Hello'}),
    android('media', {'action': 'pause'}),
    android('media', {'action': 'seek', 'seconds': 90}),
    android('media', {'action': 'volume', 'level': 30}),
    android('signal', {'action': 'torch_on'}),
    android('signal', {'action': 'vibrate'}),
    ios('run_shortcut', {'name': 'Lights'}),
  ];
}
