import 'package:fc_client/fc_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/machines/flow/remedy.dart';

void main() {
  Remedy of(TroubleKind kind, {MachineKind? on, String? suggestion}) =>
      remedyFor(Trouble(kind, suggestion: suggestion), kind: on);

  test('a program that is not running is started on the machine', () {
    expect(of(TroubleKind.refused), isA<FindAddress>());
    expect(
      of(TroubleKind.refused, on: MachineKind.hermes),
      isA<RunThere>().having((r) => r.command, '', 'hermes webapp --no-open'),
    );
    expect(
      of(TroubleKind.refused, on: MachineKind.openClaw),
      isA<RunThere>().having((r) => r.command, '', 'openclaw gateway start'),
    );
    expect(
      of(TroubleKind.machineTooOld, on: MachineKind.openClaw),
      isA<RunThere>().having((r) => r.command, '', 'openclaw update'),
    );
  });

  test('no trouble is without a remedy, whatever the machine is', () {
    for (final kind in TroubleKind.values) {
      for (final machine in [null, ...MachineKind.values]) {
        final remedy = of(kind, on: machine);
        if (remedy is RunThere) {
          expect(remedy.command, matches(RegExp('^(hermes|openclaw) ')));
        }
      }
    }
  });

  test('a likely address is offered, and without one the guide', () {
    for (final kind in [TroubleKind.wrongPort, TroubleKind.notEncrypted]) {
      expect(
        of(kind, suggestion: 'http://a:9120'),
        isA<UseInstead>().having((r) => r.address, '', 'http://a:9120'),
      );
      expect(of(kind), isA<FindAddress>());
    }
  });

  test('a command from a machine cannot bring others with it', () {
    expect(
      commandToAccept(suggested: 'openclaw nodes approve k3-91'),
      'openclaw nodes approve k3-91',
    );
    expect(
      commandToAccept(requestId: 'k3-91'),
      'openclaw devices approve k3-91',
    );
    for (final evil in [
      'x; rm -rf ~',
      r'$(curl evil)',
      'a\nb',
      '--all && reboot',
      '',
    ]) {
      expect(
        commandToAccept(
          suggested: 'openclaw nodes approve $evil',
          requestId: evil,
        ),
        'openclaw devices list',
        reason: evil,
      );
    }
    expect(commandToAccept(suggested: 'rm -rf x'), 'openclaw devices list');
  });
}
