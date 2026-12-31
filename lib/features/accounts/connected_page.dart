import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/mark.dart';
import '../../app/parts/page_head.dart' show Inset;
import '../../app/parts/step_header.dart';
import '../../app/services/app_services.dart';
import '../../app/start_chat.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'account_facts.dart';
import 'choose_model.dart';
import 'companies.dart';
import 'context_window.dart';
import 'free_model.dart';
import 'missing_models.dart';
import 'model_card.dart';
import 'model_words.dart';

/// The last step: it works, this is what the agents think with, and on we go.
/// In the first start the model is only named. Its price for so much text and
/// what else it can do are on the page of the account.
class ConnectedPage extends ConsumerWidget {
  const ConnectedPage({
    required this.providerId,
    required this.onClose,
    this.swapped,
    super.key,
  });

  final String providerId;

  /// The models that it does not have at its new address.
  final SwappedModels? swapped;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ModelsOfAccount(
    providerId: providerId,
    builder: (context, offered) => _page(context, ref, offered),
  );

  Widget _page(BuildContext context, WidgetRef ref, List<ModelInfo> offered) {
    final words = context.words;
    final phone = ref.watch(thisPhoneProvider);
    final accounts = phone.accounts;
    final models = accounts.models.watch(context);
    final model = models.model;
    // Of those on the phone, it is the model that is new.
    final company = companyOf(providerId).isDownloaded && model != null
        ? words.modelTitle(
            model,
            offered.where((info) => info.ref == model).firstOrNull,
          )
        : companyName(context, ref, providerId);
    final account = accounts.all
        .watch(context)
        .where((view) => view.id == providerId)
        .firstOrNull;
    final isOwnServer = account?.isCustom ?? false;
    // The first start goes on by itself to the next question.
    final isWelcome = AppNavigator.watch(context).place.covers
        .any((cover) => cover is WelcomeCover);
    final free = model == null ? null : freeInsteadOf(model, offered);
    final paysNothing = offered.any(
      (info) => info.ref == model && isFree(info),
    );
    void choose() => unawaited(
      chooseModel(
        context,
        ref,
        chosen: model,
        onChosen: (next) =>
            unawaited(saveModels(context, phone, (now) => now.using(next))),
      ),
    );
    final ready = isWelcome
        ? words.accountsReadyAssistant
        : words.accountsReady;
    final isStill = model != null && model.provider != providerId;
    final offer = free == null
        ? null
        : FcRow(
            title: words.accountsUseFree,
            subtitle: words.accountsUseFreeText(
              words.modelTitle(free.ref, free),
            ),
            icon: FcIcon.model,
            onTap: () => unawaited(
              saveModels(
                context,
                phone,
                (now) => now.using(free.ref),
                done: words.accountsDefaultSaved,
              ),
            ),
          );
    return FcPage(
      title: '',
      grouped: true,
      leading: FcBarItem(
        id: 'close',
        label: words.appClose,
        icon: FcIcon.close,
        onPressed: onClose,
      ),
      bottom: BottomAction(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FcButton(
              label: isWelcome
                  ? words.accountsContinue
                  : words.accountsStartChatting,
              size: FcButtonSize.large,
              expand: true,
              onPressed: isWelcome ? onClose : () => startChat(context, ref),
            ),
            if (!isWelcome) ...[
              const SizedBox(height: FcSpace.x1),
              FcButton(
                label: words.appDone,
                kind: FcButtonKind.plain,
                onPressed: onClose,
              ),
            ],
          ],
        ),
      ),
      slivers: [
        SliverToBoxAdapter(
          child: Semantics(
            liveRegion: true,
            child: StepHeader(
              name: company,
              art: _Arrived(providerId: providerId, name: company),
              title: words.accountsIsConnected(company),
              text: switch (companyOf(providerId).billing) {
                // A server that was taken by its whole address may list none.
                // The count is known at once; the list may still be on its way.
                _ when isOwnServer && account?.modelCount == 0 =>
                  words.accountsNoModels,
                _ when paysNothing => ready,
                _ when free != null => words.accountsNeedsCreditOrFree,
                Billing.credit || Billing.byUse => words.accountsNeedsCredit,
                _ => ready,
              },
            ),
          ),
        ),
        if (swapped case SwappedModels(:final gone, :final next))
          SliverToBoxAdapter(
            child: Inset(
              top: FcSpace.x4,
              child: FcBanner(
                tone: FcTone.info,
                text: gone.length == 1
                    ? words.accountsSwappedOne(gone.first.model, next.model)
                    : words.accountsSwapped(gone.length, next.model),
              ),
            ),
          ),
        // It saves money, so it comes before what is in use.
        if (isWelcome && offer != null)
          SliverToBoxAdapter(child: FcSection(children: [offer])),
        SliverToBoxAdapter(
          child: FcSection(
            header: switch ((isWelcome, isStill)) {
              (true, false) => words.accountsThinksWith,
              (true, true) => words.accountsStillThinksWith,
              (false, false) => words.accountsAgentsUse,
              (false, true) => words.accountsAgentsStillUse,
            },
            footer: isStill
                ? words.accountsSwitchText(company)
                : isWelcome
                ? words.accountsChangeLaterSettings
                : words.accountsChangeLater,
            children: [
              if (model == null)
                FcRow(
                  title: words.accountsChoose,
                  icon: FcIcon.model,
                  iconTone: FcTone.needsYou,
                  onTap: choose,
                )
              else if (isWelcome)
                _ModelRow(model: model, onTap: choose)
              else
                ModelCard(model: model, onTap: choose),
              if (!isWelcome) ?offer,
            ],
          ),
        ),
        if (isOwnServer && !isWelcome)
          SliverToBoxAdapter(
            child: ContextWindowSection(providerId: providerId),
          ),
      ],
    );
  }
}

