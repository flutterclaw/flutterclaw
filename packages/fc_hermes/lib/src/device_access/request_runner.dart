import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/api_client.dart';
import '../connection/failure.dart';
import 'device_capabilities.dart';
import 'device_journal.dart';
import 'device_requests_api.dart';
import 'operations.dart';
import 'sharing.dart';

/// Carries out claimed requests and delivers their answers, each change at
/// most once.
final class RequestRunner {
  RequestRunner({
    required this._api,
    required this._capabilities,
    required this._journal,
    this._clock = const SystemClock(),
    RetryBackoff? retry,
    Logger? logger,
  }) : _retry = retry ?? RetryBackoff(base: const Duration(milliseconds: 500)),
       _log = logger ?? Logger('fc.hermes.device_access');

  /// The server refuses larger results.
  static const int maxResultBytes = 128000;
  static const int _deliveryAttempts = 5;

  final DeviceRequestsApi _api;
  final DeviceCapabilities _capabilities;
  final DeviceJournal _journal;
  final Clock _clock;
  final RetryBackoff _retry;
  final Logger _log;
  final Map<String, _Run> _runs = {};
  final CancelToken _life = CancelToken();

  /// Completes when the answer has arrived or cannot be delivered. A request
  /// that is already running only gets its new lease.
  Future<void> run(
    ClaimedRequest request,
    String profile,
    DeviceSharing sharing,
  ) {
    final running = _runs[request.id];
    if (running != null) {
      running.request = request;
      return running.done;
    }
    final run = _Run(request, profile, _life.child());
    _runs[request.id] = run;
    return run.done = _perform(run, sharing).whenComplete(() {
      _runs.remove(request.id);
      run.token.dispose();
    });
  }

  /// Stops what is running for [profile] without one of [grants].
  void restrict(String profile, Set<DeviceGrant> grants) {
    for (final run in _runs.values.toList()) {
      if (run.profile == profile &&
          run.operation != null &&
          !grants.contains(run.operation?.grant)) {
        run.token.cancel('No longer shared');
      }
    }
  }

  void close() => _life.cancel('Closed');

  Future<void> _perform(_Run run, DeviceSharing sharing) async {
    final deadline = Timer(
      run.request.usefulFor,
      () => run.token.cancel('Expired'),
    );
    try {
      await _deliver(run, await _answerOf(run, sharing));
    } on CancelledException catch (error) {
      _log.info('A device request was given up: ${error.reason}');
    } finally {
      deadline.cancel();
    }
  }

  /// The agent gets an answer whatever goes wrong here. Otherwise it would
  /// wait to the end and learn nothing.
  Future<JsonMap> _answerOf(_Run run, DeviceSharing sharing) async {
    try {
      return _fitting(await _resultOf(run, sharing));
    } on CancelledException {
      rethrow;
    } on Object catch (error, stack) {
      _log.severe(
        'Device operation ${run.request.operation} failed: '
        '${error.runtimeType}',
        null,
        stack,
      );
      return _result('failed', error: 'The phone reported an error');
    }
  }

  Future<JsonMap> _resultOf(_Run run, DeviceSharing sharing) async {
    final request = run.request;
    final DeviceOperation? operation;
    try {
      operation = DeviceOperation.decode(request.operation, request.arguments);
    } on JsonShapeError catch (error) {
      return _result('failed', error: 'Invalid argument: ${error.message}');
    }
    if (operation == null) {
      return _result(
        'unavailable',
        error: 'This app does not support ${request.operation}',
      );
    }
    if (!sharing.effectiveGrants.contains(operation.grant)) {
      return _result('unavailable', error: 'The user does not share this');
    }
    run.operation = operation;
    if (operation.isWrite) {
      if (await _alreadyDone(request.id) case final JsonMap known) {
        return known;
      }
    }
    final result = await _execute(run, operation, sharing);
    if (operation.isWrite) {
      try {
        await _journal.write(request.id, JournalEntry.finished(result));
      } on Exception catch (error, stack) {
        // It is done, so the answer goes out all the same.
        _log.severe(
          'A device change was not recorded: ${error.runtimeType}',
          null,
          stack,
        );
      }
    }
    return result;
  }

