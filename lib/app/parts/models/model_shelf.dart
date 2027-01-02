import 'package:fc_client/fc_client.dart';
import 'package:fc_llm/fc_llm.dart'
    show
        ModelPrice,
        ModelRole,
        PriceLevel,
        makerName,
        makerOf,
        olderModels,
        priceLevelOf,
        rolesOf;

import 'model_consent.dart';
import 'search_text.dart';

/// One model of a list, with what it is sorted and found by.
final class ShelfModel {
  ShelfModel._(this.option, {required this.maker, required this.role})
    : level = switch (option.price) {
        _ when paysByPlan(option.provider) => null,
        final price? => priceLevelOf(
          ModelPrice(input: price.input, output: price.output),
        ),
        null => null,
      };

  final ModelOption option;

  /// Who made it, by the name for people. Null when only its provider is known.
  final String? maker;

  /// What it is recommended for.
  final ModelRole? role;

  /// Null when nobody says what it costs, and with a plan.
  final PriceLevel? level;

  /// Another account can have a model of the same id.
  late final Object key = (option.provider, option.id);

  /// The list has a newer version of it.
  bool isOlder = false;

  bool get isFree => level == PriceLevel.free;

  /// Its company trains on what people write, so it is never recommended.
  late final bool trains = trainsOnChats(option);

  late final String _text = [
    option.name,
    option.id,
    companyOf(option),
    ?maker,
    if (isFree) 'free',
  ].map(squashed).join(' ');

  /// Whether each of [words], which are [squashed], is in its name, its id, its
  /// maker or its provider.
  bool fits(List<String> words) => words.every(_text.contains);
}

/// The provider of [option] by a name for people.
String companyOf(ModelOption option) =>
    option.providerName ?? makerName(option.provider);

/// Whether the account [provider] pays with a plan, so that no single use has a
/// price: that of ChatGPT, here and as Hermes calls it.
bool paysByPlan(String provider) =>
    const {'chatgpt', 'openai-codex'}.contains(provider);

/// The models of one maker or, where they are few, of one provider.
final class ShelfGroup {
  const ShelfGroup(this.name, this.models);

  final String name;
  final List<ShelfModel> models;
}

/// What an account offers.
final class ShelfAccount {
  ShelfAccount(this.id, this.name, this.models);

  final String id;
  final String name;
  final List<ShelfModel> models;

  /// Whether something is wrong with the account, see `Words.problemOf`.
  bool get hasProblem => switch (models.firstOrNull?.option) {
    final option? => option.warning != null || option.isUnreachable,
    null => false,
  };

  /// As many fit into a list that one looks through without searching.
  static const int few = 12;

  /// [models] by maker: first the makers of the recommended ones, then those
  /// with the most models. Empty when they are few or of one maker, so that
  /// groups would only be in the way.
  static List<ShelfGroup> byMaker(List<ShelfModel> models) {
    if (models.length <= few) return const [];
    final makers = <String, List<ShelfModel>>{};
    for (final model in models) {
      (makers[model.maker ?? ''] ??= []).add(model);
    }
    if (makers.length < 2) return const [];
    // Ids without a maker, such as those of a router itself.
    final others = makers.remove('');
    final first = {
      for (final model in models)
        if (model.role != null) ?model.maker,
    }.toList();
    int rank(String maker) {
      final index = first.indexOf(maker);
      return index < 0 ? first.length : index;
    }

    final names = makers.keys.toList()
      ..sort((a, b) {
        final byRank = rank(a) - rank(b);
        if (byRank != 0) return byRank;
        final byCount = makers[b]!.length - makers[a]!.length;
        return byCount != 0 ? byCount : a.compareTo(b);
      });
    return [
      for (final name in names) ShelfGroup(name, makers[name]!),
      if (others != null) ShelfGroup('', others),
    ];
  }
}

/// The models of a machine in the order in which people look for them.
final class ModelShelf {
  ModelShelf._(this.accounts);

