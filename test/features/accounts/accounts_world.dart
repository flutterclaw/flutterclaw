import 'package:fc_design/fc_design.dart' show DesignLanguage;
import 'package:fc_llm/fc_llm.dart' show ModelPrice, ReasoningEffort;
import 'package:flutter/widgets.dart' show EdgeInsets, Size;
import 'package:flutterclaw/local/this_phone.dart';
import 'package:flutterclaw/words/words.dart';

import '../../support/app_harness.dart';

export 'package:flutterclaw/local/this_phone.dart';

export '../../support/app_harness.dart';
export '../../support/fake_this_phone.dart';
export '../../support/sample_world.dart';

ModelInfo model(
  String provider,
  String id,
  String? name, {
  int context = 200000,
  bool sees = true,
  bool thinks = true,
  double? input,
  double? output,
}) => ModelInfo(
  ref: ModelRef(provider, id),
  name: name,
  contextWindow: context,
  inputs: {'text', if (sees) 'image'},
  efforts: thinks
      ? const [ReasoningEffort.low, ReasoningEffort.high]
      : const [],
  price: input == null ? null : ModelPrice(input: input, output: output ?? 0),
);

/// The models of the sample accounts.
void fillModels(TestApp app) {
  app.thisPhone.accounts.modelsBy.addAll({
    'anthropic': [
      model(
        'anthropic',
        'claude-sonnet-5-6',
        'Claude Sonnet 5.6',
        context: 1000000,
        input: 3,
        output: 15,
      ),
      model(
        'anthropic',
        'claude-haiku-5-5',
        'Claude Haiku 5.5',
        context: 400000,
        input: 1,
        output: 5,
      ),
      model(
        'anthropic',
        'claude-opus-5-5',
        'Claude Opus 5.5',
        context: 1000000,
        input: 5,
        output: 25,
      ),
    ],
    'openai': [
      model(
        'openai',
        'gpt-6.2-sol',
        'GPT-6.2 Sol',
        context: 1000000,
        input: 2.5,
        output: 10,
      ),
    ],
    'ollama': [
      model(
        'ollama',
        'qwen3:8b',
        null,
        context: 32768,
        sees: false,
        thinks: false,
        input: 0,
        output: 0,
      ),
    ],
  });
}

/// Replaces the account with the id of [next].
void putAccount(TestApp app, ProviderView next) {
  final all = app.thisPhone.accounts.all;
  all.value = [
    for (final account in all.value) account.id == next.id ? next : account,
  ];
}

/// The samples with two accounts and a fallback.
TestApp accountsApp() {
  final app = TestApp()..fillWithSamples();
  fillModels(app);
  putAccount(
    app,
    accountNamed(
      'openai',
      'OpenAI',
      isConnected: true,
      keyEnd: '9xQ2',
      modelCount: 1,
    ),
  );
  app.thisPhone.accounts.models.value = const DefaultModels(
    model: ModelRef('anthropic', 'claude-sonnet-5-6'),
    fallbacks: [ModelRef('openai', 'gpt-6.2-sol')],
  );
  return app;
}

/// What a new phone offers: companies with their ways in, and nothing connected.
TestApp firstApp() => TestApp(
  thisPhone: FakeThisPhone(
    accounts: [
      for (final (id, name, auth) in const [
        (
          'openrouter',
          'OpenRouter',
          {ProviderAuth.browser, ProviderAuth.apiKey},
        ),
        ('chatgpt', 'ChatGPT plan', {ProviderAuth.browser}),
        ('anthropic', 'Anthropic', {ProviderAuth.apiKey}),
        ('openai', 'OpenAI', {ProviderAuth.apiKey}),
        ('gemini', 'Google Gemini', {ProviderAuth.apiKey}),
        ('xai', 'xAI', {ProviderAuth.apiKey}),
        ('groq', 'Groq', {ProviderAuth.apiKey}),
        ('ollama', 'Ollama', {ProviderAuth.none}),
      ])
        accountNamed(id, name, auth: auth),
    ],
    models: const DefaultModels(),
  ),
);

/// What OpenAI makes pictures with.
const List<MediaOffer> painters = [
  MediaOffer(
    provider: 'openai',
    id: 'gpt-image-2.6-flare',
    name: 'GPT Image 2.6 Flare',
  ),
  MediaOffer(
    provider: 'openai',
    id: 'gpt-image-2.6-sunburst',
    name: 'GPT Image 2.6 Sunburst',
  ),
];

/// The samples after a while: OpenAI makes the pictures, and other accounts
/// could.
TestApp paintingApp() {
  final app = accountsApp();
  app.thisPhone.accounts.all.value = [
    ...app.thisPhone.accounts.all.value.where((view) => view.id != 'xai'),
    accountNamed('xai', 'xAI', isConnected: true, modelCount: 6),
  ];
  app.thisPhone.mediaWork
    ..of(MediaTask.makeImages).value = MediaSetup(
      providers: const ['openai', 'xai'],
      offers: [
        ...painters,
        const MediaOffer(
          provider: 'xai',
          id: 'grok-imagine-image-2.0',
          name: 'Grok Imagine Image 2.0',
          perImage: 0.04,
        ),
        for (var i = 1; i < 6; i++)
          MediaOffer(provider: 'xai', id: 'other-$i', name: 'Other $i'),
      ],
      inUse: painters.first,
    )
    ..of(MediaTask.transcribe).value = const MediaSetup(
      providers: ['openai'],
      offers: [
        MediaOffer(
          provider: 'openai',
          id: 'gpt-transcribe',
          name: 'GPT Transcribe',
        ),
      ],
      inUse: MediaOffer(
        provider: 'openai',
        id: 'gpt-transcribe',
        name: 'GPT Transcribe',
      ),
      hasPhone: true,
    );
  return app;
}

/// The words of the app as the screens show them.
final Words words = shownWords;

/// Tall enough to show a whole page of the tests.
const tall = FcLook(
  DesignLanguage.glass,
  size: Size(393, 1600),
  padding: EdgeInsets.only(top: 59, bottom: 34),
);
