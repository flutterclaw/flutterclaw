import 'package:fc_core/testing.dart';
import 'package:fc_runtime/src/tools/builtin_tools.dart';
import 'package:fc_runtime/src/tools/pipeline/result_shaper.dart';
import 'package:fc_runtime/src/tools/pipeline/shown_text.dart';
import 'package:fc_runtime/src/tools/policy/command_finding.dart';
import 'package:fc_runtime/src/tools/policy/session_state.dart';
import 'package:fc_runtime/src/tools/policy/shown_action.dart';
import 'package:fc_runtime/src/tools/terminal/background_jobs.dart';
import 'package:fc_runtime/src/tools/terminal/job_watch.dart';

import 'support/tool_fixture.dart';

/// Whatever the tools say to people comes from the phrases.
void main() {
  final say = markedPhrases();
  // The names of a file in a change are written as git does it.
  const fileMarks = ['.txt', '--- a/', '+++ b/'];

  void expectSaid(
    String? text, {
    String? where,
    List<String> values = const [],
  }) {
    if (text == null) return;
    expect(unmarked(text, values: values), isEmpty, reason: '$where: $text');
  }

  test('every tool describes every action in the language of the user', () {
    final fixture = ToolFixture.create();
    final jobs = BackgroundJobs(fixture.kernel);
    final tools = builtInTools(
      fixture.kernel,
      states: ToolSessionStates(fixture.kernel),
      shaper: ResultShaper(fixture.kernel),
      http: testHttp(),
      jobs: jobs,
      watch: JobWatch(fixture.kernel, jobs),
      deferred: (_) async => const [],
      listed: (_) => const [],
      mayLookAt: (_, _, _) => true,
      toolsOf: (_) => const [],
    );
    for (final tool in tools) {
      for (final arguments in _calls(tool.descriptor.parameters)) {
        final action = tool.describe(arguments, say);
        for (final text in [
          action.action,
          action.explanation,
          action.scopeLabel,
        ]) {
          expectSaid(
            text,
            where: '${tool.name} $arguments',
            values: [
              'https://',
              '%CE%A9%CE%BC%CE%AD%CE%B3%CE%B1',
              'GET',
              'POST',
              'PUT',
              'PATCH',
              'DELETE',
              'HEAD',
              'OPTIONS',
              // The id of a service whose name has no Latin letters.
              'service',
              // The folder every email account has.
              'inbox',
            ],
          );
        }
      }
    }
  });

  test('a call shows its result and its approval in that language', () async {
    final fixture = ToolFixture.create(host: FakeHost()..phrases = say);
    await fixture.configure({
      'approvals': {
        'tools': {'*': 'ask'},
      },
    });
    final here = CallOptions(sessionId: fixture.session());
    fixture
      ..put('α.txt', 'ένα\nδύο\n')
      ..put('γ.txt', 'α\n1\n')
      ..gate.answer(ApprovalChoice.always);
    for (final (name, arguments) in <(String, JsonMap)>[
      ('read_file', {'path': 'α.txt'}),
      ('write_file', {'path': 'α.txt', 'content': 'ένα\nτρία\n'}),
      ('write_file', {'path': 'β.txt', 'content': 'ένα'}),
      ('patch', {'path': 'α.txt', 'old_string': 'ένα', 'new_string': 'δέκα'}),
      ('search_files', {'pattern': 'τρία'}),
      ('calculate', {'expression': '1 + 2'}),
      ('calculate', {'path': 'γ.txt', 'value': 'α'}),
      (
        'todo_list',
        {
          'todos': [
            {'id': '1', 'content': 'α', 'status': 'completed'},
          ],
        },
      ),
      (
        'memory',
        {
          'target': 'user',
          'operations': [
            {'action': 'add', 'content': 'Πίνει τσάι'},
          ],
        },
      ),
      ('skills_list', {}),
      ('session_search', {'query': 'α'}),
      ('cronjob_manage', {'action': 'list'}),
      ('delegate_task', {'action': 'list'}),
    ]) {
      fixture.gate.requests.clear();
      final result = await fixture.call(name, arguments, here);
      expect(result.isError, isFalse, reason: '$name: ${result.text}');
      expectSaid(result.summary, where: name, values: fileMarks);
      for (final request in fixture.gate.requests) {
        for (final text in [
          request.action.action,
          request.action.explanation,
          request.action.scopeLabel,
          request.action.facts.diff,
        ]) {
          expectSaid(text, where: name, values: fileMarks);
        }
      }
    }
  });

  test('warnings and what "always" covers', () {
    for (final finding in CommandFinding.values) {
      expectSaid(finding.warning(say), where: finding.id);
      expectSaid(finding.kind(say), where: finding.id);
      expect(finding.warning(const Phrases()), endsWith('.'));
    }
    for (final reason in FreshReason.values) {
      expectSaid(reason.text(say), where: reason.name);
    }
  });

  test('in Arabic, a name cannot turn a line around', () {
    const say = Phrases(
      language: 'ar',
      translations: {'Sends a request to {host}.': 'يرسل طلبا إلى {host}.'},
    );
    final said = say('Sends a request to {host}.', {'host': 'a\u202eb'});
    expect(
      withVisibleControls(said, say),
      'يرسل طلبا إلى \u2068a⟨U+202E⟩b\u2069.',
    );
    // One that ends what sets it off is shown as well.
    expect(withVisibleControls('a\u2069b', say), isNot(contains('\u2069')));
  });

  test('the toolsets', () {
    final fixture = ToolFixture.create(host: FakeHost()..phrases = say);
    for (final toolset in fixture.tools.toolsets) {
      expectSaid(toolset.description, where: toolset.id);
    }
  });
}

/// One call for each value of the choices in [schema], with Greek texts.
Iterable<JsonMap> _calls(JsonMap schema) sync* {
  final properties = schema.object('properties') ?? const {};
  final base = {
    for (final MapEntry(:key, :value) in properties.entries)
      key: _example(value! as JsonMap),
  };
  yield const {};
  yield base;
  for (final MapEntry(:key, :value) in properties.entries) {
    for (final choice in (value! as JsonMap).list('enum')) {
      yield {...base, key: choice};
      yield {key: choice};
    }
  }
}

Object? _example(JsonMap schema) => switch (schema['type']) {
  _ when schema.list('enum').isNotEmpty => schema.list('enum').first,
  'integer' || 'number' => 3,
  'boolean' => true,
  'array' => [
    _example(schema.object('items') ?? const {'type': 'string'}),
  ],
  'object' => {
    for (final MapEntry(:key, :value)
        in (schema.object('properties') ?? const {}).entries)
      key: _example(value! as JsonMap),
  },
  _ => 'Ωμέγα',
};
