import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

/// Everything [adapter] logs, throws and answers while each of its operations
/// is tried once.
Future<List<String>> complaintsOf(
  ChannelAdapter adapter,
  ChannelLink link,
  DeliveryTarget target,
) async {
  final lines = <String>[];
  Logger.root.level = Level.ALL;
  final logs = Logger.root.onRecord.listen(
    (record) =>
        lines.add('${record.message} ${record.error} ${record.stackTrace}'),
  );
  addTearDown(logs.cancel);
  final cancel = CancelToken();
  Future<Object?> outcome() async => switch (await adapter.send(
    OutgoingMessage(target: target, text: 'x'),
    cancel: cancel,
  )) {
    SendDeferred(:final reason) ||
    SendRefused(:final reason) ||
    SendUncertain(:final reason) => reason,
    SendSucceeded(:final externalIds) => externalIds,
  };
  for (final attempt in <Future<Object?> Function()>[
    () => adapter.run(link, cancel),
    outcome,
    () => adapter.showPreview(target, 'x', cancel: cancel),
    () => adapter.showTyping(target, cancel: cancel),
    () => adapter.dropPreview(target, '1', cancel: cancel),
    () => adapter.ask(target, 'x', const [], cancel: cancel),
    () => adapter.closeQuestion(target, '1', 'x', cancel: cancel),
  ]) {
    try {
      final result = await attempt().timeout(const Duration(seconds: 5));
      lines.add('$result');
    } on Object catch (error, stack) {
      lines.add('$error $stack');
    }
  }
  await logs.cancel();
  return lines;
}
