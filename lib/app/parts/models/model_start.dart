import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';
import '../mark.dart';
import 'effort_row.dart';
import 'model_about.dart';
import 'model_lists.dart';
import 'model_rows.dart';
import 'model_shelf.dart';
import 'recent_models.dart';

/// The way back to the model that is used when nobody chooses one.
typedef UsualModel = ({ShelfModel? model, bool isChosen, VoidCallback onTap});

/// The first view: the model in use, a few good ones, those used last, and the
/// way to all others. About one screen, however many models there are.
class ModelStart extends StatelessWidget {
  const ModelStart({
    required this.shelf,
    required this.used,
    required this.usedId,
    required this.usual,
    required this.usualId,
    required this.recentIds,
    required this.efforts,
    required this.effort,
    required this.onEffort,
    required this.acts,
    required this.onAccount,
    required this.onAccounts,
    super.key,
  });

  /// So many models need no second list.
  static const int few = 6;

  /// More accounts than that have a list of their own.
  static const int _fewAccounts = 4;

  final ModelShelf shelf;

  /// The one that answers now, and its id also when no list has it. Null when
  /// this is about another matter.
  final ShelfModel? used;
  final String? usedId;
  final UsualModel? usual;

  /// Its id also when no list has it.
  final String? usualId;
  final List<String> recentIds;
  final List<String> efforts;
  final String? effort;
  final ValueChanged<String>? onEffort;
  final ShelfActs acts;
  final ValueChanged<ShelfAccount> onAccount;
  final VoidCallback onAccounts;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final used = this.used;
    final others = shelf.all.where((model) => model != used).toList();
    final isShort = shelf.all.length <= few;
    final picks = isShort ? const <ShelfModel>[] : shelf.picks(used: used);
    final hasManyAccounts = shelf.accounts.length > 1;
    final recent = isShort
        ? const <ShelfModel>[]
        : [
            for (final model in shelf.named(recentIds))
              if (model != used && !picks.contains(model)) model,
          ].take(RecentModels.shown).toList();
    ModelRow row(ShelfModel model, {bool isPick = false}) => ModelRow(
      key: ValueKey(model.key),
      model: model,
      isChosen: false,
      saysCompany: hasManyAccounts,
      saysReason: isPick || isShort,
      isOneOfMany: hasManyAccounts,
      onTap: () => acts.onChoose(model),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_inUse(context) case final rows when rows.isNotEmpty)
          FcSection(header: words.pickModelInUse, children: rows),
        if (picks.isNotEmpty)
          FcSection(
            header: words.pickModelRecommended,
            children: [for (final model in picks) row(model, isPick: true)],
          ),
        if (recent.isNotEmpty)
          FcSection(
            header: words.pickModelRecent,
            children: [for (final model in recent) row(model)],
          ),
        if (isShort)
          if (others.isEmpty)
            const SizedBox.shrink()
          else
            FcSection(
              header: used == null ? null : words.pickModelOthers,
              children: [for (final model in others) row(model)],
            )
        else if (!hasManyAccounts || shelf.accounts.length > _fewAccounts)
          FcSection(
            children: [
              ModelsRow(
                title: words.pickModelAll,
                count: shelf.all.length,
                onTap: hasManyAccounts
                    ? onAccounts
                    : () => onAccount(shelf.accounts.single),
              ),
            ],
          )
        else
          AccountRows(
            header: words.pickModelAll,
            accounts: shelf.accounts,
            onAccount: onAccount,
          ),
      ],
    );
  }

  List<Widget> _inUse(BuildContext context) {
    final words = context.words;
    final used = this.used;
    final usual = this.usual;
    final onEffort = this.onEffort;
    return [
      if (usual != null)
        FcCheckRow.single(
          title: words.pickModelDefault,
          // Its account may be gone.
          subtitle: usual.model?.option.name ?? usualId,
          selected: usual.isChosen,
          onTap: usual.onTap,
        ),
      if (used != null && !(usual?.isChosen ?? false))
        ModelRow(
          model: used,
          isChosen: true,
          saysReason: false,
          saysCompany: shelf.accounts.length > 1,
          onTap: () => acts.onChoose(used),
          onAbout: ModelAbout.hasFacts(used) ? () => acts.onAbout(used) : null,
        )
      else if (usedId case final id? when used == null && id.isNotEmpty)
        // Its account may be gone.
        FcCheckRow.single(
          leading: Mark.letter(name: id, size: FcSpace.x8),
          title: id,
          selected: true,
          onTap: () => Navigator.maybePop(context),
        ),
      if (onEffort != null && efforts.isNotEmpty)
        EffortRow(efforts: efforts, chosen: effort, onChosen: onEffort),
    ];
  }
}

/// The accounts, each with how many models it has.
class AccountRows extends StatelessWidget {
  const AccountRows({
    required this.accounts,
    required this.onAccount,
    this.header,
    super.key,
  });

  final String? header;
  final List<ShelfAccount> accounts;
  final ValueChanged<ShelfAccount> onAccount;

  @override
  Widget build(BuildContext context) => FcSection(
    header: header,
    children: [
      for (final account in accounts)
        ModelsRow(
          leading: Mark.provider(
            account.id,
            name: account.name,
            size: FcSpace.x8,
          ),
          title: account.name,
          count: account.models.length,
          onTap: () => onAccount(account),
        ),
    ],
  );
}
