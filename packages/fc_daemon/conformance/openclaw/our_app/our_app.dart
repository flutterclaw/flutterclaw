// The client and the lending of this app against the reference gateway, as
// far as they run without a phone. Started by gateway.mjs.
import 'dart:io';

import 'chat.dart';
import 'lending.dart';
import 'support.dart';

Future<void> main() async {
  final report = Report();
  final environment = Platform.environment;
  final address = environment['OPENCLAW_LAN_URL']!;
  final app = await Installation.create('Our phone');
  final other = await Installation.create('Our tablet');
  Future<void> approve(String command) =>
      openclaw(command.split(' ').skip(1).toList());

  final code = await openclaw(['qr', '--setup-code-only']);
  await report.part('sign-in with a key', () async {
    String? shown;
    await app.connect(
      address,
      key: environment['OPENCLAW_TOKEN'],
      approve: (command) {
        shown = command;
        return approve(command);
      },
    );
    check(shown != null, 'Nobody was asked.');
    return shown!.replaceAll(RegExp('[0-9a-f-]{36}'), '<id>');
  });
  await report.part(
    'sign-in with the setup code of the gateway',
    // Warnings of the program may stand around it.
    () => other.connect(
      RegExp(r'^[\w-]{80,}$', multiLine: true).firstMatch(code)![0]!,
    ),
  );
  final machine = app.fleet.machines.value.firstOrNull;
  final second = other.fleet.machines.value.firstOrNull;
  if (machine != null && second != null) {
    await checkChats(report, machine, second);
    await checkLending(report, app, machine);
    await checkRestart(report, machine);
  }
  await app.close();
  await other.close();
  exit(report.failures == 0 ? 0 : 1);
}
