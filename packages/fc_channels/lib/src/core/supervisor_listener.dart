import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';

enum ConnectionPhase { off, connecting, connected, reconnecting, needsOwner }

/// What a supervisor tells the rest of the core.
abstract interface class SupervisorListener {
  /// Stores [event]; see [ChannelLink.receive]. [cancel] fires when the
  /// connection that brought it ends.
  Future<void> onEvent(ChannelEvent event, CancelToken cancel);

  void onConnected(ChannelAccount account);

  /// The connection is about to end: what waits for more to come is stored now.
  void onEnding();

  /// The phase, the account or the problem is a different one.
  void onPhase();

  List<CommandInfo> get commands;
  List<CommandInfo> get allCommands;
}
