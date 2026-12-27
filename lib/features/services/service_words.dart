import 'package:fc_design/fc_design.dart';

import '../../app/parts/said.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';

extension ServiceWords on Words {
  /// One line about how a service is doing.
  String serviceState(McpServer service) => switch (service.state) {
    _ when !service.isEnabled => servicesOff,
    McpConnectionState.off => servicesOff,
    McpConnectionState.connecting => servicesConnecting,
    McpConnectionState.ready => servicesReady(service.toolCount),
    McpConnectionState.needsLogin => servicesNeedsKey,
    McpConnectionState.failed => servicesFailed,
  };

  /// Why something with a service did not work. [key] is what was sent to it.
  String serviceTrouble(Trouble trouble, {String key = ''}) {
    final text = switch (trouble.kind) {
      TroubleKind.unreachable ||
      TroubleKind.refused ||
      TroubleKind.unknownHost => servicesCantReach,
      TroubleKind.timeout => servicesTooSlow,
      TroubleKind.certificate => servicesNotSafe,
      TroubleKind.rejected => '$servicesRefused.',
      TroubleKind.notReady => servicesDown,
      TroubleKind.busy => servicesBusy,
      TroubleKind.notFound => servicesNotThere,
      TroubleKind.refusedByMachine ||
      TroubleKind.unsupported => servicesNotTaken,
      _ => this.trouble(trouble),
    };
    final details = switch (trouble.kind) {
      TroubleKind.rejected ||
      TroubleKind.refusedByMachine ||
      TroubleKind.unsupported => said(trouble.detail, secrets: [key]),
      _ => null,
    };
    return [text, if (details != null) servicesDetails(details)].join('\n');
  }
}

FcTone serviceTone(McpServer service) => switch (service.state) {
  _ when !service.isEnabled => FcTone.neutral,
  McpConnectionState.off || McpConnectionState.connecting => FcTone.neutral,
  McpConnectionState.ready => FcTone.success,
  McpConnectionState.needsLogin || McpConnectionState.failed => FcTone.danger,
};

/// [service] with other choices of the user.
McpServer changed(
  McpServer service, {
  bool? isEnabled,
  Set<String>? Function()? agentIds,
}) => McpServer(
  name: service.name,
  url: service.url,
  isEnabled: isEnabled ?? service.isEnabled,
  agentIds: agentIds == null ? service.agentIds : agentIds(),
  hasCredential: service.hasCredential,
  state: service.state,
  toolCount: service.toolCount,
  error: service.error,
);
