import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support/moved_phone.dart';

/// Accounts and servers of version 1 that did not work any more with 2.0.0 work
/// again with the first start of this version.
void main() {
  late MovedPhone phone;
  setUp(() => phone = MovedPhone('accounts'));

  List<Object?> modelsOfChats() => [
    for (final row in phone.inHome('SELECT model FROM sessions ORDER BY id'))
      row['model'],
  ];

  for (final kind in ['accounts', 'keys', 'picked']) {
    test('a home with $kind is as if this version had moved it in', () async {
      phone = MovedPhone(kind);
      await phone.moveRest();
      final now = await phone.contents();
      final asNew = await phone.movedInByThisVersion();
      expect(asNew.settings.remove('energy'), {'mode': 'always'});
      expect(now.settings, asNew.settings);
      expect(now.agents, asNew.agents);
      expect(now.models, asNew.models);
      expect(now.secrets, asNew.secrets);

      final (told, wouldBe) = (phone.report.whole, phone.reportAsNew);
      expect(told.counts.toJson(), wouldBe.counts.toJson());
      expect(
        told.notices.map((notice) => '$notice'),
        unorderedEquals(wouldBe.notices.map((notice) => '$notice')),
      );
    });
  }

  test('whatever 2.0.0 turned off answers again', () async {
    expect(modelsOfChats(), [
      null,
      'bedrock-runtime-eu-west-1-amazonaws-com/eu.example.claude-1',
      null,
      '8-8-8-8/rented-1',
    ]);
    await phone.moveRest();
    expect(modelsOfChats(), [
      null,
      'bedrock/eu.example.claude-1',
      'openai/plain-1',
      '8-8-8-8/rented-1',
    ]);
    final (:node, channels: _) = await phone.start();
    final runtime = node.runtime;

    final accounts = {for (final it in runtime.models.providers) it.id: it};
    for (final id in ['8-8-8-8', 'nas-fritz-box', 'b-example-com']) {
      expect(accounts[id]!.isConfigured, isTrue, reason: id);
    }
    expect(accounts, isNot(contains('custom')));
    expect(
      phone.host.secrets.values['provider.openai'],
      contains('plain-key-0002'),
    );
    expect('${runtime.models.defaultModel}', '8-8-8-8/rented-1');
    expect(
      {
        for (final it in runtime.agents.all)
          it.name: '${runtime.models.modelOf(it)}',
      },
      {
        'Luna': '8-8-8-8/rented-1',
        'Chef': 'bedrock/eu.example.claude-1',
        'Nora': 'groq/fast-1',
        'Otto': 'openai/plain-1',
      },
    );

    final services = {for (final it in runtime.mcp.servers) it.name: it};
    expect(
      {for (final it in services.values) it.name: it.isEnabled},
      {
        'rented': true,
        'open': true,
        'router': true,
        // It was off in version 1 as well.
        'resting': false,
        'asleep': false,
        for (final name in const [
          'fine',
          'search',
          'typed',
          'signed',
          'smith',
          'pathway',
          'long',
          'loud',
          'hosted',
          'odd',
        ])
          name: true,
      },
    );
    expect(services['rented']!.headers, {'x-team'});
    expect(services['rented']!.hasCredential, isTrue);
    expect(services['router']!.hasCredential, isTrue);
    expect(services['typed']!.hasCredential, isTrue);
    expect(services['signed']!.headers, {'authorization'});

    final later = phone.report.later!;
    expect(later.counts.toJson()..removeWhere((_, count) => count == 0), {
      'providers': 4,
      'mcp_servers': 11,
    });
    expect(
      later.notices.map((notice) => '$notice'),
      unorderedEquals([
        'MigrationNotice(addressNotEncrypted, {kind: provider, name: 8-8-8-8})',
        'MigrationNotice(addressNotEncrypted, {kind: mcp, name: rented})',
        'MigrationNotice(addressNotEncrypted, {kind: mcp, name: open})',
        'MigrationNotice(addressNotEncrypted, {kind: mcp, name: loud})',
      ]),
    );
    expect(
      phone.report.whole.notices.map((it) => it.kind),
      isNot(contains(MigrationNoticeKind.modelUnknown)),
    );
  });

  test('what the user has turned off or removed stays so', () async {
    phone.changeOld({'mcp_servers': null});
    phone.change({
      'mcp_servers': null,
      'model': {'default': 'groq/other-1'},
      'providers': {
        '8-8-8-8': null,
        'custom': null,
        // These two worked, so nobody but the user turned them off.
        'groq': {'enabled': false},
        'a-example-com': {'enabled': false},
      },
    });
    phone.changeAgent('chef', {'model': 'groq/other-1'});
    final before = phone.settings;
    await phone.moveRest();

    expect(changesIn(before, phone.settings), {
      'providers.nas-fritz-box.enabled': true,
      // Nothing was in this region but a mistake.
      'providers.bedrock-runtime-eu-west-1-amazonaws-com': null,
    });
    expect(phone.settingsOf('chef')['model'], 'groq/other-1');
    expect(phone.settingsOf('otto')['model'], isNull);
    expect(phone.host.secrets.values, isNot(contains('provider.openai')));
    // The one at home, and the one that has the key of its account now.
    expect(phone.report.later!.counts.providers, 2);
  });
}
