import 'package:fc_llm/fc_llm.dart' show downloadedProviderId, phoneProviderId;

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

  /// The AI that the maker of the phone has built in.
  bool get isBuiltIn => id == phoneProviderId;

  /// The models that the user has downloaded, or can download.
  bool get isDownloaded => id == downloadedProviderId;

  /// Nothing leaves the phone for it.
  bool get isOnPhone => isBuiltIn || isDownloaded;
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
  'opencode-go' => const Company._(
    'opencode-go',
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

/// What [company] is called where one signs in to it. The name of the plan says
/// what a connected account is.
String signInNameOf(ProviderView company) =>
    company.id == 'chatgpt' ? 'ChatGPT' : company.name;

/// The names somebody is likely to know who has never connected an AI. Those
/// that are not offered are passed over, so that the list may name any.
const _wellKnown = ['gemini', 'openai', 'anthropic', 'deepseek'];

/// Who is offered to somebody who has nothing connected yet: the one without a
/// key to copy that is free to try, and a few more. Of the others, a ChatGPT
/// plan comes first, which many have already and sign in to without a key, and
/// stands for OpenAI as well. Then come those that are free to try. A program on
/// one's own computer is never one of them.
({ProviderView? easiest, List<ProviderView> others}) suggestedCompanies(
  List<ProviderView> all,
) {
  final offered = [
    for (final company in all)
      if (!company.isCustom && !company.auth.contains(ProviderAuth.none))
        company,
  ];
  final easiest = offered
      .where((company) => canSignIn(company) && company.isFreeToTry)
      .firstOrNull;
  final pair = planAndKeyOf(offered);
  final rest = [
    for (final company in offered)
      if (company.id != easiest?.id && company.id != pair?.byKey.id) company,
  ];
  final known = [
    for (final id in _wellKnown)
      ...rest.where((company) => companyOf(company.id).id == id),
  ];
  // Where few of the names are offered, what is free to try fills their places.
  final few = {
    ?pair?.plan,
    ...known,
    ...rest.where((company) => company.isFreeToTry),
  }.take(3).toList();
  return (
    easiest: easiest,
    others: [
      ?pair?.plan,
      ...few.where((company) => company.isFreeToTry),
      ...few.where(
        (company) => !company.isFreeToTry && company.id != pair?.plan.id,
      ),
    ],
  );
}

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
        phoneProviderId => accountsAboutBuiltIn,
        downloadedProviderId => accountsAboutOpenModels,
        'opencode-go' => accountsAboutOpencode,
        // In English, for a company that is newer than these words.
        _ => company.summary,
      };

  /// The one entry for everything that answers on the phone, when it has a model
  /// built in and can also download others. It names both.
  String onPhoneSummary(ProviderView builtIn, ProviderView downloaded) =>
      '${builtIn.name} · ${companySummary(downloaded)}';

  /// For somebody choosing their first one: whose it is, what it costs and what
  /// it takes to connect it.
  String companyInShort(ProviderView company) {
    final id = companyOf(company.id).id;
    if (id == phoneProviderId) return accountsBuiltInInShort;
    if (id == 'chatgpt') return '$accountsPlanShort · $accountsNoKeyToCopy';
    return [
      if (id == 'openai') accountsMakersChatgpt,
      if (id == 'anthropic') accountsMakersClaude,
      if (company.isFreeToTry)
        accountsFreeShort
      else if (companyOf(id).billing == Billing.byUse)
        accountsPaidByUse
      else if (companyOf(id).billing == Billing.credit)
        accountsPaidByCredit,
      canSignIn(company) ? accountsNoKeyToCopy : accountsNeedsKey,
    ].join(' · ');
  }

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
