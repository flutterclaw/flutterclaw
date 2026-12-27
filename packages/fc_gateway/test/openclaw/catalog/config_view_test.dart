import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/openclaw/methods/catalog_config_view.dart';
import 'package:fc_gateway/src/openclaw/wire/errors.dart';
import 'package:fc_runtime/src/services/config/config_schema.dart';
import 'package:test/test.dart';

JsonMap patch(JsonMap openClaw) => runtimePatch(openClaw, configSchema);

Matcher refused(String message) =>
    throwsA(isA<OpenClawError>().having((e) => e.message, 'message', message));

void main() {
  test('the default model sits where OpenClaw looks for it', () {
    final view = configView({
      'model': {
        'default': 'anthropic/claude',
        'fallbacks': ['openai/gpt'],
      },
      'approvals': {'mode': 'manual'},
    });
    expect(view['model'], isNull);
    expect(view['agents'], {
      'defaults': {
        'model': {
          'primary': 'anthropic/claude',
          'fallbacks': ['openai/gpt'],
        },
      },
    });
    expect(view['approvals'], {'mode': 'manual'});
    expect(view['session'], {'mainKey': 'main', 'scope': 'per-sender'});
  });

  test('a secret that got in is not shown, and sending it back keeps it', () {
    const address = 'https://example.com/mcp?token=sk-0123456789abcdefghij';
    final view = configView({
      'mcp_servers': {
        'x': {'url': address},
      },
    });
    expect(asJsonMap(asJsonMap(view['mcp_servers'])!['x'])!['url'], redacted);
    expect(
      patch({
        'mcp_servers': {
          'x': {'url': redacted, 'enabled': false},
        },
      }),
      {
        'mcp_servers': {
          'x': {'enabled': false},
        },
      },
    );
  });

  test('a patch is translated back to the names of the runtime', () {
    expect(
      patch({
        'agents': {
          'defaults': {
            'model': {'primary': 'openai/gpt'},
          },
        },
        'gateway': {
          'lan': true,
          'nodes': {
            'commands': {
              'allow': ['camera.snap'],
            },
          },
        },
        'session': {'mainKey': 'main'},
      }),
      {
        'model': {'default': 'openai/gpt'},
        'gateway': {
          'lan': true,
          'nodes': {
            'commands': {
              'allow': ['camera.snap'],
            },
          },
        },
      },
    );
  });

  test('what nothing reads is refused, not stored', () {
    expect(
      () => patch({
        'ui': {
          'prefs': {'a': true},
        },
      }),
      refused('invalid config: ui: Unrecognized key'),
    );
    expect(
      () => patch({
        'agents': {
          'defaults': {'verboseDefault': 'on'},
        },
      }),
      refused(
        'invalid config: agents.defaults.verboseDefault: Unrecognized key',
      ),
    );
    expect(
      () => patch({
        'gateway': {'mode': 'local'},
      }),
      refused('invalid config: gateway.mode: Unrecognized key'),
    );
    expect(
      () => patch({
        'gateway': {
          'nodes': {'pairing': <String, Object?>{}},
        },
      }),
      refused('invalid config: gateway.nodes.pairing: Unrecognized key'),
    );
    expect(
      () => patch({
        'session': {'mainKey': 'other'},
      }),
      refused(
        'invalid config: session.mainKey: cannot be changed on this gateway',
      ),
    );
    expect(
      () => patch({
        'gateway': {
          'nodes': {
            'commands': {'allow': 'camera.snap'},
          },
        },
      }),
      refused(
        'invalid config: gateway.nodes.commands.allow: '
        'must be an array of strings',
      ),
    );
  });

  test('replacing a configuration removes what it no longer names', () {
    final change = mergePatchBetween(
      {
        'a': 1,
        'b': {'c': 2, 'd': 3},
        'e': [1],
      },
      {
        'b': {'c': 2},
        'e': [1],
        'f': true,
      },
    );
    expect(change, {
      'a': null,
      'b': {'d': null},
      'f': true,
    });
  });

  test('changed paths are named down to the value', () {
    expect(
      changedPaths(
        {
          'a': {'b': 1, 'c': 2},
        },
        {
          'a': {'b': 1, 'c': 3},
          'd': true,
        },
      ),
      ['a.c', 'd'],
    );
  });
}
