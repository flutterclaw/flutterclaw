import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';
import 'model_about.dart';
import 'model_filters.dart';
import 'model_lists.dart';
import 'model_shelf.dart';
import 'model_start.dart';
import 'model_words.dart';
import 'typed_models.dart';

/// All models of a [ModelMenu] in a sheet: a short first view, and behind it the
/// accounts, the makers and the facts about each model. The search field is
/// always there and searches everything.
class ModelBrowser extends StatefulWidget {
  const ModelBrowser({
    required this.menu,
    required this.modelId,
    required this.onModel,
    this.provider,
    this.isList = false,
    this.recentIds = const [],
    this.effort,
    this.onEffort,
    this.onUsual,
    this.onConnect,
    super.key,
  });

  /// Has at least one model.
  final ModelMenu menu;

  /// Null for the usual one, empty for none.
  final String? modelId;

  /// Its account, where that is known.
  final String? provider;
  final ValueChanged<ModelOption> onModel;

  /// Opens with the list of the only account in place of the first view.
  final bool isList;
  final List<String> recentIds;
  final String? effort;

  /// Null where it cannot be chosen.
  final ValueChanged<String>? onEffort;

  /// Goes back to the model of the agent. Null where there is no such thing.
  final VoidCallback? onUsual;

  /// Connects another account, for a model that none of them has.
  final VoidCallback? onConnect;

  @override
  State<ModelBrowser> createState() => _ModelBrowserState();
}

/// Where the user is behind the first view.
sealed class _Place {
  const _Place();
}

final class _Accounts extends _Place {
  const _Accounts();
}

final class _Account extends _Place {
  const _Account(this.id, {this.maker});

  final String id;

  /// Null for all makers.
  final String? maker;
}

final class _About extends _Place {
  const _About(this.model);

  /// [ShelfModel.key].
  final Object model;
}

class _ModelBrowserState extends State<ModelBrowser> {
  final _query = TextEditingController();
  final List<_Place> _way = [];
  Set<ModelFilter> _filters = const {};
  late String? _effort = widget.effort;
  late ModelShelf _shelf = ModelShelf.of(widget.menu);

  @override
  void didUpdateWidget(ModelBrowser old) {
    super.didUpdateWidget(old);
    if (widget.menu == old.menu) return;
    _shelf = ModelShelf.of(widget.menu);
    // An account may have been disconnected meanwhile, and a model be gone.
    final end = _way.indexWhere((place) => !_isThere(place));
    if (end >= 0) _way.removeRange(end, _way.length);
  }

  bool _isThere(_Place place) => switch (place) {
    _Accounts() => _shelf.accounts.length > 1,
    _Account(:final id, :final maker) => _shelf.accounts.any(
      (account) =>
          account.id == id &&
          (maker == null ||
              account.models.any((model) => (model.maker ?? '') == maker)),
    ),
    _About(:final model) => _shelf.all.any((it) => it.key == model),
  };

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _go(_Place place) => setState(() => _way.add(place));

  void _back() => setState(() {
    _way.removeLast();
    // They are for one account, from its makers and back.
    if (!_way.any((place) => place is _Account)) _filters = const {};
  });

