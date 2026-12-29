import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_linking.dart';
import 'setup_check.dart';
import 'work_guard.dart';

final Logger _log = Logger('fc.channels');

/// The channel around a link that is being made.
abstract interface class LinkOwner {
  /// Makes the connection wait for the end of [body], so that the service sees
  /// one at a time, and connects afterwards as the settings then say.
  Future<void> whileDisconnected(
    Future<void> Function(JsonMap before, ChannelSetup setup) body,
  );

  /// Stores [settings] and begins to use [account].
  Future<void> take(JsonMap settings, ChannelAccount account);
}

/// Links an account to one channel, one attempt at a time.
final class ChannelLinkRun {
  ChannelLinkRun(this._owner, this._guard);

  final LinkOwner _owner;
  final WorkGuard _guard;
  CancelToken? _running;

  /// Gives up the attempt that runs, because something else happens to the
  /// channel.
  void giveUp() => _running?.cancel('something else happened');

  /// The steps until the account is linked. See `ChannelHub.link`.
  Stream<ChannelLinkStep> start(
    LinkedChannelKind kind,
    LinkRequest request,
    JsonMap wanted,
  ) {
    final cancel = CancelToken();
    late final StreamController<ChannelLinkStep> steps;
    steps = StreamController(
      onListen: () async {
        giveUp();
        _running = cancel;
        try {
          // The owner goes to another app to confirm it, and this one has to
          // live on meanwhile.
          await _guard.during(
            () => _owner.whileDisconnected((before, setup) async {
              cancel.throwIfCancelled();
              await for (final step in cancel.watch(
                kind.link(request, setup),
              )) {
                if (step is ChannelLinked) {
                  await _owner.take(
                    kind.settingsAfterLink(
                      step,
                      before: before,
                      wanted: wanted,
                    ),
                    ChannelAccount(id: step.accountId, name: step.accountName),
                  );
                }
                steps.add(step);
              }
            }),
          );
        } on Object catch (error, stack) {
          if (!cancel.isCancelled) {
            _log.info('${kind.id} was not linked: ${error.runtimeType}');
          }
          steps.addError(refusalOf(error, stack, channel: kind.id));
        } finally {
          if (identical(_running, cancel)) _running = null;
          unawaited(steps.close());
        }
      },
      onCancel: () => cancel.cancel('nobody waits any more'),
    );
    return steps.stream;
  }

  /// Ends the link of an account that is being removed. Whether the service
  /// heard of it or not, the keys are gone afterwards; only a phone that is
  /// locked keeps them, and then nothing is removed.
  Future<void> end(LinkedChannelKind kind, ChannelSetup setup) async {
    final cancel = CancelToken();
    final timer = Timer(_patience, () => cancel.cancel('no answer'));
    try {
      await kind.unlink(setup, cancel);
    } on ChannelProblem catch (problem, stack) {
      if (problem.fault == ChannelFault.phoneLocked) {
        throw refusalOf(problem, stack, channel: kind.id);
      }
      _log.warning('${kind.id}: the service was not told: $problem');
    } on Object catch (error, stack) {
      _log.warning('${kind.id}: unlinking failed', error.runtimeType, stack);
    } finally {
      timer.cancel();
    }
  }

  static const Duration _patience = Duration(seconds: 5);
}

extension on CancelToken {
  /// [source], which ends with a [CancelledException] when this fires. Whoever
  /// makes [source] then sees that nobody listens any more.
  Stream<T> watch<T>(Stream<T> source) {
    late final StreamController<T> out;
    StreamSubscription<T>? from;
    void Function()? remove;
    out = StreamController(
      onListen: () {
        from = source.listen(
          out.add,
          onError: out.addError,
          onDone: () => unawaited(out.close()),
        );
        remove = onCancel((reason) {
          out.addError(CancelledException(reason));
          unawaited(out.close());
        });
      },
      onCancel: () {
        remove?.call();
        return from?.cancel();
      },
    );
    return out.stream;
  }
}