/// The model in one line: its name and whose it is.
class _ModelRow extends ConsumerWidget {
  const _ModelRow({required this.model, required this.onTap});

  final ModelRef model;

  /// Chooses another one.
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final company = companyName(context, ref, model.provider);
    return ModelFacts(
      model: model,
      builder: (context, info) => FcRow(
        leading: Mark.provider(model.provider, name: company, size: FcSpace.x8),
        title: words.modelTitle(model, info),
        subtitle: company,
        trailing: ExcludeSemantics(
          child: FcIconView(
            FcIcon.unfold,
            size: arrowSize(context, material: FcSpace.x5),
            color: context.colors.textSecondary,
          ),
        ),
        disclosure: false,
        onTap: onTap,
      ),
    );
  }
}

/// The mark of the company with a check, which arrives with a spring.
class _Arrived extends StatelessWidget {
  const _Arrived({required this.providerId, required this.name});

  final String providerId;
  final String name;

  @override
  Widget build(BuildContext context) {
    final success = context.colors.tone(FcTone.success);
    const size = FcSpace.x12 + FcSpace.x8;
    return SizedBox.square(
      dimension: size + FcSpace.x3,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SpringBuilder(
            value: 1,
            from: 0.7,
            move: FcMove.large,
            child: Mark.provider(providerId, name: name, size: size),
            builder: (context, scale, child) =>
                Transform.scale(scale: scale, child: child),
          ),
          PositionedDirectional(
            end: 0,
            bottom: 0,
            child: SpringBuilder(
              value: 1,
              from: 0,
              move: FcMove.regular,
              builder: (context, scale, child) =>
                  Transform.scale(scale: scale, child: child),
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: success.solid,
                  shape: CircleBorder(
                    side: BorderSide(
                      color: context.colors.groupedPage,
                      width: FcSpace.x1,
                    ),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(FcSpace.x2),
                  child: FcIconView(
                    FcIcon.done,
                    size: FcSpace.x5,
                    color: success.onSolid,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
