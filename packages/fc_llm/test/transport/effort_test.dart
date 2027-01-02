import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:test/test.dart';

import '../support/encoding.dart';
import '../support/harness.dart';

void main() {
  test('nobody chose: a model never thinks more than by itself', () {
    ReasoningEffort? of(String levels, ReasoningEffort? own) => gentlerEffort(
      ModelInfo(
        ref: const ModelRef('x', 'y'),
        contextWindow: 1,
        defaultEffort: own,
        efforts: [
          for (final name in levels.split(' '))
            ReasoningEffort.values.byName(name),
        ],
      ),
    );
    const all = 'none low medium high xhigh max';
    expect(of(all, ReasoningEffort.max), ReasoningEffort.medium);
    expect(of(all, ReasoningEffort.high), ReasoningEffort.medium);
    expect(of('low high max', ReasoningEffort.max), ReasoningEffort.high);
    expect(of('low high max', ReasoningEffort.high), isNull);
    expect(of('max', ReasoningEffort.max), isNull);
    for (final own in [null, ...ReasoningEffort.values.take(4)]) {
      expect(of(all, own), isNull, reason: '$own');
    }
  });

  test('nobody chose: models that think the most are asked for less', () async {
    for (final (provider, model, field) in [
      ('openrouter', 'z-ai/glm-5.3', 'reasoning'),
      ('openrouter', 'moonshotai/kimi-k3', 'reasoning'),
      ('opencode-go', 'glm-5.3', 'reasoning_effort'),
      ('groq', 'moonshot/kimi-k3', 'reasoning_effort'),
    ]) {
      final ref = ModelRef(provider, model);
      final json = await body(callTo(provider, model, ask([ref])));
      expect(
        json[field],
        field == 'reasoning' ? {'effort': 'high'} : 'high',
        reason: '$ref',
      );
    }
    for (final (provider, model) in [
      ('openrouter', 'x-ai/grok-4.3'),
      ('openrouter', 'openai/gpt-5.4-mini'),
      ('openrouter', 'z-ai/glm-5.2'),
    ]) {
      final ref = ModelRef(provider, model);
      final json = await body(callTo(provider, model, ask([ref])));
      expect(json.containsKey('reasoning'), isFalse, reason: '$ref');
    }
  });

  test('Gemma 4 knows only off and high', () async {
    const ref = ModelRef('gemini', 'gemma-4-31b-it');
    for (final wanted in ReasoningEffort.values) {
      final json = await body(
        callTo(
          ref.provider,
          ref.model,
          ask(const [ref], effort: wanted, maxOutputTokens: 512),
        ),
      );
      final isHigh = wanted.index >= ReasoningEffort.high.index;
      expect(json.object('generationConfig')!['thinkingConfig'], {
        'includeThoughts': isHigh,
        'thinkingLevel': isHigh ? 'high' : 'minimal',
      }, reason: wanted.name);
    }
  });
}
