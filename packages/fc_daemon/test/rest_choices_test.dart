import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show ModelRef;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support/moved_phone.dart';

/// Whatever somebody has decided with 2.0.0 is left alone, piece by piece.
void main() {
  /// The rules for tools after somebody has added [own] to those of 2.0.0.
  Future<JsonMap> rulesWith(JsonMap own) async {
    final phone = MovedPhone('moved')
      ..change({
        'approvals': {'tools': own},
      });
    await phone.moveRest();
    return phone.settings.object('approvals')!.object('tools')!;
  }

  test('a rule of the user keeps those of 2.0.0 for the same tool', () async {
    final rules = await rulesWith({'camera(action=scan)': 'allow'});
    expect(rules, containsPair('*camera*', 'deny'));
    expect(rules, isNot(contains('camera(video=true)')));
    expect(rules, containsPair('notify', 'deny'), reason: 'another tool');

    expect(await rulesWith({'*': 'ask'}), containsPair('*camera*', 'deny'));
    expect(
      await rulesWith({'*camera*': null}),
      isNot(contains('camera(video=true)')),
      reason: 'they may be used again',
    );
  });

  test('results go to the only chat there is, as in version 1', () async {
    Future<String> morningWith(JsonMap telegram) async {
      const others = {'discord': null, 'slack': null};
      final phone = MovedPhone('moved')
        ..changeOld({'channels': others})
        ..change({
          'channels': {...others, 'telegram': telegram},
        });
      await phone.moveRest();
      return (await phone.contents()).routines['morning']!;
    }

    expect(await morningWith({}), endsWith('| telegram'));
    expect(
      await morningWith({
        'allow_from': ['100', '200'],
      }),
      endsWith('| telegram'),
      reason: 'whoever came later has a chat of their own',
    );
    expect(
      await morningWith({
        'allow_from': ['200'],
      }),
      endsWith('| null'),
      reason: 'they may not write any more',
    );
    expect(await morningWith({'enabled': false}), endsWith('| null'));
  });

  test('a gateway that was turned off does not open to the network', () async {
    final phone = MovedPhone('moved')
      ..change({
        'gateway': {'enabled': false},
      });
    await phone.moveRest();
    expect(phone.settings['gateway'], {
      'enabled': false,
      'openclaw_port': 18800,
      'peer_api': false,
    });
  });

  test('a short key that 2.0.0 did not take is there again', () async {
    final phone = MovedPhone('moved')
      ..changeOld({
        'gateway': {'token': '1234'},
      });
    await phone.moveRest();
    expect(phone.host.secrets.values['gateway_version1_token'], '1234');
    const kind = MigrationNoticeKind.gatewayKeyIsShort;
    expect(phone.report.whole.notices.map((it) => it.kind), contains(kind));

    // A long one it had taken, and the user may have deleted it since then.
    final other = MovedPhone('moved');
    await other.moveRest();
    final names = other.host.secrets.values.keys;
    expect(names, isNot(contains('gateway_version1_token')));
  });

  test('a messenger does not open to strangers without a word', () async {
    const everybody = {
      'channels': {
        'telegram': {'dm_policy': 'open'},
      },
    };
    final phone = MovedPhone('moved')..changeOld(everybody);
    JsonMap telegram(JsonMap settings) =>
        settings.object('channels')!.object('telegram')!;
    final before = telegram(phone.settings);
    await phone.moveRest();
    expect(changesIn(before, telegram(phone.settings)).keys, ['groups']);
    // It would be so with a move of this version.
    final asNew = await phone.movedInByThisVersion();
    expect(telegram(asNew.settings)['dm_policy'], 'open');
  });

  test('nobody comes back into a group with the others', () async {
    final phone = MovedPhone('moved')
      ..change({
        'channels': {
          'slack': {
            'allow_from': ['U2', 'U3'],
          },
        },
      });
    await phone.moveRest();
    JsonMap slack() => phone.settings.object('channels')!.object('slack')!;
    expect(slack().object('groups')!['C1'], {
      'enabled': true,
      'require_mention': false,
      'allow_from': ['U2'],
    });

    // Without anybody on the list, everybody could write.
    final other = MovedPhone('moved')
      ..change({
        'channels': {
          'slack': {
            'allow_from': ['U3'],
          },
        },
      });
    await other.moveRest();
    expect(
      other.settings.object('channels')!.object('slack'),
      isNot(contains('groups')),
    );
  });

  test('a service that was turned on or moved is as they left it', () async {
    final phone = MovedPhone('moved')
      ..change({
        'mcp_servers': {
          'odd': {'url': 'https://new.example.com/sse', 'enabled': true},
          'open': null,
          'files': {'url': 'https://files.example.com/mcp'},
        },
      });
    final before = phone.settings['mcp_servers'];
    await phone.moveRest();
    expect(phone.settings['mcp_servers'], before);
    expect(phone.host.secrets.values, isNot(contains('mcp_headers_odd')));
    expect(phone.host.secrets.values, isNot(contains('mcp_program_files')));
  });

  test('an account that was removed does not come back', () async {
    final phone = MovedPhone('moved')
      ..change({
        'providers': {'zhipu': null, 'zhipu-2': null, 'groq': null},
      });
    await phone.moveRest();
    expect(phone.settings.object('providers')!.keys, ['openai', 'anthropic']);
    expect(phone.settings['model'], {
      'default': 'openai/big-1',
      'fallbacks': ['anthropic/small-1'],
    });
    expect(phone.settingsOf('chef'), isNot(contains('model')));
  });

  group('an agent with the default model of version 1', () {
    test('follows the default again', () async {
      final phone = MovedPhone('moved');
      expect(phone.settingsOf('default')['model'], 'openai/openai/big-1');
      await phone.moveRest();
      expect(phone.settings.object('model')!['default'], 'openai/big-1');
      expect(phone.settingsOf('default'), isNot(contains('model')));
      expect(phone.settingsOf('nora')['model'], 'anthropic/small-1');
      expect(phone.settingsOf('nora')['fallbacks'], contains('openai/big-1'));

      final (:node, channels: _) = await phone.start();
      final runtime = node.runtime;
      await runtime.models.connect('fake', apiKey: 'test-key');
      await runtime.models.setDefault(const ModelRef('fake', 'newer'));
      expect(
        {
          for (final agent in runtime.agents.all)
            agent.name: '${runtime.models.modelOf(agent)}',
        },
        {
          'Luna': 'fake/newer',
          'Chef': 'open-bigmodel-cn/hand-1',
          'Nora': 'anthropic/small-1',
        },
      );
    });

    test('also where 2.0.0 had its name right', () async {
      final phone = MovedPhone('moved')
        ..changeOld({
          'agents': {
            'defaults': {'model_name': 'Small'},
          },
        })
        ..change({
          'model': {'default': 'anthropic/small-1'},
        });
      await phone.moveRest();
      expect(phone.settings.object('model')!['default'], 'anthropic/small-1');
      expect(phone.settingsOf('nora'), isNot(contains('model')));
      expect(phone.settingsOf('default')['model'], 'openai/big-1');
    });

    test('keeps it once the user has chosen another default', () async {
      final phone = MovedPhone('moved')
        ..change({
          'model': {'default': 'anthropic/small-1'},
        });
      await phone.moveRest();
      expect(phone.settings.object('model')!['default'], 'anthropic/small-1');
      expect(phone.settingsOf('default')['model'], 'openai/big-1');
    });

    test('keeps the one that the user has given it', () async {
      final phone = MovedPhone('moved')
        ..changeAgent('default', {'model': 'groq/fast-1'});
      await phone.moveRest();
      expect(phone.settingsOf('default')['model'], 'groq/fast-1');
    });
  });

  test('an agent is known again in another time zone', () async {
    final phone = MovedPhone('moved');
    // Version 1 wrote the time of the clock on the wall, and 2.0.0 read it far
    // away from here.
    for (final (agent, hours) in [('chef', -9), ('nora', 11)]) {
      final made = phone.settingsOf(agent).number('created_at')!;
      phone.changeAgent(agent, {'created_at': made + hours * 3600});
    }
    await phone.moveRest();
    expect(phone.settingsOf('chef')['temperature'], 0.2);
    expect(
      (await phone.contents()).routines.keys,
      containsAll(['prices', 'rain']),
    );
  });

  test('another agent with the id of an old one gets nothing', () async {
    final phone = MovedPhone('moved');
    phone.changeAgent('chef', {
      'created_at': phone.report.finishedAt.epochSeconds + 60,
    });
    final before = phone.settingsOf('chef');
    await phone.moveRest();
    expect(phone.settingsOf('chef'), before);
    expect((await phone.contents()).routines, isNot(contains('prices')));
  });

  test('without anything to tell there is no news', () async {
    final phone = MovedPhone('moved')
      ..change({
        'providers': {'zhipu': null, 'zhipu-2': null},
      })
      ..changeOld({
        'mcp_servers': null,
        'gateway': null,
        'channels': null,
        'agent_profiles': null,
      });
    await phone.moveRest();
    expect(phone.report.later, isNull);
    expect(phone.settings['voice_call'], {'voice': 'Kore'});
  });
}
