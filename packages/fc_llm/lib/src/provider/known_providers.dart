import '../phone/phone_model.dart';
import 'provider.dart';

/// Providers FlutterClaw can connect to, most useful first.
///
/// Not a compile-time constant only because [Uri] has no constant constructor.
final List<ProviderInfo> knownProviderInfos = List.unmodifiable([
  ProviderInfo(
    id: 'openrouter',
    name: 'OpenRouter',
    summary: 'One account for hundreds of models from every major lab.',
    baseUrl: Uri.parse('https://openrouter.ai/api/v1'),
    wire: WireFormat.openAiChat,
    auth: const [AuthMethod.browser, AuthMethod.apiKey],
    keyUrl: Uri.parse('https://openrouter.ai/keys'),
    billingUrl: Uri.parse('https://openrouter.ai/settings/credits'),
    keyHint: 'sk-or-…',
    isFreeToTry: true,
    defaultModel: 'z-ai/glm-5.3',
  ),
  ProviderInfo(
    id: 'nous',
    name: 'Nous Portal',
    summary: 'The home of Hermes, with models from many labs.',
    baseUrl: Uri.parse('https://inference-api.nousresearch.com/v1'),
    wire: WireFormat.openAiChat,
    auth: const [AuthMethod.apiKey],
    keyUrl: Uri.parse('https://portal.nousresearch.com/'),
    billingUrl: Uri.parse('https://portal.nousresearch.com/billing'),
    defaultModel: 'z-ai/glm-5.3',
  ),
  ProviderInfo(
    id: 'opencode-go',
    name: 'OpenCode Go',
    summary: 'A monthly plan with many open models for agents.',
    baseUrl: Uri.parse('https://opencode.ai/inference/go/openai/v1'),
    wire: WireFormat.openAiChat,
    auth: const [AuthMethod.deviceCode, AuthMethod.apiKey],
    keyUrl: Uri.parse('https://opencode.ai/console'),
    billingUrl: Uri.parse('https://opencode.ai/console'),
    keyHint: 'oc_sk_…',
    defaultModel: 'glm-5.3',
    // It passes on the models of American companies.
    isOfferedInChina: false,
  ),
  ProviderInfo(
    id: 'chatgpt',
    name: 'ChatGPT plan',
    summary: 'Uses the ChatGPT plan you already have.',
    baseUrl: Uri.parse('https://api.openai.com/v1'),
    wire: WireFormat.openAiResponses,
    auth: const [AuthMethod.browser],
    billingUrl: Uri.parse('https://chatgpt.com/settings/usage'),
    defaultModel: 'gpt-6.2-sol',
    // OpenAI: the plan is signed in to at their servers.
    isOfferedInChina: false,
  ),
  ProviderInfo(
    id: 'anthropic',
    name: 'Anthropic',
    summary: 'The makers of Claude, billed by use.',
    baseUrl: Uri.parse('https://api.anthropic.com'),
    wire: WireFormat.anthropicMessages,
    auth: const [AuthMethod.apiKey],
    keyUrl: Uri.parse('https://platform.claude.com/keys/api-keys'),
    billingUrl: Uri.parse('https://platform.claude.com/spending/billing'),
    keyHint: 'sk-ant-…',
    defaultModel: 'claude-sonnet-5-6',
    // Anthropic, an American company with models of its own.
    isOfferedInChina: false,
  ),
  ProviderInfo(
    id: 'openai',
    name: 'OpenAI',
    summary: 'The makers of GPT, billed by use.',
    baseUrl: Uri.parse('https://api.openai.com/v1'),
    wire: WireFormat.openAiResponses,
    auth: const [AuthMethod.apiKey],
    keyUrl: Uri.parse('https://platform.openai.com/api-keys'),
    billingUrl: Uri.parse(
      'https://platform.openai.com/settings/organization/billing/overview',
    ),
    keyHint: 'sk-…',
    defaultModel: 'gpt-6.2-sol',
    // OpenAI, an American company with models of its own.
    isOfferedInChina: false,
  ),
  ProviderInfo(
    id: 'gemini',
    name: 'Google Gemini',
    summary: 'Reads images, sound, video and long documents.',
    baseUrl: Uri.parse('https://generativelanguage.googleapis.com/v1beta'),
    wire: WireFormat.gemini,
    auth: const [AuthMethod.apiKey],
    keyUrl: Uri.parse('https://aistudio.google.com/api-keys'),
    billingUrl: Uri.parse('https://aistudio.google.com/billing'),
    keyHint: 'AIza…',
    isFreeToTry: true,
    defaultModel: 'gemini-3.8-flash',
    // Google, an American company with models of its own.
    isOfferedInChina: false,
  ),
  ProviderInfo(
    id: 'xai',
    name: 'xAI',
    summary: 'The makers of Grok.',
    baseUrl: Uri.parse('https://api.x.ai/v1'),
    wire: WireFormat.openAiResponses,
    auth: const [AuthMethod.apiKey],
    keyUrl: Uri.parse('https://console.x.ai/'),
    billingUrl: Uri.parse('https://console.x.ai/team/default/billing'),
    keyHint: 'xai-…',
    defaultModel: 'grok-4.7',
    // xAI, an American company with models of its own.
    isOfferedInChina: false,
  ),
  ProviderInfo(
    id: 'deepseek',
    name: 'DeepSeek',
    summary: 'Capable open models at a low price.',
    baseUrl: Uri.parse('https://api.deepseek.com'),
    wire: WireFormat.openAiChat,
    auth: const [AuthMethod.apiKey],
    keyUrl: Uri.parse('https://platform.deepseek.com/api_keys'),
    billingUrl: Uri.parse('https://platform.deepseek.com/top_up'),
    keyHint: 'sk-…',
    defaultModel: 'deepseek-flash',
  ),
  ProviderInfo(
    id: 'groq',
    name: 'Groq',
    summary: 'Open models that answer very fast.',
    baseUrl: Uri.parse('https://api.groq.com/openai/v1'),
    wire: WireFormat.openAiChat,
    auth: const [AuthMethod.apiKey],
    keyUrl: Uri.parse('https://console.groq.com/keys'),
    billingUrl: Uri.parse('https://console.groq.com/settings/billing'),
    keyHint: 'gsk_…',
    isFreeToTry: true,
    defaultModel: 'openai/gpt-oss-120b',
  ),
  ProviderInfo(
    id: 'mistral',
    name: 'Mistral',
    summary: 'European models with strong language coverage.',
    baseUrl: Uri.parse('https://api.mistral.ai/v1'),
    wire: WireFormat.openAiChat,
    auth: const [AuthMethod.apiKey],
    keyUrl: Uri.parse('https://console.mistral.ai/api-keys'),
    billingUrl: Uri.parse('https://admin.mistral.ai/organization/billing'),
    defaultModel: 'mistral-large-4',
  ),
  ProviderInfo(
    id: 'ollama-cloud',
    name: 'Ollama Cloud',
    summary: 'Open models hosted by Ollama.',
    baseUrl: Uri.parse('https://ollama.com/v1'),
    wire: WireFormat.openAiChat,
    auth: const [AuthMethod.apiKey],
    keyUrl: Uri.parse('https://ollama.com/settings/keys'),
    billingUrl: Uri.parse('https://ollama.com/settings/billing'),
    defaultModel: 'deepseek-v4.1-flash',
  ),
  ProviderInfo(
    id: 'bedrock',
    name: 'Amazon Bedrock',
    summary: 'Claude and other models through your AWS account.',
    baseUrl: bedrockEndpoint('us-east-1'),
    wire: WireFormat.bedrock,
    auth: const [AuthMethod.apiKey, AuthMethod.awsKeys],
    keyUrl: Uri.parse('https://console.aws.amazon.com/bedrock/'),
    billingUrl: Uri.parse('https://console.aws.amazon.com/billing/'),
    defaultModel: 'global.anthropic.claude-sonnet-5-6',
    // Amazon, which sells above all the models of Anthropic.
    isOfferedInChina: false,
  ),
  ProviderInfo(
    id: 'ollama',
    name: 'Ollama',
    summary: 'Models on a computer in your own network. Nothing leaves it.',
    baseUrl: Uri.parse('http://localhost:11434/v1'),
    wire: WireFormat.openAiChat,
    auth: const [AuthMethod.none],
    isLocal: true,
  ),
]);

