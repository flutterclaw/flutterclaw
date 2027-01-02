import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/src/core/supervisor.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart' show FakeHost, LocalEnergy;

/// Notes what a [Supervisor] tells.
final class QuietListener implements SupervisorListener {
  final List<ConnectionPhase> phases = [];
  late final Supervisor supervisor;
  Future<void> Function(ChannelEvent event, CancelToken cancel) receive = (
    _,
    _,
  ) async {};
  void Function() connected = () {};
  int endings = 0;

  @override
  List<CommandInfo> get commands => const [];
  @override
  List<CommandInfo> get allCommands => const [];
  @override
  void onConnected(ChannelAccount account) => connected();
  @override
  void onEnding() => endings++;
  @override
  Future<void> onEvent(ChannelEvent event, CancelToken cancel) =>
      receive(event, cancel);
  @override
  void onPhase() {
    if (phases.lastOrNull != supervisor.phase) phases.add(supervisor.phase);
  }
}

/// The longest wait between two attempts on a phone in this [status].
Duration retryLimit(DeviceStatus status) =>
    LocalEnergy(FakeHost()..status = status).state.limits.longestRetry;