  @override
  Widget build(BuildContext context) {
    final place = _way.lastOrNull;
    return PopScope(
      // Android has Back for one step. On iOS a pull closes the sheet.
      canPop: place == null || context.fc.isApple,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        isFcSheetClosing(context) ? Navigator.pop(context) : _back();
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (place is! _About)
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: FcWidth.of(context).margin,
              ),
              child: FcSearchField(
                hint: context.words.pickModelHint,
                controller: _query,
                onChanged: (_) => setState(() {}),
              ),
            ),
          Expanded(
            child: CustomScrollView(
              // Going back finds the list as it was left.
              key: PageStorageKey((_way.length, _query.text.trim())),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                ..._slivers(context, place),
                const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
                const SliverPadding(
                  padding: EdgeInsets.only(bottom: FcSpace.x6),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _slivers(BuildContext context, _Place? place) {
    if (place is! _About && _query.text.trim().isNotEmpty) {
      return _results(context);
    }
    final words = context.words;
    switch (place) {
      case null when !widget.isList:
        return [SliverToBoxAdapter(child: _start())];
      case null:
        return _account(_shelf.accounts.first, null);
      case _Accounts():
        return [
          _title(words.pickModelAll),
          SliverToBoxAdapter(
            child: AccountRows(
              accounts: _shelf.accounts,
              onAccount: (account) => _go(_Account(account.id)),
            ),
          ),
        ];
      case _Account(:final id, :final maker):
        final account = _shelf.accounts.firstWhere((it) => it.id == id);
        return [
          _title(switch (maker) {
            null => account.name,
            '' => words.pickModelOthers,
            final maker => maker,
          }),
          ..._account(account, maker),
        ];
      case _About(model: final key):
        final model = _shelf.all.firstWhere((it) => it.key == key);
        return [
          _title(words.pickModelAboutThis),
          SliverToBoxAdapter(
            child: ModelAbout(
              model: model,
              isChosen: _acts.isChosen(model),
              onUse: () => widget.onModel(model.option),
            ),
          ),
        ];
    }
  }

  ModelOption? get _usual => widget.menu.usual;

  ModelOption? get _used => widget.modelId == null
      ? _usual
      : widget.menu.find(widget.modelId, provider: widget.provider);

  ShelfActs get _acts => ShelfActs(
    chosen: _shelf.of(_used),
    onChoose: (model) => widget.onModel(model.option),
    onAbout: (model) => _go(_About(model.key)),
  );

  Widget _start() {
    final used = _used;
    return ModelStart(
      shelf: _shelf,
      used: _shelf.of(used),
      usedId: widget.modelId,
      usual: switch (widget.onUsual) {
        final onUsual? => (
          model: _shelf.of(_usual),
          isChosen: widget.modelId == null,
          onTap: onUsual,
        ),
        null => null,
      },
      usualId: widget.menu.defaultId,
      recentIds: widget.recentIds,
      efforts: used?.efforts ?? const [],
      effort: _effort,
      onEffort: switch (widget.onEffort) {
        final onEffort? => (effort) {
          setState(() => _effort = effort);
          onEffort(effort);
        },
        null => null,
      },
      acts: _acts,
      onAccount: (account) => _go(_Account(account.id)),
      onAccounts: () => _go(const _Accounts()),
    );
  }

  List<Widget> _account(ShelfAccount account, String? maker) {
    final models = maker == null
        ? account.models
        : account.models.where((it) => (it.maker ?? '') == maker).toList();
    final shown = _filtered(models);
    final words = context.words;
    return [
      if (words.problemOf(account.models.first.option) case final warning?)
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              FcWidth.of(context).margin,
              FcSpace.x4,
              FcWidth.of(context).margin,
              0,
            ),
            child: FcBanner(text: warning, tone: FcTone.needsYou),
          ),
        ),
      _chips(models),
      if (maker == null)
        AccountList(
          account: account,
          models: shown,
          acts: _acts,
          onMaker: (maker) => _go(_Account(account.id, maker: maker)),
        )
      else
        ModelList(models: shown, acts: _acts),
    ];
  }

  List<Widget> _results(BuildContext context) {
    final words = context.words;
    final query = _query.text.trim();
    final found = _shelf.found(query);
    final shown = _filtered(found);
    // The name of a company or a family, such as "claude", is no model.
    final typed = found.isEmpty || query.contains(RegExp(r'[\d/:-]'))
        ? typedModels(widget.menu, query)
        : const <ModelOption>[];
    return [
      _chips(found),
      if (found.isEmpty)
        SliverToBoxAdapter(
          child: FcEmpty(
            icon: FcIcon.search,
            title: words.pickModelNone(query),
            action: widget.onConnect == null ? null : words.pickModelConnect,
            onAction: widget.onConnect,
          ),
        )
      else
        FoundModels(shelf: _shelf, models: shown, acts: _acts),
      if (typed.isNotEmpty)
        SliverToBoxAdapter(
          child: FcSection(
            children: [
              for (final model in typed)
                TypedModelRow(
                  name: model.name,
                  company: companyOf(model),
                  onTap: () => widget.onModel(model),
                ),
            ],
          ),
        ),
    ];
  }

  /// Only filters that have a chip count: one that is not to be seen cannot be
  /// taken away either.
  List<ShelfModel> _filtered(List<ShelfModel> models) {
    final filters = ModelFilters.usefulOf(models).intersection(_filters);
    return [
      for (final model in models)
        if (filters.every((filter) => filter.lets(model))) model,
    ];
  }

  Widget _chips(List<ShelfModel> models) => SliverToBoxAdapter(
    child: ModelFilters(
      models: models,
      chosen: _filters,
      onChanged: (filters) => setState(() => _filters = filters),
    ),
  );

  Widget _title(String title) => SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(FcSpace.x2, FcSpace.x2, FcSpace.x4, 0),
      child: Row(
        children: [
          FcIconButton(
            icon: FcIcon.back,
            label: context.words.appBack,
            onPressed: _back,
          ),
          const SizedBox(width: FcSpace.x1),
          Expanded(
            child: Semantics(
              header: true,
              child: WholeWords(
                title,
                style: context.type.headline.copyWith(
                  color: context.colors.text,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