  /// The answer to a change that must not be made now, because it was made
  /// before or because nobody could remember that it is made now.
  Future<JsonMap?> _alreadyDone(String requestId) async {
    try {
      final entry = await _journal.find(requestId);
      if (entry == null) return null;
      return entry.result ??
          _result(
            'failed',
            error:
                'The app was stopped while it did this, so it may or may '
                'not have been done. Check before you repeat it.',
          );
    } on Exception catch (error, stack) {
      _log.severe(
        'The device journal does not work: ${error.runtimeType}',
        null,
        stack,
      );
      return _result('failed', error: _cannotStore);
    }
  }

  static const _cannotStore =
      'The phone cannot store anything right now. Nothing was done.';

  /// Notes that the change is made from now on.
  Future<void> _begin(_Run run) async {
    try {
      await _journal.write(run.request.id, const JournalEntry.begun());
    } on Exception catch (error, stack) {
      _log.severe(
        'The device journal does not work: ${error.runtimeType}',
        null,
        stack,
      );
      throw const CapabilityFailed(_cannotStore);
    }
  }

  Future<JsonMap> _execute(
    _Run run,
    DeviceOperation operation,
    DeviceSharing sharing,
  ) async {
    final cancel = run.token;
    try {
      final work = _capabilities.execute(
        operation,
        sharing,
        cancel,
        begin: () async {
          if (operation.isWrite) await _begin(run);
        },
      );
      // A change that has begun ends when it ends. Reading may be left alone.
      final data = await (operation.isWrite ? work : cancel.race(work));
      return _result('succeeded', data: data.toJson());
    } on CapabilityUnavailable catch (error) {
      return _result('unavailable', error: error.message);
    } on CapabilityFailed catch (error) {
      return _result('failed', error: error.message);
    } on CancelledException {
      if (!operation.isWrite || _life.isCancelled) rethrow;
      return _result('unavailable', error: 'It was cancelled on the phone');
    } on Exception catch (error, stack) {
      // The text could contain what the user has stored.
      _log.warning(
        'Device operation ${operation.name} failed: ${error.runtimeType}',
        null,
        stack,
      );
      return _result('failed', error: 'The phone reported an error');
    }
  }

  JsonMap _result(String status, {JsonMap? data, String? error}) => {
    'status': status,
    'data': ?data,
    'error': ?error,
    'observed_at':
        '${_clock.now().toUtc().toIso8601String().split('.').first}Z',
  };

  JsonMap _fitting(JsonMap result) => serverSizeOf(result) <= maxResultBytes
      ? result
      : _result(
          'failed',
          error:
              'The answer is too large. Ask for less, such as a shorter '
              'period or fewer items.',
        );

  /// What was read stays here if the user takes it back in the meantime. What
  /// was changed is reported all the same.
  Future<void> _deliver(_Run run, JsonMap result) async {
    final isRead = run.operation?.isWrite == false;
    final cancel = isRead ? run.token : _life;
    for (var attempt = 1; ; attempt++) {
      cancel.throwIfCancelled();
      try {
        await _api.answer(run.request, result, profile: run.profile);
        return;
      } on HermesApiError catch (error) {
        if (error.status != 503 || attempt == _deliveryAttempts) {
          // Expired, withdrawn or claimed again. A later claim repeats it.
          _log.info('The server did not take a device result: $error');
          return;
        }
      } on HermesFailure catch (failure) {
        if (!failure.isTransient || attempt == _deliveryAttempts) {
          _log.info('A device result was not delivered: $failure');
          return;
        }
      } on Exception catch (error) {
        // The plugin is gone, or the server forgot this device.
        _log.info('A device result was not wanted any more: $error');
        return;
      }
      await cancel.delay(_retry.delayFor(attempt));
    }
  }

  /// The size of [value] as the server measures it, which writes everything
  /// outside ASCII as `\uXXXX`.
  static int serverSizeOf(Object? value) {
    var size = 0;
    for (final unit in jsonEncode(value).codeUnits) {
      size += unit < 128 ? 1 : 6;
    }
    return size;
  }
}

final class _Run {
  _Run(this.request, this.profile, this.token);

  ClaimedRequest request;
  final String profile;
  final CancelToken token;
  DeviceOperation? operation;
  late Future<void> done;
}
