import 'dart:async';

import 'package:fc_client/fc_client.dart' show ModelMenu, ModelOption;
import 'package:fc_design/fc_design.dart';
import 'package:fc_llm/fc_llm.dart' show phoneProviderId;
import 'package:flutter/widgets.dart';

import '../../app/parts/model_sheet.dart';
import '../../app/parts/models/model_consent.dart';
import '../../app/parts/models/model_rows.dart';
import '../../app/parts/models/model_shelf.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'account_facts.dart';
import 'choose_model.dart';

/// The models of the account: a few good ones, and the way to all of them. The
/// checked one is the default of the agents.
class AccountModels extends ConsumerWidget {
  const AccountModels({
    required this.account,
    required this.models,
    required this.isAsking,
    required this.onAsk,
    super.key,
  });

  final ProviderView account;
  final List<ModelInfo> models;
  final bool isAsking;
  final VoidCallback onAsk;

  /// As many are shown without another list.
  static const int _few = 6;

  /// Fewer good ones than that are filled up with the first of the list.
  static const int _shown = 4;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final phone = ref.watch(thisPhoneProvider);
    final chosen = phone.accounts.models.watch(context).model;
    final menu = menuOf(account, models, used: chosen);
    final shelf = ModelShelf.of(menu);
    final all = shelf.accounts.firstOrNull?.models ?? const <ShelfModel>[];
    void use(ModelOption option) {
      final model = ModelRef.tryParse(option.id);
      if (model == null) return;
      unawaited(
        saveModels(
          context,
          phone,
          (now) => now.using(model),
          done: words.accountsDefaultSaved,
        ),
      );
    }

    void showAll() => unawaited(
      showModelList(
        context,
        title: account.name,
        menu: menu,
        modelId: chosen?.toString(),
        provider: chosen?.provider,
        onModel: use,
      ),
    );

    if (all.isEmpty) {
      return FcSection(
        header: words.accountsModels,
        children: [
          FcRow(title: words.accountsNoModels, icon: FcIcon.model),
          FcButtonRow(
            label: words.accountsLookForModels,
            icon: FcIcon.retry,
            busy: isAsking,
            onPressed: onAsk,
          ),
        ],
      );
    }
    final used = all.where((model) => model.option.id == '$chosen').firstOrNull;
    final shown = all.length <= _few
        ? ModelShelf.inOrder(all)
        : {
            ?used,
            ...shelf.picks(used: used),
            ...ModelShelf.inOrder(all),
          }.take(_shown);
    return FcSection(
      header: words.accountsModels,
      trailing: FcIconButton(
        icon: FcIcon.retry,
        label: words.accountsLookForModels,
        size: FcButtonSize.small,
        busy: isAsking,
        onPressed: onAsk,
      ),
      footer: used == null ? words.accountsModelsTap : words.accountsModelsText,
      children: [
        for (final model in shown)
          ModelRow(
            key: ValueKey(model.option.id),
            model: model,
            isChosen: model == used,
            // One company has one sign, which is on top of the page.
            hasMark: model.maker != null,
            onTap: () async {
              if (await agreesTo(context, model.option) && context.mounted) {
                use(model.option);
              }
            },
          ),
        if (all.length > _few)
          ModelsRow(
            title: words.pickModelAll,
            count: all.length,
            onTap: showAll,
          )
        // The phone has the one that is there.
        else if (account.id != phoneProviderId)
          FcRow(title: words.pickModelByName, onTap: showAll),
      ],
    );
  }
}

/// [models] as the lists of the app take them. They come from the account
/// itself, so they are also there while the agents of the phone rest. [used] is
/// among them if it is of this account, also when that does not list it.
ModelMenu menuOf(
  ProviderView account,
  List<ModelInfo> models, {
  ModelRef? used,
}) => ModelMenu(
  options: [
    if (used != null &&
        used.provider == account.id &&
        models.isNotEmpty &&
        models.every((info) => info.ref != used))
      ModelOption(
        id: '$used',
        name: used.model,
        provider: account.id,
        providerName: account.name,
        isListed: false,
      ),
    for (final info in models)
      ModelOption(
        id: '${info.ref}',
        name: info.name ?? info.ref.model,
        provider: account.id,
        providerName: account.name,
        seesImages: info.supportsImages,
        contextWindow: info.isEstimate ? null : info.contextWindow,
        price: switch (info.price) {
          final price? => (input: price.input, output: price.output),
          null => null,
        },
        trainsOnChats: info.trainsOnChats,
      ),
  ],
);
