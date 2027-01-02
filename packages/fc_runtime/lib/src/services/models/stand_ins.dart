import 'dart:math' as math;

import 'package:fc_llm/fc_llm.dart';

import '../../engine/small_window.dart';
import '../../kernel/kernel.dart';
import 'offering.dart';
import 'provider_settings.dart';

/// Chooses who takes over from a model that does not answer, for a user who has
/// decided nothing: one model of every other connected account.
final class StandIns {
  const StandIns(this._kernel, this._settings, this._offering);

  final Kernel _kernel;
  final ProviderSettings _settings;
  final Offering _offering;

  /// The best first. Those near the phone come last: they are the slowest and
  /// the least able, but they need nobody.
  ///
  /// A model whose window is known to hold fewer than [tokens] is left out. For
  /// it the conversation would have to be summarized, which outlasts the
  /// failure. So is one with a small window: the instructions of the turn were
  /// written for a larger one.
  ///
  /// Nobody takes over from a model on the phone unless the user has said who.
  /// Whoever chose it may have done so because nothing leaves the phone. Nor does
  /// a model take over that trains on chats, also where the user uses it: that
  /// was agreed to for other chats.
  List<ModelRef> of(ModelRef model, {int tokens = 0}) {
    if (isOnPhone(model.provider)) return const [];
    final lastUsed = _lastUsed();
    final wanted = _kernel.models.info(model);
    final found = <_Candidate>[];
    for (final provider in _kernel.models.providers) {
      if (!provider.isConfigured || provider.id == model.provider) continue;
      final ref = lastUsed[provider.id] ?? _usual(provider.id);
      if (ref == null) continue;
      final info = _kernel.models.info(ref);
      if (!info.isEstimate &&
          (info.contextWindow <= tokens || isSmallWindow(info.contextWindow))) {
        continue;
      }
      found.add(
        _Candidate(
          ref,
          order: found.length,
          isNear: provider.isLocal,
          lacks: _lacking(info, wanted),
          distance: _distance(info, wanted),
        ),
      );
    }
    return [for (final candidate in found..sort()) candidate.ref];
  }

  /// The model each account answered with last.
  Map<String, ModelRef> _lastUsed() {
    final small = _kernel.setting('auxiliary.model', '');
    final found = <String, ModelRef>{};
    for (final ref in _kernel.store.usage.modelsByLastUse()) {
      if ('$ref' == small || !_answersMessages(ref) || _trains(ref)) continue;
      found.putIfAbsent(ref.provider, () => ref);
    }
    return found;
  }

  bool _trains(ModelRef ref) => _kernel.models.info(ref).trainsOnChats;

  /// What pictures, recordings and voice calls cost is booked as well.
  bool _answersMessages(ModelRef ref) =>
      _kernel.llm.liveModel(ref) == null &&
      MediaTask.values.every(
        (task) => _kernel.llm.mediaModel(ref, task) == null,
      );

  /// Its recommended model, or another one where that is not offered.
  ModelRef? _usual(String providerId) =>
      [
            for (final name in [
              ?_settings.known(providerId)?.defaultModel,
              ...?recommendedModels[providerId],
            ])
              ModelRef(providerId, name),
            for (final info in _kernel.llm.catalog.modelsOf(providerId))
              info.ref,
          ]
          .where(
            (ref) =>
                !_offering.leavesOut(providerId, ref.model) && !_trains(ref),
          )
          .firstOrNull;

  static int _lacking(ModelInfo info, ModelInfo wanted) => [
    wanted.supportsTools && !info.supportsTools,
    wanted.supportsImages && !info.supportsImages,
  ].where((isLacking) => isLacking).length;

  /// How far apart two models are in ability. Nobody publishes that, but what
  /// they cost says it well: a flagship costs many times what a small one does.
  static double _distance(ModelInfo info, ModelInfo wanted) {
    final cost = _costOf(info);
    final other = _costOf(wanted);
    return cost == null || other == null ? _unknown : (cost - other).abs();
  }

  /// Between a model of the same class and one of another.
  static const double _unknown = 1;

  static double? _costOf(ModelInfo info) {
    final price = info.price;
    if (price == null || info.isEstimate) return null;
    return math.log(math.max(price.input + price.output, 0.01));
  }
}

final class _Candidate implements Comparable<_Candidate> {
  const _Candidate(
    this.ref, {
    required this.order,
    required this.isNear,
    required this.lacks,
    required this.distance,
  });

  final ModelRef ref;

  /// Its place in the list of accounts.
  final int order;
  final bool isNear;
  final int lacks;
  final double distance;

  @override
  int compareTo(_Candidate other) {
    if (isNear != other.isNear) return isNear ? 1 : -1;
    final byAbility = lacks.compareTo(other.lacks);
    if (byAbility != 0) return byAbility;
    final byDistance = distance.compareTo(other.distance);
    return byDistance != 0 ? byDistance : order.compareTo(other.order);
  }
}
