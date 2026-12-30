import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/mark.dart';
import '../../app/parts/stand_ins.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'account_facts.dart';
import 'choose_model.dart';
import 'health_words.dart';
import 'model_card.dart';
import 'model_words.dart';

/// What is wrong with the first of the models that take over and cannot.
String? brokenFallback(
  BuildContext context,
  DefaultModels models,
  List<ProviderView> accounts,
) {
  final words = context.words;
  for (final model in models.fallbacks ?? const <ModelRef>[]) {
    final account = accounts
        .where((view) => view.id == model.provider)
        .firstOrNull;
    final health = account == null
        ? AccountHealth.notConnected
        : healthOf(account);
    if (health != AccountHealth.connected) {
      return '${account?.name ?? model.provider}: ${words.accountState(health)}';
    }
  }
  return null;
}

/// The models that answer when the default one does not, in the order they are
/// tried.
class Fallbacks extends ConsumerWidget {
  const Fallbacks({required this.models, super.key});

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
