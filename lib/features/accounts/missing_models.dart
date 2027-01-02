import '../../local/this_phone.dart';
import 'choose_model.dart';

/// Models that a server does not have any more, and the one that is used instead.
final class SwappedModels {
  const SwappedModels({required this.gone, required this.next});

  final Set<ModelRef> gone;
  final ModelRef next;
}

/// Takes the models of [providerId] that it does not have out of use: the first
/// one it has takes their place as the default model, as a fallback and as the
/// model of an agent.
///
/// Null when all of them are there, and when the server has no list to compare
/// with.
Future<SwappedModels?> swapMissingModels(
  ThisPhone phone,
  String providerId,
) async {
  final accounts = phone.accounts;
  final models = await accounts.modelsOf(providerId);
  final offered = {for (final info in models) info.ref};
  // One that trains on chats needs a yes, so nobody gets it here.
  final next = models.where((info) => !info.trainsOnChats).firstOrNull?.ref;
  if (next == null) return null;
  final gone = <ModelRef>{};
  bool isGone(ModelRef ref) =>
      ref.provider == providerId && !offered.contains(ref);
  ModelRef swapped(ModelRef ref) {
    if (!isGone(ref)) return ref;
    gone.add(ref);
    return next;
  }

  List<ModelRef>? swappedAll(List<ModelRef>? models, ModelRef? first) {
    // Whoever chose none still wants none.
    if (models == null || models.isEmpty) return models;
    final all = {...models.map(swapped)}..remove(first);
    return all.isEmpty ? null : all.toList();
  }

  final DefaultModels(:model, :fallbacks) = accounts.models.value;
  if (model != null && [model, ...?fallbacks].any(isGone)) {
    final first = swapped(model);
    await saveDefaults(accounts, first, swappedAll(fallbacks, first));
  }
  for (final agent in phone.agents.all.value) {
    final own = agent.model;
    if (![?own, ...?agent.fallbacks].any(isGone)) continue;
    final first = own == null ? null : swapped(own);
    await phone.agents.save(
      agent.copyWith(
        model: first,
        fallbacks: swappedAll(agent.fallbacks, first),
      ),
    );
  }
  return gone.isEmpty ? null : SwappedModels(gone: gone, next: next);
}
