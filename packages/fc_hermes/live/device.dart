import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import 'support/bash_shell.dart';
import 'support/lab.dart';

/// An agent that uses this device, through the plugin for phone data and
/// through the shell bridge, against a real gateway.
///
/// Run with `dart run live/device.dart [scenario ...]`.
Future<void> main(List<String> arguments) => runScenarios(arguments, {
  'phone-data': _phoneData,
  'shell': _shell,
  'shell-background': _shellBackground,
  'shell-ask': _shellAsk,
  'shell-cancel': _shellCancel,
  'shell-off': _shellOff,
});

final class _Phone implements DeviceCapabilities {
  final List<DeviceOperation> executed = [];

  @override
  Future<DeviceData> execute(
    DeviceOperation operation,
    DeviceSharing sharing,
    CancelToken cancel, {
    required Future<void> Function() begin,
  }) async {
    executed.add(operation);
    return switch (operation) {
      ReadEvents(:final start) => CalendarEventsData([
        CalendarEventItem(
          id: 'e1',
          title: 'Dentist',
          start: start.add(const Duration(hours: 10)),
          end: start.add(const Duration(hours: 11)),
          calendarId: sharing.calendars.first.id,
        ),
      ]),
      ReadLocation() => LocationData(
        latitude: 1.5,
        longitude: 2.5,
        accuracyMetres: 12,
        measuredAt: DateTime.now(),
      ),
      CreateReminder(:final title, :final due) => ReminderData(
        ReminderItem(id: 'r1', title: title, due: due),
      ),
      StartTimer() => const CreatedData('t1'),
      SearchContacts() => throw const CapabilityUnavailable(
        'Contacts permission is off on this phone',
      ),
      _ => throw CapabilityFailed('Not part of this test: ${operation.name}'),
    };
  }
}

Future<void> _phoneData() async {
  final remote = Lab.open();
  final phone = _Phone();
  final client = remote.api.client;
  final setup = await DeviceRequestsApi.setup(client);
  expect(setup?.isSupported ?? false, 'The plugin is missing: $setup');
  final access = DeviceAccessClient(
    api: DeviceRequestsApi(
      client,
      deviceId: 'fc-live-phone',
      deviceToken: randomToken(),
    ),
    capabilities: phone,
    journal: MemoryDeviceJournal(),
  );
  remote.connection.start();
  await remote.connection.whenConnected();
  access.watch(remote.connection);
  try {
    await access.share(
      'default',
      const DeviceSharing(
        deviceName: 'Test phone',
        grants: {...DeviceGrant.values},
        calendars: [
          SharedCalendar(id: 'c1', title: 'Personal', isWritable: true),
        ],
        readableHealth: {HealthMetric.steps},
        contactFields: {ContactField.phone},
      ),
    );
    final chat = await _chatWithPhone(remote);
    Future<String> use(String tool, String arguments) async {
      final from = chat.log.length;
      await chat.say('[[json:$tool $arguments]]');
      final done = await chat.next<ToolCompleteEvent>(
        from: from,
        where: (event) => event.name == tool,
      );
      await chat.next<MessageCompleteEvent>(from: from);
      return '${done.result}${done.resultText}';
    }

    final watch = Stopwatch()..start();
    final location = await use('mobile_location', '{}');
    expect(location.contains('1.5'), 'Location: $location');
    stdout.writeln('      location after ${watch.elapsedMilliseconds} ms');
    final events = await use(
      'mobile_calendar_events',
      '{"start":"2026-12-27T00:00:00Z","end":"2026-12-28T00:00:00Z"}',
    );
    expect(events.contains('Dentist'), 'Events: $events');
    final reminder = await use(
      'mobile_reminder_create',
      '{"title":"Buy milk","due_date":"2027-01-02","priority":"high",'
          '"idempotency_key":"${newUuid()}"}',
    );
    expect(reminder.contains('2027-01-02'), 'Reminder: $reminder');
    final contacts = await use('mobile_contacts_search', '{"query":"ana"}');
    expect(contacts.contains('Contacts permission is off'), contacts);
    expect(phone.executed.length == 4, 'Executed ${phone.executed}');
    await chat.end();
    await access.withdraw('default');
    expect(await access.claimNow() == 0, 'Still something to do');
  } finally {
    await access.close();
    await remote.close();
  }
}