/// The phone itself, for one whose maker has built in a model.
ProviderInfo phoneProviderInfo(PhoneModelState state) => ProviderInfo(
  id: phoneProviderId,
  name: state.name,
  summary: 'The model built into this phone. Nothing leaves it.',
  baseUrl: Uri(scheme: 'phone', host: 'built-in'),
  wire: WireFormat.phone,
  auth: const [AuthMethod.none],
  defaultModel: state.id,
  isLocal: true,
  isFreeToTry: true,
);

/// The phone itself, for the open models among [models] that the app runs.
ProviderInfo downloadedProviderInfo(List<PhoneModelState> models) =>
    ProviderInfo(
      id: downloadedProviderId,
      name: 'Models on this phone',
      summary:
          'Open models that you download once. They answer on the phone, and '
          'nothing leaves it.',
      baseUrl: Uri(scheme: 'phone', host: 'downloaded'),
      wire: WireFormat.phone,
      auth: const [AuthMethod.none],
      // The best of those that are here.
      defaultModel:
          (models
                      .where(
                        (model) => model.readiness == PhoneModelReadiness.ready,
                      )
                      .firstOrNull ??
                  models.first)
              .id,
      isLocal: true,
      isFreeToTry: true,
    );

/// Whether the model [id], as somebody who sells the models of others names it,
/// comes from a company that is not offered in mainland China, see
/// [ProviderInfo.isOfferedInChina]. OpenRouter calls such a model
/// `anthropic/…`, and Ollama and Groq call open ones `gemma…` or `gpt-oss…`.
bool isModelNotOfferedInChina(String id) => _notInChina.hasMatch(id);

final RegExp _notInChina = RegExp(
  r'^~?(openai|anthropic|google|x-ai|xai|amazon)/|'
  r'(^|[/.:~-])(gpt|chatgpt|claude|gemini|gemma|grok|nova)(?![a-z])',
  caseSensitive: false,
);

/// Where Amazon Bedrock answers in [region], such as `eu-central-1`.
Uri bedrockEndpoint(String region) =>
    Uri.parse('https://bedrock-runtime.$region.amazonaws.com');

/// The region an address of Amazon Bedrock is in, or null for any other
/// address.
String? bedrockRegionOf(Uri url) =>
    RegExp(r'^bedrock[a-z-]*\.([a-z0-9-]+)\.amazonaws\.com$')
        .firstMatch(url.host)
        ?.group(1);

/// Whether [text] is spelled like a region of AWS, such as `us-gov-west-1`.
bool isAwsRegion(String text) =>
    RegExp(r'^[a-z]{2}(?:-[a-z]{2,20}){1,2}-\d{1,2}$').hasMatch(text);
