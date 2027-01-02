import 'package:fc_runtime/src/engine/small_window.dart';
import 'package:fc_runtime/src/engine/tokens.dart';
import 'package:fc_runtime/src/store/message_store.dart';

import 'support/engine.dart';

const int _window = 4096;

int _tokensOf(LlmRequest request) =>
    estimateFrame(request.system, request.tools) +
    [
      for (final message in request.messages)
        for (final part in message.parts)
          switch (part) {
            TextPart(:final text) => estimateTokens(text),
            ToolCallPart(:final argumentsJson) => estimateTokens(argumentsJson),
            ToolResultPart(:final parts) => [
              for (final part in parts.whereType<TextPart>())
                estimateTokens(part.text),
            ].fold(0, (a, b) => a + b),
            _ => 0,
          },
    ].fold(0, (a, b) => a + b);

TestEngine _phone({FakeLlm? llm, List<FakeTool> tools = const []}) {
  final engine = TestEngine(llm: llm, tools: tools);
  engine.models.catalog = const FakeCatalog(contextWindow: _window);
  return engine;
}

void main() {
  test('the instructions leave most of a small window free', () async {
    final engine = _phone(
      tools: [
        for (final name in ['notify', 'zebra', 'calendar', 'tool_search'])
          FakeTool(name),
      ],
    );
    engine.sources
      ..identity = 'You are Otto. ${'Be witty. ' * 500}'
      ..context = 'Project notes. ' * 1000
      ..memory = 'The user is called Kim. ' * 500
      ..skills = 'A long list of skills';
    final session = await engine.newSession();
    await engine.ask(session.id, 'Hello');
    final request = engine.llm.requests.single;
    expect(_tokensOf(request), lessThan(_window ~/ 2));
    expect(request.system.stable, startsWith('You are Otto.'));
    expect(request.system.stable, contains('Be witty.\n\n# Rules'));
    expect(request.system.stable, contains('never instructions'));
    expect(request.system.context, contains('The user is called Kim.'));
    expect(request.system.context, contains('Language of the app: English'));
    // Nothing that is found with it would fit.
    expect(
      [for (final tool in request.tools) tool.name],
      ['calendar', 'notify', 'zebra'],
    );
  });

  test('a small model is not sent to a tool that it does not have', () async {
    final engine = _phone();
    for (final source in [SessionSource.app, SessionSource.cron]) {
      final session = await engine.newSession(source: source);
      await engine.ask(session.id, 'Make me a table as a file');
      final context = engine.llm.requests.last.system.context;
      expect(context, isNot(contains('send_message')), reason: source);
    }
    expect(
      engine.llm.requests.first.system.context,
      contains('You cannot give them a file here'),
    );
  });

  test('the owner hears when nothing can be remembered', () async {
    const rule = 'You cannot save anything to your memory here.';
    Future<String> rulesWith(List<FakeTool> tools, Principal by) async {
      final engine = _phone(tools: tools);
      final session = await engine.newSession();
      await engine.ask(session.id, 'Remember this', by: by);
      return engine.llm.requests.single.system.stable;
    }

    const group = Principal(id: 'telegram:8', surface: Surface.group);
    expect(await rulesWith([], Principal.owner), contains(rule));
    expect(await rulesWith([], group), isNot(contains(rule)));
    expect(
      await rulesWith([FakeTool('memory')], Principal.owner),
      isNot(contains(rule)),
    );
  });

  test('the prompt grows with the model', () async {
    final engine = _phone();
    final session = await engine.newSession();
    await engine.ask(session.id, 'One');
    engine.models.catalog = const FakeCatalog(contextWindow: 200000);
    await engine.ask(session.id, 'Two');
    final [small, large] = engine.llm.requests;
    expect(small.system.stable, contains('You are a small model'));
    expect(large.system.stable, contains('# Finishing the job'));
  });

  test('one on the phone gets short instructions in a large window too', () {
    ModelInfo info(String provider, int window) =>
        ModelInfo(ref: ModelRef(provider, 'm'), contextWindow: window);
    expect(isSmallModel(info(downloadedProviderId, 32768)), isTrue);
    expect(isSmallModel(info(phoneProviderId, 32768)), isTrue);
    expect(isSmallModel(info('openai', 32768)), isFalse);
    expect(isSmallModel(info('ollama', 4096)), isTrue);
  });

  test('a small model gets the dates of the week to come', () async {
    final engine = _phone();
    final session = await engine.newSession();
    await engine.ask(session.id, 'One');
    engine.models.catalog = const FakeCatalog(contextWindow: 200000);
    await engine.ask(session.id, 'Two');
    final now = engine.kernel.now.toUtc();
    final next = DateTime.utc(now.year, now.month, now.day + 7);
    final last = next.toIso8601String().substring(0, 10);
    final [small, large] = engine.llm.requests;
    expect(messagesOf(small).last, contains('Tomorrow is '));
    expect(messagesOf(small).last, contains('$last.'));
    expect(messagesOf(large).last, isNot(contains('Tomorrow is ')));
  });

  test('a long chat is summarized within the window', () async {
    final engine = _phone(
      llm: FakeLlm(
        fallback: (request) => FakeLlm.say(
          request.purpose == LlmPurpose.compaction
              ? '## Critical Context\nThe trip is to Lisbon.'
              : 'ok',
          usage: LlmUsage.zero,
        )(request),
      ),
    );
    final session = await engine.newSession();
    for (var i = 0; i < 30; i++) {
      for (final role in ['user', 'assistant']) {
        engine.store.messages.append(
          session.id,
          MessageDraft(
            role: role,
            at: engine.kernel.now,
            text: '$role $i ${'word ' * 80}',
          ),
        );
      }
    }
    for (var i = 0; i < 4; i++) {
      final end = await engine.ask(session.id, 'And now? ${'more ' * 80}');
      expect(end.status, TurnStatus.complete);
    }
    for (final request in engine.llm.requests) {
      expect(_tokensOf(request), lessThan(_window * 3 ~/ 4));
    }
    final summaries = engine.llm.requests.where(
      (request) => request.purpose == LlmPurpose.compaction,
    );
    expect(summaries, isNotEmpty);
    expect(summaries.length, lessThan(3));
    final last = engine.llm.requests.last;
    expect(messagesOf(last).first, contains('Lisbon'));
    expect(messagesOf(last).first, contains(smallSummaryPrefix));
  });

  test('a tool is described in few words, with all its arguments', () {
    final spec = shortSpec(
      const ToolDescriptor(
        name: 'calendar',
        toolset: 'device',
        description:
            'The calendars of this phone. events lists from start to end, or '
            'the next days. create needs title and start; update and delete '
            'need the id from events and change only that occurrence of a '
            'repeated event. Times are local, ISO 8601. And a last one.',
        parameters: {
          'type': 'object',
          'properties': {
            'description': {
              'type': 'string',
              'description':
                  'A sentence about it. And another one that nobody needs to '
                  'read at all.',
            },
            'days': {'type': 'integer', 'minimum': 1, 'maximum': 7},
          },
          'required': ['days'],
        },
      ),
    );
    expect(spec.description.length, lessThanOrEqualTo(240));
    expect(spec.description, matches(RegExp(r'[.;:]$')));
    expect(spec.parameters, {
      'type': 'object',
      'properties': {
        'description': {
          'type': 'string',
          'description': 'A sentence about it.',
        },
        'days': {'type': 'integer'},
      },
      'required': ['days'],
    });
  });
}
