import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'account_facts.dart';

/// How a company is paid for what the agents use.
enum Billing { byUse, credit, freeWithinLimits, plan, aws, unknown }

/// What the screens know about a company beyond what this phone reports.
final class Company {
  const Company._(
    this.id, {
    this.billing = Billing.unknown,
    this.isStrict = false,
    this.answersCheck = false,
  });

  final String id;

  final Billing billing;

  /// All its keys start the same way, so another start cannot be one.
  final bool isStrict;

  /// A check of the account asks one of its models for a word, because nothing
  /// else shows whether it works. Such a check sees an empty balance as well.
  final bool answersCheck;

  bool get isAws => id == 'bedrock';
}

/// The company with [id]. One that is not known has no special traits.
Company companyOf(String id) => switch (id) {
  'openrouter' => const Company._(
    'openrouter',
    billing: Billing.credit,
    isStrict: true,
  ),
  'nous' => const Company._(
    'nous',
    billing: Billing.credit,
    answersCheck: true,
  ),
  'chatgpt' => const Company._('chatgpt', billing: Billing.plan),
  'anthropic' => const Company._(
    'anthropic',
    billing: Billing.byUse,
    isStrict: true,
  ),
  'openai' => const Company._('openai', billing: Billing.byUse, isStrict: true),
  // Google is changing how its keys start, so no start is demanded.
  'gemini' ||
  'google' => const Company._('gemini', billing: Billing.freeWithinLimits),
  'groq' => const Company._(
    'groq',
    billing: Billing.freeWithinLimits,
    isStrict: true,
  ),
  'xai' => const Company._('xai', billing: Billing.credit, isStrict: true),
  'deepseek' => const Company._(
    'deepseek',
    billing: Billing.credit,
    isStrict: true,
  ),
  'mistral' => const Company._('mistral', billing: Billing.byUse),
  'ollama-cloud' => const Company._(
    'ollama-cloud',
    billing: Billing.plan,
    answersCheck: true,
  ),
  'bedrock' => const Company._(
    'bedrock',
    billing: Billing.aws,
    answersCheck: true,
  ),
  _ => Company._(id),
};

/// A ChatGPT plan and a key of OpenAI, which are one company to whoever has
/// neither connected. They then share one entry and one page, where signing in
/// comes first. Null once one of them is connected, or where the plan is not
/// offered.
({ProviderView plan, ProviderView byKey})? planAndKeyOf(
  Iterable<ProviderView> all,
) {
  final plan = all.where((view) => view.id == 'chatgpt').firstOrNull;
  final byKey = all.where((view) => view.id == 'openai').firstOrNull;
  if (plan == null || byKey == null || !canSignIn(plan)) return null;
  if (plan.isConfigured || byKey.isConfigured) return null;
  return (plan: plan, byKey: byKey);
}

/// What the button of the sign-in calls [company].
String signInNameOf(ProviderView company) =>
    company.id == 'chatgpt' ? 'ChatGPT' : company.name;

/// The characters every key of [company] starts with. Null where that varies.
String? keyStartOf(ProviderView company) => companyOf(company.id).isStrict
    ? company.keyHint?.replaceAll('…', '')
    : null;

extension CompanyWords on Words {
  /// One line for somebody who has never heard of [company].
  String? companySummary(ProviderView company) =>
      switch (companyOf(company.id).id) {
        'openrouter' => accountsAboutOpenrouter,
        'nous' => accountsAboutNous,
        'chatgpt' => accountsAboutChatgpt,
        'anthropic' => accountsAboutAnthropic,
        'openai' => accountsAboutOpenai,
        'gemini' => accountsAboutGemini,
        'xai' => accountsAboutXai,
        'deepseek' => accountsAboutDeepseek,
        'groq' => accountsAboutGroq,
        'mistral' => accountsAboutMistral,
        'ollama-cloud' => accountsAboutOllamaCloud,
        'bedrock' => accountsAboutBedrock,
        'ollama' => accountsAboutOllama,
        // In English, for a company that is newer than these words.
        _ => company.summary,
      };

  /// Who pays what, for somebody who is about to connect [company].
  String companyCost(String id, String company) =>
      switch ((id, companyOf(id).billing)) {
        ('anthropic', _) => accountsCostAnthropic,
        ('openai', _) => accountsCostOpenai,
        ('openrouter', _) => accountsCostOpenrouter,
        (_, Billing.byUse) => accountsCostByUse(company),
        (_, Billing.credit) => accountsCostCredit(company),
        (_, Billing.freeWithinLimits) => accountsCostFree(company),
        (_, Billing.plan) => accountsCostPlan,
        (_, Billing.aws) => accountsCostAws,
        (_, Billing.unknown) => accountsCostUnknown(company),
      };
}
