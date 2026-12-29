import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// Runs a [change] in [to], as the hub does.
Future<SendOutcome> changeIn(
  ChannelAdapter adapter,
  DeliveryTarget to,
  MessageChange change, {
  String text = '',
  bool isApproved = false,
}) => (adapter as ChannelChanges).change(
  OutgoingMessage(
    target: to,
    text: text,
    change: change,
    isApproved: isApproved,
  ),
  cancel: CancelToken(),
);

/// The ids of a success, or why it was refused.
Object told(SendOutcome outcome) => switch (outcome) {
  SendSucceeded(:final externalIds) => externalIds,
  SendRefused(:final reason) => 'refused: $reason',
  SendDeferred(:final reason) => 'later: $reason',
  SendUncertain(:final reason) => 'unknown: $reason',
};
