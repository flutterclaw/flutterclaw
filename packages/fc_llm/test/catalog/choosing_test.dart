import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/src/catalog/model_registry.dart';
import 'package:test/test.dart';

/// What helps people to choose among the models of a list.
void main() {
  Set<String> older(List<String> names) =>
      olderModels([for (final name in names) (id: name, name: name)]);

  test('a model is older when a higher version of it comes first', () {
    expect(
      older([
        'Claude Opus 5.6',
        'Claude Haiku 5.5',
        'Claude Opus 5.5',
        'Claude Opus 5',
        'claude-haiku-4-5-20251001',
        'Claude Haiku 4.5 (latest)',
      ]),
      {
        'Claude Opus 5.5',
        'Claude Opus 5',
        'claude-haiku-4-5-20251001',
        'Claude Haiku 4.5 (latest)',
      },
    );
    expect(older(['claude-opus-5-6', 'claude-opus-5']), {'claude-opus-5'});
    expect(older(['Kimi K3.2 Flash', 'Kimi K3.1 Flash']), {'Kimi K3.1 Flash'});
  });

  test('without proof no model is called older', () {
    // Other models, sizes, days and variants of the same one.
    expect(
      older([
        'GPT-6.2 Sol',
        'GPT-6 Luna',
        'gpt-oss-120b',
        'gpt-oss-20b',
        'DeepSeek V4.1 Flash',
        'DeepSeek V4.1 Flash 1214',
        'Intellect 4',
        'Intellect 3 (free)',
        'Gemini Flash Latest',
        'mystery',
      ]),
      isEmpty,
    );
    // The list does not have the higher version first.
    expect(older(['Grok 4.7', 'Grok 4.20']), isEmpty);
  });

  test('the maker is read from the id', () {
    for (final (id, maker) in [
      ('anthropic/claude-opus-5.6', 'anthropic'),
      ('~google/gemini-helium-latest', 'google'),
      ('z-ai/glm-5.3:free', 'z-ai'),
      ('global.anthropic.claude-opus-5-6', 'anthropic'),
      ('in.openai.gpt-5.6-luna', 'openai'),
      ('openai.gpt-oss-20b-1:0', 'openai'),
      ('gpt-6.2-sol', null),
      ('glm-5.3', null),
      ('qwen3:8b', null),
    ]) {
      expect(makerOf(id), maker, reason: id);
    }
    expect(makerName('z-ai'), 'Z.ai');
    expect(makerName('prime-intellect'), 'Prime Intellect');
    expect(nameWithoutMaker('a/b', 'Anthropic: Claude'), 'Claude');
    expect(nameWithoutMaker('b', 'Model: one'), 'Model: one');
  });

  test('a price is one of four levels', () {
    PriceLevel level(double input, double output) =>
        priceLevelOf(ModelPrice(input: input, output: output));
    expect(level(0, 0), PriceLevel.free);
    expect(level(0.45, 2), PriceLevel.low);
    expect(level(1, 5), PriceLevel.low);
    expect(level(2, 10), PriceLevel.medium);
    expect(level(4, 20), PriceLevel.high);
  });

  test('a free model stands for one with a price, and the other way', () {
    ModelInfo model(String id, {double? price, bool tools = true}) => ModelInfo(
      ref: ModelRef('a', id),
      contextWindow: 200000,
      supportsTools: tools,
      price: price == null ? null : ModelPrice(input: price, output: price),
    );
    final unknown = model('new');
    final silent = model('silent', price: 0, tools: false);
    final tiny = model('tiny', price: 0);
    final big = model('big', price: 2);
    final other = model('other', price: 1);
    final bigFree = model('big:free', price: 0);
    final all = [unknown, silent, other, tiny, big, bigFree];
    expect(freeInsteadOf(big.ref, all), bigFree);
    expect(paidInsteadOf(bigFree.ref, all), big);
    // Not the same one: the best there is.
    expect(freeInsteadOf(other.ref, all), tiny);
    expect(paidInsteadOf(tiny.ref, all), other);

    expect(freeInsteadOf(big.ref, [unknown, silent, big]), isNull);
    expect(paidInsteadOf(tiny.ref, [unknown, tiny]), isNull);
    expect(freeInsteadOf(tiny.ref, all), isNull);
    expect(paidInsteadOf(big.ref, all), isNull);
    for (final ref in [unknown.ref, const ModelRef('b', 'big')]) {
      expect(paidInsteadOf(ref, all), isNull);
    }
    expect(freeInsteadOf(const ModelRef('b', 'big'), all), isNull);
  });

  test('a model that trains on chats stands for nothing else', () {
    ModelInfo model(String id, double price, {bool saysSo = false}) =>
        ModelInfo(
          ref: ModelRef('a', id),
          contextWindow: 200000,
          price: ModelPrice(input: price, output: price),
          isSaidToTrain: saysSo,
        );
    final big = model('glm-5.3', 2);
    final beam = model('beam-contributor', 0);
    final solar = model('upstage/solar-pro-4-contributor', 0.1);
    final said = model('quiet', 0, saysSo: true);
    final free = model('tiny', 0);
    expect(freeInsteadOf(big.ref, [beam, said, big]), isNull);
    expect(freeInsteadOf(big.ref, [beam, said, free, big]), free);
    expect(paidInsteadOf(beam.ref, [beam, solar, big]), big);
  });

  test('which ids are those of models that train on chats', () {
    for (final id in [
      'beam-contributor',
      'iceman-contributor-free',
      'upstage/solar-pro-4-contributor',
      'upstage/Solar-Pro-4-Contributor:nitro',
    ]) {
      expect(trainsByName(id), isTrue, reason: id);
    }
    for (final id in ['glm-5.3', 'contributors-choice', 'beam', 'a:free']) {
      expect(trainsByName(id), isFalse, reason: id);
    }
  });

  test('every role is that of a recommended model, the first is the best', () {
    for (final provider in recommendedModels.keys) {
      final roles = rolesOf(provider);
      expect(roles.keys.first, recommendedModels[provider]!.first);
      expect(roles.values.first, ModelRole.best);
      expect(roles.values.toSet(), hasLength(roles.length), reason: provider);
    }
    expect(rolesOf('chatgpt'), rolesOf('openai'));
    expect(rolesOf('somebody'), isEmpty);
  });

  test('a fast one costs less than the best one, the strongest not', () {
    final table = ModelRegistry(_NoProviders());
    for (final provider in recommendedModels.keys) {
      double? cost(ModelRole role) {
        for (final MapEntry(key: id, value: its) in rolesOf(provider).entries) {
          final price = table.info(ModelRef(provider, id)).price;
          if (its == role && price != null) return price.input + price.output;
        }
        return null;
      }

      final best = cost(ModelRole.best);
      if (best == null) continue;
      expect(cost(ModelRole.fast) ?? 0, lessThanOrEqualTo(best));
      expect(cost(ModelRole.strongest) ?? best, greaterThanOrEqualTo(best));
    }
  });

  test('a name is made of an id, and says no more than it', () {
    expect(readableName('openai/gpt-image-2.6-flare'), 'GPT Image 2.6 Flare');
    expect(readableName('whisper-large-v3-turbo'), 'Whisper Large v3 Turbo');
    expect(readableName('voxtral-mini-latest'), 'Voxtral Mini');
  });
}

final class _NoProviders implements ProviderDirectory {
  @override
  Object? noSuchMethod(Invocation invocation) => null;
}
