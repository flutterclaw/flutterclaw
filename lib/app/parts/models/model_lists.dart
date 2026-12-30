import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';
import 'model_rows.dart';
import 'model_shelf.dart';

/// What the lists of a [ModelShelf] do with a model.
final class ShelfActs {
  const ShelfActs({
    required this.chosenId,
    required this.onChoose,
    required this.onAbout,
  });

  /// Null when none of them is in use.
  final String? chosenId;
  final ValueChanged<ShelfModel> onChoose;
  final ValueChanged<ShelfModel> onAbout;

  bool isChosen(ShelfModel model) => model.option.id == chosenId;
}

/// Everything one account has: its makers with how many models each has, or the
/// models themselves when there are few.
class AccountList extends StatefulWidget {
  const AccountList({
    required this.account,
    required this.models,
    required this.acts,
    required this.onMaker,
    super.key,
  });

  final ShelfAccount account;

  /// Those of [account] that the filters leave.
  final List<ShelfModel> models;
  final ShelfActs acts;
  final ValueChanged<String> onMaker;

  @override
  State<AccountList> createState() => _AccountListState();
}

class _AccountListState extends State<AccountList> {
  /// As many makers are shown before the less known ones.
  static const int _shownMakers = 8;

  bool _showsMakers = false;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final models = widget.models;
    final groups = ShelfAccount.byMaker(models);
    if (groups.isEmpty) return ModelList(models: models, acts: widget.acts);
    final best = models.where((model) => model.role != null).toList();
    // One more behind a fold would be as long as the fold.
    final folds = groups.length > _shownMakers + 1;
    final first = folds ? groups.take(_shownMakers).toList() : groups;
    Widget maker(ShelfGroup group) => ModelsRow(
      key: ValueKey(group.name),
      leading: group.name.isEmpty
          ? MarkOfMaker(widget.account.name)
          : MarkOfMaker(group.name),
      title: group.name.isEmpty ? words.pickModelOthers : group.name,
      count: group.models.length,
      onTap: () => widget.onMaker(group.name),
    );
    return FcSliverGroup(
      slivers: [
        if (best.isNotEmpty)
          SliverToBoxAdapter(
            child: FcSection(
              header: words.pickModelRecommended,
              children: [
                for (final model in best)
                  ModelRow(
                    model: model,
                    isChosen: widget.acts.isChosen(model),
                    saysWarning: false,
                    onTap: () => widget.acts.onChoose(model),
                    onAbout: () => widget.acts.onAbout(model),
                  ),
              ],
            ),
          ),
        SliverToBoxAdapter(
          child: FcSection(
            header: words.pickModelAll,
            children: [for (final group in first) maker(group)],
          ),
        ),
        if (folds)
          FcSliverSection(
            itemCount: _showsMakers ? 1 + groups.length - _shownMakers : 1,
            itemBuilder: (context, index) => index == 0
                ? ModelsRow(
                    title: words.pickModelMakers,
                    count: groups.length - _shownMakers,
                    countsMakers: true,
                    isOpen: _showsMakers,
                    onTap: () => setState(() => _showsMakers = !_showsMakers),
                  )
                : maker(groups[_shownMakers + index - 1]),
          ),
      ],
    );
  }
}

/// Models that one can choose from, those with a newer version behind a fold.
class ModelList extends StatefulWidget {
  const ModelList({required this.models, required this.acts, super.key});

  final List<ShelfModel> models;
  final ShelfActs acts;

  @override
  State<ModelList> createState() => _ModelListState();
}

class _ModelListState extends State<ModelList> {
  /// Fewer older ones than that are at the end of the list.
  static const int _worthFolding = 3;

  /// Null until the user has said it: closed, unless the one in use is there.
  bool? _showsOlder;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final ordered = ModelShelf.inOrder(widget.models);
    final older = ordered.where((model) => model.isOlder).toList();
    final folds =
        older.length >= _worthFolding && older.length < ordered.length;
    final shown = folds
        ? ordered.where((model) => !model.isOlder).toList()
        : ordered;
    final isOpen = _showsOlder ?? older.any(widget.acts.isChosen);
    Widget row(ShelfModel model) => ModelRow(
      key: ValueKey(model.option.id),
      model: model,
      isChosen: widget.acts.isChosen(model),
      hasMark: false,
      saysWarning: false,
      onTap: () => widget.acts.onChoose(model),
      onAbout: () => widget.acts.onAbout(model),
    );
    return FcSliverGroup(
      slivers: [
        FcSliverSection(
          itemCount: shown.length,
          itemBuilder: (context, index) => row(shown[index]),
        ),
        if (folds)
          FcSliverSection(
            itemCount: isOpen ? 1 + older.length : 1,
            itemBuilder: (context, index) => index == 0
                ? ModelsRow(
                    title: words.pickModelOlder,
                    count: older.length,
                    isOpen: isOpen,
                    onTap: () => setState(() => _showsOlder = !isOpen),
                  )
                : row(older[index - 1]),
          ),
      ],
    );
  }
}

/// What was searched for, by account when there are several.
class FoundModels extends StatelessWidget {
  const FoundModels({
    required this.shelf,
    required this.models,
    required this.acts,
    super.key,
  });

  final ModelShelf shelf;
  final List<ShelfModel> models;
  final ShelfActs acts;

  @override
  Widget build(BuildContext context) {
    final byAccount = <String, List<ShelfModel>>{};
    for (final model in models) {
      (byAccount[model.option.provider] ??= []).add(model);
    }
    return FcSliverGroup(
      slivers: [
        for (final MapEntry(value: models) in byAccount.entries)
          FcSliverSection(
            header: shelf.accounts.length > 1
                ? companyOf(models.first.option)
                : null,
            itemCount: models.length,
            itemBuilder: (context, index) {
              final model = models[index];
              return ModelRow(
                key: ValueKey(model.option.id),
                model: model,
                isChosen: acts.isChosen(model),
                onTap: () => acts.onChoose(model),
                onAbout: () => acts.onAbout(model),
              );
            },
          ),
      ],
    );
  }
}
