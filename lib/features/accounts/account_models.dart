import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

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
    required this.models,
    required this.query,
    required this.isAsking,
    required this.onAsk,
    super.key,
  });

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

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final accounts = ref.watch(thisPhoneProvider).accounts;
    final chosen = accounts.models.watch(context);
    final found = _found();
    final ask = FcIconButton(
      icon: FcIcon.retry,
      label: words.accountsLookForModels,
      size: FcButtonSize.small,
      busy: widget.isAsking,
      onPressed: widget.onAsk,
    );
    if (widget.models.isEmpty) {
      return SliverToBoxAdapter(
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
      );
    }
    final margin = FcWidth.of(context).margin;
    return SliverMainAxisGroup(
      slivers: [
        if (widget.models.length > 8)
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
        if (found.isEmpty)
          SliverToBoxAdapter(
            child: FcEmpty(
              icon: FcIcon.search,
              title: words.pickModelNone(widget.query.text.trim()),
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
                onTap: () => unawaited(
                  saveModels(
                    context,
                    accounts,
                    (now) => now.using(model.ref),
                    done: words.accountsDefaultSaved,
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}