/// A chat whose agent has the tools of the phone. The server looks for them
/// only now and then, so a chat right after sharing can be without.
Future<Chat> _chatWithPhone(HermesRemote remote) async {
  final watch = Stopwatch()..start();
  while (true) {
    final chat = await Chat.start(remote);
    await chat.say('[[json:mobile_devices {}]]');
    await chat.next<MessageCompleteEvent>();
    if (chat.events<ToolCompleteEvent>().isNotEmpty) {
      stdout.writeln('      tools after ${watch.elapsed.inSeconds} s');
      return chat;
    }
    await chat.end();
    expect(watch.elapsed.inSeconds < 60, 'The agent never got the tools');
    await Future<void>.delayed(const Duration(seconds: 5));
  }
}

const _facts = DeviceFacts(
  osVersion: 'Alpine Linux v3.21 on Android 16',
  arch: 'arm64',
  hostname: 'test-phone',
  shell: 'bash',
  isShellAvailable: true,
  home: '/home/user/lab/hermes/device',
  workingDirectory: '/home/user/lab/hermes/device',
  hardware: DeviceHardware(cpu: 'Test', cores: 8, memoryGb: 8),
);

Future<void> _withShell(
  DeviceAccess access,
  AskDeviceConsent ask,
  Future<void> Function(Chat chat, DeviceBridge bridge, BashShell shell) body,
) async {
  final home = Directory('${Lab.folder}/device')..createSync(recursive: true);
  final shell = BashShell(home.path);
  final bridge = DeviceBridge(
    shell: shell,
    askConsent: ask,
    facts: _facts,
    settings: DeviceBridgeSettings(
      deviceId: 'fc-live-phone-1',
      connectionId: 'live',
      agents: {'default': access},
    ),
  );
  final remote = Lab.open(device: bridge);
  remote.connection.start();
  await remote.connection.whenConnected();
  await Future<void>.delayed(const Duration(milliseconds: 300));
  expect(bridge.isOffered, 'The device was not accepted');
  try {
    final chat = await Chat.start(remote);
    await body(chat, bridge, shell);
    await chat.end();
  } finally {
    await remote.close();
    await bridge.close();
    await shell.stopBackground();
  }
}

/// Lets the scripted model call a tool on the device.
String _order(String what) {
  final notes = '${Lab.folder}/device/notes.txt';
  final (tool, arguments) = switch (what) {
    'write' => (
      'write_file',
      {'path': notes, 'content': 'line one\nline two\nline three\n'},
    ),
    'read' => ('read_file', {'path': notes}),
    'patch' => (
      'patch',
      {
        'mode': 'replace',
        'path': notes,
        'old_string': 'line two',
        'new_string': 'line 2 (patched)',
      },
    ),
    'search' => (
      'search_files',
      {'pattern': 'patched|three', 'path': '${Lab.folder}/device'},
    ),
    'find' => (
      'search_files',
      {'pattern': '*.txt', 'target': 'files', 'path': '${Lab.folder}/device'},
    ),
    'long' => (
      'terminal',
      {'command': 'for i in 1 2 3 4 5 6 7 8; do echo tick; sleep 2; done'},
    ),
    _ => ('terminal', {'command': 'echo device-says-hi; pwd; uname -s'}),
  };
  return '[[json:$tool ${jsonEncode({...arguments, 'device': 'user'})}]]';
}

Future<String> _useDevice(Chat chat, String what) async {
  final from = chat.log.length;
  await chat.say('${_order(what)} on my device');
  await chat.next<MessageCompleteEvent>(from: from);
  return [
    for (final tool in chat.events<ToolCompleteEvent>(from))
      '${tool.result}${tool.resultText}',
  ].join('\n');
}

