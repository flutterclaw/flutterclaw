import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/mark.dart';
import '../../app/parts/phone_gate.dart';
import '../../app/parts/stand_ins.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'account_facts.dart';
import 'choose_model.dart';
import 'health_words.dart';
import 'media_choices.dart';
import 'model_card.dart';
import 'model_words.dart';

/// The companies whose models the phone uses, and the usual model.
class AccountsPage extends StatelessWidget {
  const AccountsPage({super.key});

  @override
  Widget build(BuildContext context) =>
      PhoneGate(title: context.words.accountsTitle, child: const _Accounts());
}

class _Accounts extends ConsumerWidget {
  const _Accounts();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final accounts = ref.watch(thisPhoneProvider).accounts;
    final all = accounts.all.watch(context);
    final models = accounts.models.watch(context);
    final connected = [
      for (final account in all)
        if (account.isConfigured) account,
    ];
    // Those that are off come last. A company that is not connected is only in
    // the list to choose from.
    final shown = [
      ...connected,
      for (final account in all)
        if (account.isCustom && !account.isConfigured) account,
    ];
    void add() => context.cover(const AddAccountCover());
    if (shown.isEmpty) {
      return FcPage(
        title: words.accountsTitle,
        grouped: true,
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: FcEmpty(
                art: const _Companies(),
                title: words.accountsEmpty,
                text: words.accountsEmptyText,
                action: words.accountsAdd,
                onAction: add,
              ),
            ),
          ),
        ],
      );
    }
    return FcPage(
      title: words.accountsTitle,
      grouped: true,
      slivers: [
        SliverToBoxAdapter(
          child: _DefaultProblem(models: models, accounts: all),
        ),
        if (connected.isNotEmpty) ...[
          SliverToBoxAdapter(child: _Default(models: models)),
          if (models.model != null)
            SliverToBoxAdapter(child: _Fallbacks(models: models)),
        ],
        FcSliverSection(
          header: words.accountsConnected,
          itemCount: shown.length + 1,
          itemBuilder: (context, index) => index == shown.length
              ? FcButtonRow(
                  label: words.accountsAdd,
                  icon: FcIcon.add,
                  onPressed: add,
                )
              : _AccountRow(shown[index]),
        ),
        if (connected.isNotEmpty)
          const SliverToBoxAdapter(child: MediaChoices()),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }
}

/// What is wrong with the account of the default model, and the way to it.
class _DefaultProblem extends StatelessWidget {
  const _DefaultProblem({required this.models, required this.accounts});

  final DefaultModels models;
  final List<ProviderView> accounts;

  @override
  Widget build(BuildContext context) {
    final model = models.model;
    if (model == null) return const SizedBox.shrink();
    final account = accounts
        .where((view) => view.id == model.provider)
        .firstOrNull;
    final words = context.words;
    final text = words.defaultProblem(
      account == null ? AccountHealth.notConnected : healthOf(account),
      account?.name ?? model.provider,
    );
    if (text == null) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        FcWidth.of(context).margin,
        FcSpace.x4,
        FcWidth.of(context).margin,
        0,
      ),
      child: FcBanner(
        tone: FcTone.danger,
        text: text,
        action: account == null ? null : words.accountsFix,
        onAction: account == null
            ? null
            : () => context.open(AccountSpot(account.id)),
      ),
    );
  }
}

class _Default extends ConsumerWidget {
  const _Default({required this.models});

  final DefaultModels models;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final phone = ref.watch(thisPhoneProvider);
    final apart = [
      for (final agent in phone.agents.all.watch(context))
        if (agent.model != null) agent,
    ].length;
    void choose() => unawaited(
      chooseModel(
        context,
        ref,
        chosen: models.model,
        onChosen: (model) => unawaited(
          saveModels(
            context,
            phone,
            (now) => now.using(model),
            done: words.accountsDefaultSaved,
          ),
        ),
      ),
    );
    return FcSection(
      header: words.accountsDefault,
      footer: apart == 0
          ? words.accountsDefaultText
          : words.accountsDefaultOthers(apart),
      children: [
        if (models.model case final model?)
          ModelCard(model: model, onTap: choose)
        else
          FcRow(
            title: words.accountsChoose,
            icon: FcIcon.model,
            iconTone: FcTone.needsYou,
            onTap: choose,
          ),
      ],
    );
  }
}

/// The models that answer when the default one does not, in the order they are
/// tried.
class _Fallbacks extends ConsumerWidget {
  const _Fallbacks({required this.models});

