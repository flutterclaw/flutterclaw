import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:test/test.dart';

import '../support/encoding.dart';
import '../support/harness.dart';

void main() {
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
