import '../model/model_info.dart';
import '../model/request.dart';

/// Whether using [info] costs nothing. One without a known price may cost.
bool isFree(ModelInfo info) =>
    info.price != null && info.price!.input == 0 && info.price!.output == 0;

/// What an account offers instead of [used] to somebody who does not want to pay
/// yet: the same model without a price if there is one, and otherwise the best
/// one that can use tools. One that trains on what people write has a price that
/// only they can agree to. Null when [used] is free itself or nothing is. [all]
/// are the models of the account, best first.
ModelInfo? freeInsteadOf(ModelRef used, List<ModelInfo> all) {
  final now = all.where((info) => info.ref == used).firstOrNull;
  if (now == null || isFree(now)) return null;
  final free = [
    for (final info in all)
      if (isFree(info) && info.supportsTools && !info.trainsOnChats) info,
  ];
  return free
          .where((info) => info.ref.model.startsWith('${used.model}:'))
          .firstOrNull ??
      free.firstOrNull;
}

/// The other way round: what the account offers instead of the free [used] to
/// somebody who pays. Null when [used] is not free or nothing else is known to
/// have a price.
ModelInfo? paidInsteadOf(ModelRef used, List<ModelInfo> all) {
  final now = all.where((info) => info.ref == used).firstOrNull;
  if (now == null || !isFree(now)) return null;
  final paid = [
    for (final info in all)
      if (info.price != null &&
          !isFree(info) &&
          info.supportsTools &&
          !info.trainsOnChats)
        info,
  ];
  return paid
          .where((info) => used.model.startsWith('${info.ref.model}:'))
          .firstOrNull ??
      paid.firstOrNull;
}