  final DefaultModels models;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final phone = ref.watch(thisPhoneProvider);
    final fallbacks = models.fallbacks ?? const <ModelRef>[];
    void decide(List<ModelRef>? chosen) => unawaited(
      saveModels(
        context,
        phone,
        (now) => now.fallingBack(chosen),
        done: words.accountsFallbacksSaved,
      ),
    );
    return StandInSection(
      header: words.accountsFallbacks,
      models: models.fallbacks,
      addLabel: words.accountsFallbackAdd,
      onAuto: () => decide(null),
      onNever: () => decide(const []),
      rows: [
        for (final (index, model) in fallbacks.indexed)
          _FallbackRow(
            key: ValueKey(model),
            model: model,
            models: models,
            isFirst: index == 0,
            isLast: index == fallbacks.length - 1,
          ),
      ],
      onAdd: () => unawaited(
        chooseModel(
          context,
          ref,
          chosen: null,
          onChosen: (model) {
            final now = phone.accounts.models.value;
            if (identical(now.withFallback(model), now)) {
              showFcNotice(context, words.accountsFallbackThere);
              return;
            }
            unawaited(
              saveModels(context, phone, (now) => now.withFallback(model)),
            );
          },
        ),
      ),
    );
  }
}

class _FallbackRow extends ConsumerWidget {
  const _FallbackRow({
    required this.model,
    required this.models,
    required this.isFirst,
    required this.isLast,
    super.key,
  });

  final ModelRef model;
  final DefaultModels models;
  final bool isFirst;
  final bool isLast;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final phone = ref.watch(thisPhoneProvider);
    final company = companyName(context, ref, model.provider);
    final account = phone.accounts.all
        .watch(context)
        .where((view) => view.id == model.provider)
        .firstOrNull;
    final health = account == null
        ? AccountHealth.notConnected
        : healthOf(account);
    final isBroken = health != AccountHealth.connected;
    void save(DefaultModels Function(DefaultModels) change, [String? done]) =>
        unawaited(saveModels(context, phone, change, done: done));
    final remove = FcAction(
      label: words.appRemove,
      icon: FcIcon.delete,
      destructive: true,
      section: 1,
      onSelected: () =>
          save((now) => now.without(model), words.accountsFallbackRemoved),
    );
    final actions = [
      FcAction(
        label: words.accountsMakeDefault,
        icon: FcIcon.star,
        onSelected: () =>
            save((now) => now.promoting(model), words.accountsDefaultSaved),
      ),
      if (!isFirst)
        FcAction(
          label: words.accountsMoveUp,
          icon: FcIcon.moveUp,
          onSelected: () => save((now) => now.shifted(model, -1)),
        ),
      if (!isLast)
        FcAction(
          label: words.accountsMoveDown,
          icon: FcIcon.down,
          onSelected: () => save((now) => now.shifted(model, 1)),
        ),
      remove,
    ];
    return ModelFacts(
      model: model,
      builder: (context, info) => FcSwipe(
        trailing: [remove],
        child: FcRow(
          leading: Mark.provider(model.provider, name: company),
          title: words.modelTitle(model, info),
          subtitle: isBroken
              ? '$company · ${words.accountState(health)}'
              : company,
          subtitleTone: isBroken ? FcTone.danger : null,
          menu: actions,
          trailing: FcIconButton(
            icon: FcIcon.more,
            quiet: true,
            label: words.accountsFallbackMore(words.modelTitle(model, info)),
            menu: actions,
            onPressed: null,
          ),
        ),
      ),
    );
  }
}

class _AccountRow extends ConsumerWidget {
  const _AccountRow(this.account);

  final ProviderView account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final health = healthOf(account);
    final spot = AccountSpot(account.id);
    return FcRow(
      leading: Mark.provider(account.id, name: account.name),
      title: account.name,
      subtitle: health == AccountHealth.connected
          ? words.accountsConnectedWith(account.modelCount)
          : words.accountState(health),
      subtitleTone: toneOf(health),
      selected: context.showsBeside(spot),
      onTap: () => context.open(spot),
    );
  }
}

/// A few well-known marks, for a page that has nothing else to show yet.
class _Companies extends ConsumerWidget {
  const _Companies();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isInChina = ref
        .watch(thisPhoneProvider)
        .accounts
        .isInMainlandChina
        .watch(context);
    return ExcludeSemantics(
      child: Wrap(
        spacing: FcSpace.x3,
        children: [
          for (final (id, name)
              in isInChina
                  ? const [
                      ('openrouter', 'OpenRouter'),
                      ('deepseek', 'DeepSeek'),
                      ('groq', 'Groq'),
                      ('ollama', 'Ollama'),
                    ]
                  : const [
                      ('openrouter', 'OpenRouter'),
                      ('anthropic', 'Anthropic'),
                      ('openai', 'OpenAI'),
                      ('gemini', 'Google'),
                    ])
            Mark.provider(id, name: name, size: FcSpace.x12),
        ],
      ),
    );
  }
}
