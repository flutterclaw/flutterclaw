import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';

final Logger _log = Logger('fc.channels');

/// Asks the service behind [kind] whether [setup] is right. Throws a
/// [RuntimeRefusal] that says why not. [life] ends it early.
Future<ChannelAccount> checkSetup(
  ChannelKind kind,
  ChannelSetup setup,
  CancelToken life,
) async {
  final cancel = life.child();
  try {
    return await cancel
        .race(kind.verify(setup, cancel))
        .timeout(
          const Duration(seconds: 30),
          onTimeout: () {
            cancel.cancel('timeout');
            throw const ChannelProblem.passing(
              'The service did not answer in time.',
              fault: ChannelFault.noAnswer,
            );
          },
        );
  } on Object catch (error, stack) {
    throw refusalOf(error, stack, channel: kind.id);
  } finally {
    cancel.dispose();
  }
}

/// Whether [refusal] says only that the service could not be asked, so that the
/// settings may be right.
bool isAboutReaching(RuntimeRefusal refusal) =>
    switch (ChannelFault.of(refusal)?.fault) {
      ChannelFault.unreachable ||
      ChannelFault.noAnswer ||
      ChannelFault.rateLimited => true,
      _ => false,
    };

/// What to tell whoever wanted to set up [channel] when it ended with [error].
RuntimeRefusal refusalOf(
  Object error,
  StackTrace stack, {
  required String channel,
}) {
  switch (error) {
    case RuntimeRefusal():
      return error;
    case ChannelProblem():
      return RuntimeRefusal(
        error.needsOwner
            ? RefusalReason.invalidParams
            : RefusalReason.executionNotReady,
        detail: error.message,
        data: error.fault.toData(error.details),
      );
    case CancelledException():
      return const RuntimeRefusal(RefusalReason.runtimeDraining);
    default:
      _log.severe('$channel: the check failed', error.runtimeType, stack);
      return const RuntimeRefusal(
        RefusalReason.executionNotReady,
        detail: 'The settings could not be checked.',
      );
  }
}
