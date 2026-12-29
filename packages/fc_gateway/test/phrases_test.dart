import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_core/testing.dart';
import 'package:fc_gateway/src/hermes/encode/open_prompt_rows.dart' as hermes;
import 'package:fc_gateway/src/hermes/rest/views/config_view.dart';
import 'package:fc_gateway/src/hermes/rest/views/mcp_input.dart';
import 'package:fc_gateway/src/hermes/rest/views/terminal_backend.dart';
import 'package:fc_gateway/src/hermes/sign_in_page.dart';
import 'package:fc_gateway/src/openclaw/encode/prompts.dart' as openclaw;
import 'package:fc_gateway/src/openclaw/methods/catalog_config_view.dart';
import 'package:fc_gateway/src/openclaw/methods/catalog_tools.dart';
import 'package:fc_gateway/src/openclaw/node/tool.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support/hermes_lab.dart';
import 'support/prompt_cards.dart';

/// What a person reads in the answers for clients. The other values are for
/// programs.
const _prose = {
  'description', 'detail', 'error', 'explanation', //
  'hint', 'label', 'message', 'title',
};

Iterable<String> _textsIn(Object? value) sync* {
  switch (value) {
    case final JsonMap map:
      for (final MapEntry(:key, :value) in map.entries) {
        if (value is String && _prose.contains(key)) yield value;
        yield* _textsIn(value);
      }
    case final List<Object?> list:
      yield* list.expand(_textsIn);
  }
}

void main() {
  final say = markedPhrases();

  /// Everything a person reads in [value] is a phrase or one of [values].
  void expectSaid(Object? value, {Iterable<String> values = const []}) {
    final texts = value is String ? [value] : [..._textsIn(value)];
    expect(texts, isNotEmpty);
    for (final text in texts) {
      expect(unmarked(text, values: values), isEmpty, reason: text);
    }
  }

  test('the pages in the browser', () {
    final pages = [
      signInPage(say: say, deviceName: 'Τηλέφωνο', code: '12', handle: 'h'),
      expiredPage(say),
      landingPage(say: say, deviceName: 'Τηλέφωνο'),
      landingPage(say: say, deviceName: 'Τηλέφωνο', text: say('Connect it.')),
    ];
    for (final page in pages) {
      final html = utf8.decode(page.body);
      final read = html
          .replaceAll(RegExp(r'<(style|script)\b.*?</\1>', dotAll: true), ' ')
          .replaceAll(RegExp('<[^>]*>'), ' ')
          .replaceAll(RegExp(r'&#?\w+;'), ' ');
      expectSaid(read, values: ['FlutterClaw']);
      // What the script shows once the owner has answered.
      if (RegExp('const text = (.*);').firstMatch(html) case final match?) {
        for (final text in (jsonDecode(match[1]!) as JsonMap).values) {
          expectSaid(text! as String);
        }
      }
    }
    expect(
      unmarked(
        describeBrowser('Mozilla/5.0 (Windows NT 10.0) Chrome/143.0.0.0', say),
        values: ['Chrome', 'Windows'],
      ),
      isEmpty,
    );
  });

  test('approvals', () {
    final card = cardOf('terminal', action: 'Εντολή', scopeLabel: 'Εντολές');
    for (final row in [
      hermes.approvalRow(card, say),
      hermes.pendingApprovalRow(card, say),
    ]) {
      expectSaid('${row['why']}');
    }
    final request =
        openclaw.approvalRow(
              card,
              place: (sessionKey: 'k', runId: null),
              scrub: (text) => text,
              say: say,
            )['request']!
            as JsonMap;
    expectSaid('${request['warningText']}', values: [card.explanation]);
  });

  test('devices', () {
    final tool = NodesTool(NodesBinding(), const _NoMedia());
    for (final arguments in <JsonMap>[
      {'action': 'status'},
      {'action': 'camera_snap'},
      {'action': 'camera_snap', 'node': 'Συσκευή'},
    ]) {
      final summary = tool.describe(arguments, say);
      for (final text in [summary.action, summary.explanation]) {
        expectSaid(text, values: ['camera.snap']);
      }
    }
  });

  test('settings', () {
    // What stands for a value in the command of an MCP server.
    const variable = 'NAME';
    expectSaid(configSchemaView(say), values: [variable]);
    expectSaid(
      configViewSchema(configSchemaIn(say), say),
      // The title of the whole file.
      values: ['FlutterClaw', variable],
    );
    for (final values in <JsonMap>[
      {'command': 'npx'},
      {'colour': 'x'},
      {'url': ''},
      {'url': 'https://example.com', 'auth': 'oauth'},
    ]) {
      expect(
        () => McpInput.read('x', values, say),
        throwsA(
          isA<RuntimeRefusal>().having(
            (refusal) => unmarked('${refusal.detail}', values: values.keys),
            'words without a translation',
            isEmpty,
          ),
        ),
      );
    }
  });

  test('what a phone says that has no Linux', () async {
    final lab = await Lab.open();
    lab.phone.host.phrases = say;
    final runtime = lab.phone.runtime;
    expectSaid(terminalBackends(runtime.host));
    final groups =
        effectiveTools(
              'default',
              runtime.tools.toolsOf('default'),
              say,
            )['groups']!
            as List<Object?>;
    for (final group in groups) {
      expectSaid('${(group! as JsonMap)['label']}');
    }
  });
}

final class _NoMedia implements MediaService {
  const _NoMedia();

  @override
  Object? noSuchMethod(Invocation invocation) => throw StateError('No media');
}