Future<DeviceConsent> _never(DeviceConsentRequest request, CancelToken token) =>
    throw StateError('Nobody should be asked');

Future<void> _shell() =>
    _withShell(DeviceAccess.allow, _never, (chat, bridge, shell) async {
      final hello = await _useDevice(chat, 'terminal');
      expect(hello.contains('device-says-hi'), 'Terminal: $hello');
      for (final (what, expected) in [
        ('write', 'bytes'),
        ('read', 'line two'),
        ('patch', 'line 2 (patched)'),
        ('search', 'line 2 (patched)'),
        ('find', 'notes.txt'),
      ]) {
        final result = await _useDevice(chat, what);
        expect(result.contains(expected), '$what: $result');
      }
      expect(bridge.liveGrants.single.isOnce == false, 'Not one chat grant');
      stdout.writeln('      ${shell.started.length} scripts');
    });

/// A job that is left behind goes on after its command has been answered.
Future<void> _shellBackground() => _withShell(DeviceAccess.allow, _never, (
  chat,
  bridge,
  shell,
) async {
  final file = File('${shell.home}/late.txt');
  if (file.existsSync()) file.deleteSync();
  File('${shell.home}/leave.sh').writeAsStringSync(
    '(set -e; sleep 2; echo one; echo two; echo done > ${file.path}) & echo left',
  );
  await chat.say(
    '[[json:terminal {"device": "user", '
    '"command": "bash ${shell.home}/leave.sh"}]]',
  );
  await chat.next<MessageCompleteEvent>();
  expect(!file.existsSync(), 'The answer waited for the job');
  await Future<void>.delayed(const Duration(seconds: 3));
  expect(file.existsSync(), 'The job died');
});

Future<void> _shellAsk() async {
  final asked = <DeviceConsentRequest>[];
  var answer = DeviceConsent.once;
  await _withShell(
    DeviceAccess.ask,
    (request, _) async {
      asked.add(request);
      return answer;
    },
    (chat, bridge, shell) async {
      final once = await _useDevice(chat, 'terminal');
      expect(once.contains('device-says-hi'), 'Allowed once: $once');
      expect(bridge.liveGrants.isEmpty, 'The grant was not released');
      answer = DeviceConsent.refused;
      final ran = shell.started.length;
      final refused = await _useDevice(chat, 'terminal');
      expect(refused.contains('declined'), 'Refused: $refused');
      expect(shell.started.length == ran, 'It ran without consent');
      expect(asked.length == 2, 'Asked ${asked.length} times');
      expect(asked.first.detail!.contains('device-says-hi'), 'No detail');
    },
  );
}

Future<void> _shellCancel() =>
    _withShell(DeviceAccess.allow, _never, (chat, bridge, shell) async {
      await chat.say(_order('long'));
      while (!bridge.running.any((run) => run.command.contains('tick'))) {
        await bridge.changes.first.timeout(const Duration(seconds: 20));
      }
      await chat.remote.gateway.sessions.interrupt(chat.id);
      await chat.next<MessageCompleteEvent>();
      final watch = Stopwatch()..start();
      while (bridge.running.isNotEmpty) {
        await bridge.changes.first.timeout(const Duration(seconds: 10));
      }
      stdout.writeln('      ended after ${watch.elapsedMilliseconds} ms');
    });

Future<void> _shellOff() =>
    _withShell(DeviceAccess.allow, _never, (chat, bridge, shell) async {
      await _useDevice(chat, 'terminal');
      bridge.update(
        settings: const DeviceBridgeSettings(
          deviceId: 'fc-live-phone-1',
          connectionId: 'live',
        ),
      );
      final ran = shell.started.length;
      final result = await _useDevice(chat, 'terminal');
      expect(shell.started.length == ran, 'It ran although it is off');
      expect(!result.contains('Linux'), 'Result: $result');
    });
