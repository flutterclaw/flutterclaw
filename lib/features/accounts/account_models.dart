import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/model_sheet.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'account_facts.dart';
import 'choose_model.dart';
import 'model_words.dart';

/// The models of the account. The checked one is the default of the agents.
class AccountModels extends ConsumerStatefulWidget {
  const AccountModels({
    required this.account,
    required this.models,
    required this.query,
    required this.isAsking,
    required this.onAsk,
    super.key,
  });

  final ProviderView account;
  final List<ModelInfo> models;
  final TextEditingController query;
  final bool isAsking;
  final VoidCallback onAsk;

  @override
  ConsumerState<AccountModels> createState() => _AccountModelsState();
}

class _AccountModelsState extends ConsumerState<AccountModels> {
  List<ModelInfo> _found() {
    final query = widget.query.text.toLowerCase().trim().split(' ');
    return [
      for (final model in widget.models)
        if (query.every(
          '${model.name ?? ''} ${model.ref.model}'.toLowerCase().contains,
        ))
          model,
    ];
  }

  /// The model with the name that was [typed], unless the list has it. Companies
  /// have models that they do not list, or not yet.
  ModelRef? _typedModel(String typed) {
    final id = widget.account.id;
    final name = typed.startsWith('$id/')
        ? typed.substring(id.length + 1)
        : typed;
    if (name.isEmpty || name.contains(RegExp(r'\s'))) return null;
    final isListed = widget.models.any(
      (info) => {
        info.ref.model,
        info.name,
      }.any((listed) => listed?.toLowerCase() == name.toLowerCase()),
    );
    return isListed ? null : ModelRef(id, name);
  }

  void _use(ModelRef model) => unawaited(
    saveModels(
      context,
      ref.read(thisPhoneProvider),
      (now) => now.using(model),
      done: context.words.accountsDefaultSaved,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final accounts = ref.watch(thisPhoneProvider).accounts;
    final chosen = accounts.models.watch(context);
    final found = _found();
    final typed = widget.query.text.trim();
    final typedModel = _typedModel(typed);
    final ask = FcIconButton(
      icon: FcIcon.retry,
      label: words.accountsLookForModels,
      size: FcButtonSize.small,
      busy: widget.isAsking,
      onPressed: widget.onAsk,
    );
    final margin = FcWidth.of(context).margin;
    return FcSliverGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(margin, FcSpace.x4, margin, 0),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: FcSpace.form),
                child: FcSearchField(
                  hint: words.pickModelHint,
                  controller: widget.query,
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ),
          ),
        ),
        if (found.isEmpty && typed.isNotEmpty)
          SliverToBoxAdapter(
            child: FcEmpty(
              icon: FcIcon.search,
              title: words.pickModelNone(typed),
            ),
          )
        else if (found.isEmpty)
          SliverToBoxAdapter(
            child: FcSection(
              header: words.accountsModels,
              children: [
                FcRow(title: words.accountsNoModels, icon: FcIcon.model),
                FcButtonRow(
                  label: words.accountsLookForModels,
                  icon: FcIcon.retry,
                  busy: widget.isAsking,
                  onPressed: widget.onAsk,
                ),
              ],
            ),
          )
        else
          FcSliverSection(
            header: words.accountsModels,
            trailing: ask,
            footer: words.accountsModelsText,
            itemCount: found.length,
            itemBuilder: (context, index) {
              final model = found[index];
              return FcCheckRow.single(
                key: ValueKey(model.ref),
                title: words.modelTitle(model.ref, model),
                subtitle: words.modelFacts(model),
                selected: chosen.model == model.ref,
                onTap: () => _use(model.ref),
              );
            },
          ),
        if (typedModel != null)
          SliverToBoxAdapter(
            child: FcSection(
              children: [
                TypedModelRow(
                  name: typedModel.model,
                  company: widget.account.name,
                  onTap: () => _use(typedModel),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
