import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/src/transport/claude_models.dart';
import 'package:fc_llm/src/transport/timeouts.dart';
import 'package:test/test.dart';

void main() {
  test('effort goes to the nearest level, down first', () {
    const none = ReasoningEffort.none;
    const minimal = ReasoningEffort.minimal;
    const low = ReasoningEffort.low;
    const medium = ReasoningEffort.medium;
    const high = ReasoningEffort.high;
    const max = ReasoningEffort.max;
    for (final (wanted, supported, expected) in const [
      (medium, [low, medium, high], medium),
      (medium, [low, high], low),
      (max, [low, high], high),
      (minimal, [low, high], low),
      (none, [low, high], low),
      (none, [none, low], none),
      // Asking for a little thought must not switch it off.
      (minimal, [none, high], high),
      (high, [none], none),
      (high, <ReasoningEffort>[], null),
    ]) {
      expect(nearestEffort(wanted, supported), expected, reason: '$wanted');
    }
  });

  test('Claude models are told to think in the way they accept', () {
    for (final (id, thinking, canStop, temperature) in const [
      ('claude-haiku-4-5-20251001', ClaudeThinking.budget, true, true),
      ('claude-sonnet-4-5', ClaudeThinking.budget, true, true),
      ('claude-opus-4-6', ClaudeThinking.adaptive, true, true),
      ('claude-opus-4-8', ClaudeThinking.adaptive, true, false),
      ('claude-opus-5', ClaudeThinking.adaptive, true, false),
      ('claude-opus-5-5', ClaudeThinking.adaptive, false, false),
      ('anthropic/claude-sonnet-5.5', ClaudeThinking.adaptive, true, false),
      (
        'global.anthropic.claude-sonnet-5-6',
        ClaudeThinking.adaptive,
        false,
        false,
      ),
      ('claude-haiku-5-5', ClaudeThinking.adaptive, true, false),
      ('claude-fable-5-2', ClaudeThinking.adaptive, false, false),
      ('claude-novel', ClaudeThinking.adaptive, false, false),
    ]) {
      final model = ClaudeModel.tryParse(id)!;
      expect(model.thinking, thinking, reason: id);
      expect(model.thinkingOff != null, canStop, reason: id);
      expect(model.takesTemperature, temperature, reason: id);
    }
    expect(ClaudeModel.tryParse('gpt-6'), isNull);
  });

  test('Claude is not asked for more variety than it takes', () {
    final claude = ClaudeModel.tryParse('claude-haiku-4-5-20251001');
    expect(claudeTemperature(1.6, claude), 1);
    expect(claudeTemperature(0.2, claude), 0.2);
    expect(claudeTemperature(1.6, null), 1.6);
    expect(claudeTemperature(null, claude), isNull);
  });

  test('models that think for long may be silent for longer', () {
    expect(silenceLimit('llama-4'), const Duration(minutes: 3));
    expect(silenceLimit('openai/gpt-6.2-sol'), const Duration(minutes: 10));
    expect(silenceLimit('o3-mini'), const Duration(minutes: 5));
    expect(
      silenceLimit('us.anthropic.claude-opus-5-6'),
      const Duration(minutes: 4),
    );
    // "o1" is not the beginning of every name with these letters.
    expect(silenceLimit('o1x-tiny'), const Duration(minutes: 3));
    expect(silenceLimit('llama-4', tokens: 60000), const Duration(minutes: 4));
    expect(silenceLimit('llama-4', tokens: 110000), const Duration(minutes: 5));
    expect(
      silenceLimit('gpt-6.2', tokens: 110000),
      const Duration(minutes: 10),
    );
  });
}
