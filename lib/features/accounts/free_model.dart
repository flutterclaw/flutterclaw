import 'package:flutter/widgets.dart';

import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';

/// Whether using [info] costs nothing.
bool isFree(ModelInfo info) =>
    info.price != null && info.price!.input == 0 && info.price!.output == 0;

/// What an account offers instead of [used] to somebody who does not want to pay
/// yet: the same model without a price if there is one, and otherwise the best
/// one that can use tools. Null when [used] is free itself or nothing is.
ModelInfo? freeInsteadOf(ModelRef used, List<ModelInfo> all) {
  final now = all.where((info) => info.ref == used).firstOrNull;
  if (now == null || isFree(now)) return null;
  final free = [
    for (final info in all)
      if (isFree(info) && info.supportsTools) info,
  ];
  return free
          .where((info) => info.ref.model.startsWith('${used.model}:'))
          .firstOrNull ??
      free.firstOrNull;
}

/// Builds with the models of the account [providerId], best first, and with none
/// until they are known or when they cannot be had.
class ModelsOfAccount extends ConsumerStatefulWidget {
  const ModelsOfAccount({
    required this.providerId,
    required this.builder,
    super.key,
  });

  final String providerId;
  final Widget Function(BuildContext context, List<ModelInfo> models) builder;

  @override
  ConsumerState<ModelsOfAccount> createState() => _ModelsOfAccountState();
}

class _ModelsOfAccountState extends ConsumerState<ModelsOfAccount> {
  Future<List<ModelInfo>>? _models;

  /// How many there were when [_models] was asked for. The list often comes a
  /// moment after the account.
  int? _count;

  Accounts get _accounts => ref.read(thisPhoneProvider).accounts;

  Future<List<ModelInfo>> _load() async {
    try {
      return await _accounts.modelsOf(widget.providerId);
    } on Exception {
      return const [];
    }
  }

  @override
  Widget build(BuildContext context) {
    final count = _accounts.all
        .watch(context)
        .where((view) => view.id == widget.providerId)
        .firstOrNull
        ?.modelCount;
    if (_models == null || count != _count) {
      _count = count;
      _models = _load();
    }
    return FutureBuilder(
      future: _models,
      builder: (context, snapshot) =>
          widget.builder(context, snapshot.data ?? const []),
    );
  }
}