  factory ModelShelf.of(ModelMenu menu) {
    final accounts = <String, ShelfAccount>{};
    final roles = <String, Map<String, ModelRole>>{};
    for (final option in menu.options) {
      final own = rawIdOf(option);
      final maker = makerOf(own);
      (accounts[option.provider] ??= ShelfAccount(
        option.provider,
        companyOf(option),
        [],
      )).models.add(
        ShelfModel._(
          option,
          maker: maker == null ? null : makerName(maker),
          role: option.isListed
              ? (roles[option.provider] ??= rolesOf(option.provider))[own]
              : null,
        ),
      );
    }
    for (final account in accounts.values) {
      final byMaker = <String?, List<ShelfModel>>{};
      for (final model in account.models) {
        (byMaker[model.maker] ??= []).add(model);
      }
      for (final models in byMaker.values) {
        final older = olderModels([
          for (final ShelfModel(:option) in models)
            (id: option.id, name: option.name),
        ]);
        for (final model in models) {
          model.isOlder = model.role == null && older.contains(model.option.id);
        }
      }
    }
    return ModelShelf._(accounts.values.toList());
  }

  final List<ShelfAccount> accounts;

  late final List<ShelfModel> all = [
    for (final account in accounts) ...account.models,
  ];

  ShelfModel? of(ModelOption? option) => option == null
      ? null
      : all.where((model) => identical(model.option, option)).firstOrNull;

  /// The models with an id in [ids], in their order.
  List<ShelfModel> named(Iterable<String> ids) => [
    for (final id in ids) ?all.where((it) => it.option.id == id).firstOrNull,
  ];

  /// Those that fit what the user typed.
  List<ShelfModel> found(String query) {
    final words = [
      for (final word in query.split(RegExp(r'\s+')))
        if (squashed(word) case final squashed when squashed.isNotEmpty)
          squashed,
    ];
    return inOrder(all.where((model) => model.fits(words)));
  }

  /// [models] with the recommended ones first. The older ones come last, and
  /// those that train on chats.
  static List<ShelfModel> inOrder(Iterable<ShelfModel> models) => [
    ...models.where((model) => model.role != null),
    ...models.where((model) => model.role == null && !_isLast(model)),
    ...models.where((model) => model.role == null && _isLast(model)),
  ];

  static bool _isLast(ShelfModel model) => model.isOlder || model.trains;

  /// The most rows of [picks].
  static const int mostPicks = 5;

  /// A few models that are a good choice in place of [used]: the best one of
  /// each account, then the most capable, a fast and a free one. Only models
  /// that the accounts list are among them.
  ///
  /// An account with a problem can answer with none of them, or only with free
  /// ones when nothing is left to pay with. So it comes last.
  List<ShelfModel> picks({ShelfModel? used}) {
    final usedAccount = used?.option.provider;
    final sorted = [
      ...accounts.where((it) => it.id == usedAccount && !it.hasProblem),
      ...accounts.where((it) => it.id != usedAccount && !it.hasProblem),
    ];
    final broken = accounts.where((it) => it.hasProblem);
    final chosen = <ShelfModel>[];
    // The same model can be there with a key of its maker and through a router.
    final names = {if (used != null) squashed(used.option.name)};
    void add(ShelfModel? model) {
      if (model == null || chosen.length >= mostPicks) return;
      if (names.add(squashed(model.option.name))) chosen.add(model);
    }

    ShelfModel? withRole(ShelfAccount account, ModelRole role) =>
        account.models.where((it) => it.role == role).firstOrNull;

    for (final account in sorted) {
      add(withRole(account, ModelRole.best));
    }
    for (final account in sorted) {
      add(withRole(account, ModelRole.strongest));
      add(withRole(account, ModelRole.fast));
      add(_free(account));
      if (chosen.isNotEmpty) break;
    }
    // A server that recommends models itself.
    if (chosen.isEmpty) {
      for (final account in sorted) {
        account.models
            .where((it) => it.option.isFeatured && !it.trains)
            .take(3)
            .forEach(add);
      }
    }
    for (final account in broken) {
      add(_free(account));
    }
    return chosen;
  }

  /// A free one of an account that otherwise costs money: the best model without
  /// a price if there is one, or else the first in the list.
  static ShelfModel? _free(ShelfAccount account) {
    final models = account.models;
    if (models.every((it) => it.isFree)) return null;
    final free = models.where((it) => it.isFree && !it.trains);
    final best = models.where((it) => it.role == ModelRole.best).firstOrNull;
    return free
            .where(
              (it) => best != null && it.option.id == '${best.option.id}:free',
            )
            .firstOrNull ??
        free.firstOrNull;
  }
}

/// The id of [option] as its provider writes it.
String rawIdOf(ModelOption option) {
  final prefix = '${option.provider}/';
  return option.id.startsWith(prefix)
      ? option.id.substring(prefix.length)
      : option.id;
}
